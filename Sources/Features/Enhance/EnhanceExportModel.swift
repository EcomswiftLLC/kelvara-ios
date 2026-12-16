import SwiftUI
import UIKit

/// Makes the full-size files of an enhancement, for one photo or a whole batch. Saving, sharing and Files are the
/// shared `OutputBar`; it asks this model for the files when a button is tapped.
@MainActor
final class EnhanceExportModel: ObservableObject, Identifiable {
    enum ItemStatus: Equatable {
        case waiting, working(Double), done, failed
    }

    let assets: [PhotoAsset]
    let recipe: [EnhanceOperation]
    let before: UIImage?
    let after: UIImage?
    let enhancer: Enhancer

    @Published var options: EnhanceExportOptions
    @Published var customLongSide: Int
    @Published private(set) var rendering = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentIndex = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var notes: [String] = []
    /// Per photo, for the batch queue.
    @Published private(set) var itemStatus: [ItemStatus]
    /// Small pictures of the photos, for the batch queue.
    var thumbnails: [UIImage] = []

    /// Finished files are reused while the options stay the same, so Save and then Share renders once.
    private var cached: (options: EnhanceExportOptions, items: [ExportItem])?
    private var token: CancelToken?

    init(assets: [PhotoAsset], recipe: [EnhanceOperation], size: ExportSize, before: UIImage?, after: UIImage?,
         enhancer: Enhancer = .shared) {
        self.assets = assets
        self.recipe = recipe
        self.before = before
        self.after = after
        self.enhancer = enhancer
        itemStatus = Array(repeating: .waiting, count: assets.count)
        var options = EnhanceExportOptions()
        options.size = size
        self.options = options
        let longest = assets.map { Self.workingSize($0).longSide }.max() ?? 2000
        customLongSide = min(SizeCap.maxLongSide, longest)
        if case .custom(let long) = size { customLongSide = long }
    }

    var isBatch: Bool { assets.count > 1 }
    /// Sizes above the original come from the upscale model.
    var canUpscale: Bool { enhancer.models.isAvailable(.superResolution) }
    var factors: [Int] { canUpscale ? [1, 2, 4, 8] : [1] }

    /// The size the full-resolution work starts from (at most 8,192 px and 48 MP).
    static func workingSize(_ asset: PhotoAsset) -> PixelSize {
        var size = asset.uprightSize.fitting(longSide: PhotoAsset.maxWorkingPixel)
        if size.megapixels > SizeCap.maxMegapixels {
            size = size.scaled(by: (SizeCap.maxMegapixels / size.megapixels).squareRoot())
        }
        return size
    }

    static func pixelText(_ size: PixelSize) -> String {
        let mp = size.megapixels
        return "\(size.width) × \(size.height), " + String(format: mp >= 10 ? "%.0f MP" : "%.1f MP", mp)
    }

    func selectSize(_ size: ExportSize) {
        if case .custom = size {
            options.size = .custom(customLongSide)
        } else {
            options.size = size
        }
    }

    /// While typing: follow the number without fighting the keyboard (it is clamped when typing ends or on export).
    func customTyped() {
        guard case .custom = options.size, customLongSide >= 64 else { return }
        options.size = .custom(min(customLongSide, SizeCap.maxLongSide))
    }

    func customChanged() {
        customLongSide = min(max(customLongSide, 64), SizeCap.maxLongSide)
        if case .custom = options.size { options.size = .custom(customLongSide) }
    }

    /// The finished size of the first photo, and whether the size limit applies.
    var sizeSummary: (text: String, capped: Bool) {
        guard let first = assets.first else { return ("", false) }
        let expected = EnhanceRenderer.expectedSize(source: Self.workingSize(first), size: options.size)
        let text = Self.pixelText(expected.size)
        return (isBatch ? "First photo: \(text)" : text, expected.capped)
    }

    // MARK: Running

    func cancel() {
        token?.cancel()
    }

    /// The finished files for the current options. Nil when the run failed or was stopped.
    func make() async -> [ExportItem]? {
        customChanged()
        guard !rendering else { return nil }
        if let cached, cached.options == options { return cached.items }
        rendering = true
        progress = 0
        currentIndex = 0
        errorMessage = nil
        notes = []
        let wasIdleDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = wasIdleDisabled
            rendering = false
        }
        do {
            let requested = options
            let items = try await render(requested)
            cached = (requested, items)
            KVHaptics.success()
            return items
        } catch EnhanceError.cancelled {
            return nil
        } catch is CancellationError {
            return nil
        } catch let error as EnhanceError {
            errorMessage = error.message
        } catch {
            errorMessage = EnhanceError.writeFailed.message
        }
        return nil
    }

    private func render(_ requested: EnhanceExportOptions) async throws -> [ExportItem] {
        let newToken = CancelToken()
        token = newToken
        let watch = MemoryWatcher.shared.register(newToken)
        defer { MemoryWatcher.shared.unregister(watch) }
        let recipe = self.recipe
        let enhancer = self.enhancer
        let count = Double(assets.count)
        itemStatus = Array(repeating: .waiting, count: assets.count)
        var items: [ExportItem] = []
        for (index, asset) in assets.enumerated() {
            try newToken.check()
            currentIndex = index
            itemStatus[index] = .working(0)
            let relay = ProgressRelay { [weak self] value in
                guard let self, self.rendering else { return }
                self.progress = max(self.progress, (Double(index) + value) / count)
                if case .working = self.itemStatus[index] { self.itemStatus[index] = .working(value) }
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try await EnhanceRenderer.render(asset, recipe: recipe, options: requested, enhancer: enhancer, cancel: newToken) { value in
                        relay.send(value)
                    }
                }.value
                // Mapped, not loaded: a batch of large photos stays on disk.
                let data = try Data(contentsOf: result.item.url, options: .alwaysMapped)
                items.append(ExportItem(data: data, filename: result.item.url.lastPathComponent))
                if result.notes.capApplied && !notes.contains(Self.capNote) { notes.append(Self.capNote) }
                for message in result.notes.messages where !notes.contains(message) { notes.append(message) }
            } catch {
                itemStatus[index] = .failed
                throw error
            }
            itemStatus[index] = .done
        }
        return items
    }

    static let capNote = "The size limit applied: output is at most 8,192 px on the long side and 48 MP, so the photo was reduced before upscaling."
}
