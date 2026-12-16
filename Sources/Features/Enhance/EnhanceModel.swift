import SwiftUI
import UIKit

/// Choices for every tool. A tool that is "on" adds one step to the recipe.
struct ToolSettings: Equatable {
    var enabled: Set<ToolKind> = []
    var upscaleFactor: Int = 2
    var denoiseStrength: Double = 0.8
    var restoreStrength: Double = 0.6

    func operation(for tool: ToolKind) -> EnhanceOperation {
        switch tool {
        case .upscale: return .upscale(factor: upscaleFactor)
        case .unblur: return .unblur
        case .denoise: return .denoise(strength: Float(denoiseStrength))
        case .portrait: return .portrait
        case .colorize: return .colorize
        case .restore: return .restoreOld(strength: Float(restoreStrength))
        }
    }

    var recipe: [EnhanceOperation] {
        Recipe.normalized(enabled.map { operation(for: $0) })
    }

    /// Ready-made recipes for the batch screen and quick starts.
    enum Preset: String, CaseIterable, Identifiable {
        case oldPhoto, upscale2x, upscale4x, unblur, lowLight, portrait
        var id: String { rawValue }

        var title: String {
            switch self {
            case .oldPhoto: return "Old photo"
            case .upscale2x: return "Upscale 2×"
            case .upscale4x: return "Upscale 4×"
            case .unblur: return "Unblur"
            case .lowLight: return "Low light"
            case .portrait: return "Faces"
            }
        }

        var detail: String { detail(modelsSupported: ModelKind.supportedBySystem) }

        func detail(modelsSupported: Bool) -> String {
            switch self {
            case .oldPhoto:
                return modelsSupported ? "Remove scratches, then colorize black-and-white prints."
                                       : "Remove dust and thin scratches, and lift faded tones."
            case .upscale2x: return "Twice the pixels each way."
            case .upscale4x: return "Four times the pixels each way."
            case .unblur: return "Firm up slightly soft or shaken photos."
            case .lowLight: return "Smooth the grain of dark photos."
            case .portrait: return "Find faces and sharpen them."
            }
        }

        /// The presets this device can run. A preset keeps the steps that work (Old photo still restores on iOS 16),
        /// and one with no step left is not offered.
        static var available: [Preset] { available(modelsSupported: ModelKind.supportedBySystem) }

        static func available(modelsSupported: Bool) -> [Preset] {
            allCases.filter { !$0.settings(modelsSupported: modelsSupported).enabled.isEmpty }
        }

        var settings: ToolSettings { settings(modelsSupported: ModelKind.supportedBySystem) }

        func settings(modelsSupported: Bool) -> ToolSettings {
            var s = ToolSettings()
            switch self {
            case .oldPhoto: s.enabled = [.restore, .colorize]
            case .upscale2x: s.enabled = [.upscale]; s.upscaleFactor = 2
            case .upscale4x: s.enabled = [.upscale]; s.upscaleFactor = 4
            case .unblur: s.enabled = [.unblur]
            case .lowLight: s.enabled = [.denoise]
            case .portrait: s.enabled = [.portrait]
            }
            if !modelsSupported { s.enabled = s.enabled.filter { $0.requiredModel == nil } }
            return s
        }
    }
}

/// The Enhance workspace: a downscaled working copy is enhanced for the comparison; Export replays the same recipe on
/// the full-resolution photo.
@MainActor
final class EnhanceModel: ObservableObject {
    let asset: PhotoAsset
    let enhancer: Enhancer

    @Published var settings = ToolSettings()
    @Published var selectedTool: ToolKind = .upscale
    @Published private(set) var beforeImage: UIImage?
    @Published private(set) var afterImage: UIImage?
    @Published private(set) var isProcessing = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var message: String?
    @Published private(set) var errorMessage: String?
    @Published var divider: Double = 0.5

    /// Longest side of the working copy for the comparison.
    static let previewLongSide = 1280
    /// An upscaled preview is kept at most this long.
    static let previewOutputLimit = 4096

    private var base: CGImage?
    private var task: Task<Void, Never>?
    private var token: CancelToken?
    private var watchID: UUID?
    private var generation = 0
    /// The recipe the current `afterImage` was made with (nil when there is no finished result).
    private var resultRecipe: [EnhanceOperation]?
    /// Results of recipe prefixes for the current base, so changing a later step does not rerun the models.
    private var cache: [String: CGImage] = [:]
    private var cacheBaseKey = ""

    init(asset: PhotoAsset, enhancer: Enhancer = .shared) {
        self.asset = asset
        self.enhancer = enhancer
        // Open on a tool this device can run: upscaling needs a model that iOS 16 cannot use.
        if !isAvailable(.upscale) { selectedTool = .unblur }
    }

    /// Loads the working copy and shows the photo. Call once when the screen appears.
    func load() async {
        guard base == nil else { return }
        let asset = self.asset
        let limit = Self.previewLongSide
        let image = await Task.detached(priority: .userInitiated) { asset.decode(maxPixel: limit) }.value
        guard let image else {
            errorMessage = EnhanceError.unreadableImage.message
            return
        }
        base = image
        beforeImage = UIImage(cgImage: image)
    }

    func setEnabled(_ tool: ToolKind, _ on: Bool) {
        if on { settings.enabled.insert(tool) } else { settings.enabled.remove(tool) }
        run()
    }

    /// Re-runs after a control changed (sliders call this when the finger lifts).
    func settingsChanged() {
        run()
    }

    var hasChanges: Bool { !settings.enabled.isEmpty }

    /// False for a tool that needs a model this device can't run.
    func isAvailable(_ tool: ToolKind) -> Bool {
        tool.requiredModel.map(enhancer.models.isAvailable) ?? true
    }

    /// Export opens only when the comparison shows the current choices: not while a run is going, and not when the
    /// last finished result was made with other tools (after Stop or an error), so the export screen never shows an
    /// old or unenhanced picture as the result.
    var canExport: Bool {
        guard beforeImage != nil, !isProcessing else { return false }
        let recipe = settings.recipe
        return recipe.isEmpty || (afterImage != nil && resultRecipe == recipe)
    }

    func cancel() {
        token?.cancel()
        task?.cancel()
        isProcessing = false
        progress = 0
        message = "Stopped. The comparison shows the last finished result. Change a tool to run it again, then export."
    }

    // MARK: Running

    private func previewInput(for recipe: [EnhanceOperation]) -> CGImage? {
        guard let base else { return nil }
        let scale = Recipe.totalScale(recipe)
        let size = PixelSize(width: base.width, height: base.height)
        let limit = max(256, Self.previewOutputLimit / max(1, scale))
        if size.longSide <= limit { return base }
        return Enhancer.resize(base, to: size.fitting(longSide: limit))
    }

    func run() {
        token?.cancel()
        task?.cancel()
        errorMessage = nil
        message = nil
        generation += 1
        let id = generation
        let recipe = settings.recipe
        guard let input = previewInput(for: recipe) else { return }
        let baseKey = "\(input.width)x\(input.height)"
        if baseKey != cacheBaseKey {
            cache = [:]
            cacheBaseKey = baseKey
        }
        beforeImage = UIImage(cgImage: input)
        if recipe.isEmpty {
            afterImage = nil
            resultRecipe = []
            isProcessing = false
            return
        }
        let newToken = CancelToken()
        token = newToken
        if let watchID { MemoryWatcher.shared.unregister(watchID) }
        watchID = MemoryWatcher.shared.register(newToken)
        isProcessing = true
        progress = 0
        let enhancer = self.enhancer
        let cached = cache
        let relay = ProgressRelay { [weak self] value in self?.report(value, id: id) }
        task = Task { [weak self] in
            var stepNotes = EnhanceNotes()
            do {
                // Step by step, reusing finished prefixes.
                var current = input
                var newEntries: [String: CGImage] = [:]
                var key = ""
                for (index, step) in recipe.enumerated() {
                    key += "|\(step)"
                    if let hit = cached[key] {
                        current = hit
                        continue
                    }
                    let source = current
                    let count = Double(recipe.count)
                    let output = try await Task.detached(priority: .userInitiated) {
                        try await enhancer.run([step], on: source, applyCap: true, cancel: newToken) { value in
                            relay.send((Double(index) + value) / count)
                        }
                    }.value
                    current = output.image
                    newEntries[key] = output.image
                    stepNotes.capApplied = stepNotes.capApplied || output.notes.capApplied
                    stepNotes.messages += output.notes.messages
                    if let faces = output.notes.facesFound { stepNotes.facesFound = faces }
                }
                guard let self, id == self.generation else { return }
                for (k, v) in newEntries { self.cache[k] = v }
                if self.cache.count > 8 { self.cache = newEntries }
                self.afterImage = UIImage(cgImage: current)
                self.resultRecipe = recipe
                self.isProcessing = false
                self.progress = 1
                self.message = Self.describe(stepNotes)
            } catch let error as EnhanceError {
                guard let self, id == self.generation else { return }
                self.isProcessing = false
                if error != .cancelled { self.errorMessage = error.message }
            } catch {
                guard let self, id == self.generation else { return }
                self.isProcessing = false
                self.errorMessage = EnhanceError.modelFailed("\(error)").message
            }
            if let self, let watch = self.watchID, id == self.generation {
                MemoryWatcher.shared.unregister(watch)
                self.watchID = nil
            }
        }
    }

    private func report(_ value: Double, id: Int) {
        guard id == generation, isProcessing else { return }
        progress = max(progress, min(max(value, 0), 1))
    }

    static func describe(_ notes: EnhanceNotes) -> String? {
        var lines = notes.messages
        if let faces = notes.facesFound, faces > 0 {
            lines.append(faces == 1 ? "Enhanced 1 face." : "Enhanced \(faces) faces.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// The export size that matches the workspace's upscale choice.
    var defaultExportSize: ExportSize {
        settings.enabled.contains(.upscale) ? .factor(settings.upscaleFactor) : .factor(1)
    }

    /// The recipe for export (its upscale is replaced by the export size).
    var recipe: [EnhanceOperation] { settings.recipe }
}

/// Hands progress from background work to the main actor.
final class ProgressRelay: @unchecked Sendable {
    private let handler: @MainActor (Double) -> Void
    private let lock = NSLock()
    private var lastSent: Double = -1

    init(_ handler: @escaping @MainActor (Double) -> Void) {
        self.handler = handler
    }

    /// Sends at most one update per 1 % of progress.
    func send(_ value: Double) {
        lock.lock()
        let changed = value - lastSent >= 0.01 || value >= 1
        if changed { lastSent = value }
        lock.unlock()
        guard changed else { return }
        let handler = self.handler
        Task { @MainActor in handler(value) }
    }
}
