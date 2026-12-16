import Foundation
import CoreGraphics
import CoreML

/// One enhancement step. The engine always runs the steps of a recipe in a fixed order (see `stage`), whatever order
/// they were chosen in, so the result is predictable: repair first, then color and detail, upscale last.
enum EnhanceOperation: Equatable, Hashable, Codable {
    case upscale(factor: Int)
    case unblur
    /// AI noise reduction (supersampled through the super-resolution model), blended with the original by `strength`.
    case denoise(strength: Float)
    case portrait
    case colorize
    case restoreOld(strength: Float)

    var kind: ToolKind {
        switch self {
        case .upscale: return .upscale
        case .unblur: return .unblur
        case .denoise: return .denoise
        case .portrait: return .portrait
        case .colorize: return .colorize
        case .restoreOld: return .restore
        }
    }

    /// Position in the pipeline (lower runs first).
    var stage: Int {
        switch self {
        case .restoreOld: return 0
        case .colorize: return 1
        case .denoise: return 2
        case .unblur: return 3
        case .portrait: return 4
        case .upscale: return 5
        }
    }

    /// The model this step needs, or nil for classical steps.
    var requiredModel: ModelKind? {
        switch self {
        case .upscale, .denoise: return .superResolution
        case .colorize: return .colorize
        // Unblur is noise reduction, the super-resolution pass at 1x and classical sharpening, so it always works.
        case .unblur, .portrait, .restoreOld: return nil
        }
    }

    /// Output size over input size.
    var scale: Int {
        if case .upscale(let factor) = self { return max(1, factor) }
        return 1
    }
}

/// The tools shown in the workspace. One tool can hold one step of the recipe.
enum ToolKind: String, CaseIterable, Identifiable, Codable {
    case upscale, unblur, denoise, portrait, colorize, restore
    var id: String { rawValue }

    var title: String {
        switch self {
        case .upscale: return "Upscale"
        case .unblur: return "Unblur"
        case .denoise: return "Remove noise"
        case .portrait: return "Portrait"
        case .colorize: return "Colorize"
        case .restore: return "Restore old photo"
        }
    }

    /// Short title for the tool strip.
    var shortTitle: String {
        switch self {
        case .restore: return "Restore"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .upscale: return "arrow.up.left.and.arrow.down.right"
        case .unblur: return "camera.metering.spot"
        case .denoise: return "circle.dotted"
        case .portrait: return "person.crop.square"
        case .colorize: return "paintpalette"
        case .restore: return symbolCompat("photo.badge.checkmark", else: "checkmark.rectangle")
        }
    }

    /// One honest line about what the tool does.
    var blurb: String {
        switch self {
        case .upscale: return "Adds pixels with an on-device AI model, for crisp prints and crops."
        case .unblur: return "Firms up slightly soft or shaken photos. It cannot undo heavy blur or bring back detail the camera never caught."
        case .denoise: return "Smooths the grain of low-light photos with an on-device AI model."
        case .portrait:
            return ModelKind.supportedBySystem
                ? "Finds faces and enhances them with the upscale model, blended softly into the photo."
                : "Finds faces and sharpens them, blended softly into the photo."
        case .colorize: return "Adds natural color to black-and-white photos. The colors are a model's best guess."
        case .restore: return "Removes dust and thin scratches, and lifts faded, yellowed tones."
        }
    }

    var requiredModel: ModelKind? {
        switch self {
        case .upscale, .denoise: return .superResolution
        case .colorize: return .colorize
        case .unblur, .portrait, .restore: return nil
        }
    }

    /// The tools this system can run. Where the models can't run (iOS 16) their tools are not shown at all.
    static var offered: [ToolKind] { offered(modelsSupported: ModelKind.supportedBySystem) }

    static func offered(modelsSupported: Bool) -> [ToolKind] {
        allCases.filter { modelsSupported || $0.requiredModel == nil }
    }
}

enum ModelKind: String, CaseIterable, Codable {
    case superResolution, colorize

    /// The bundled models are built for iOS 17 and later. On iOS 16 the tools that need one are not offered.
    static var supportedBySystem: Bool {
        if #available(iOS 17.0, *) { return true }
        return false
    }

    /// Base name of the compiled model in the app bundle (`<name>.mlmodelc`).
    var resourceName: String {
        switch self {
        case .superResolution: return "ESRGANGeneral"
        case .colorize: return "DDColorTiny"
        }
    }
}

enum EnhanceError: Error, Equatable {
    /// The model this step needs could not be loaded.
    case modelUnavailable(ModelKind)
    /// The photo could not be read.
    case unreadableImage
    case cancelled
    /// iOS reported low memory, so the work stopped before the app could be closed.
    case memoryPressure
    /// The model ran but returned something unexpected.
    case modelFailed(String)
    case writeFailed
    /// The colorize model returned (almost) no colour, so the photo would only turn grey.
    case noColourFound

    var message: String {
        switch self {
        case .modelUnavailable:
            return ModelKind.supportedBySystem
                ? "This enhancement could not start. Reinstall Kelvara and try again."
                : "This enhancement needs iOS 17 or later."
        case .unreadableImage: return "This file could not be opened as a photo. Try a JPEG, HEIC or PNG."
        case .cancelled: return "Stopped. Nothing was changed."
        case .memoryPressure: return "Your device ran low on memory, so Kelvara stopped. Try a smaller size or close other apps."
        case .modelFailed: return "The enhancement did not finish. Try again, or choose a smaller size."
        case .writeFailed: return "The file could not be written. Free some space and try again."
        case .noColourFound: return "Colorize found no colors it could add to this photo, so nothing was changed."
        }
    }
}

/// What the engine reports about a finished run, in plain words for the screen.
struct EnhanceNotes: Equatable {
    /// The output was limited by the size cap (long side and megapixels).
    var capApplied = false
    /// The input was reduced first so the output stays inside the cap.
    var inputReduced = false
    var facesFound: Int?
    /// Colorize was asked for on a photo that already has colour.
    var alreadyColour = false
    var messages: [String] = []
}

enum Recipe {
    /// One step per tool, sorted by pipeline stage.
    static func normalized(_ operations: [EnhanceOperation]) -> [EnhanceOperation] {
        var byKind: [ToolKind: EnhanceOperation] = [:]
        for op in operations { byKind[op.kind] = op }
        return byKind.values.sorted { $0.stage < $1.stage }
    }

    static func totalScale(_ operations: [EnhanceOperation]) -> Int {
        normalized(operations).reduce(1) { $0 * $1.scale }
    }
}

/// Loads Core ML models. Returns nil when a model is not bundled.
protocol ModelProviding: AnyObject {
    func model(_ kind: ModelKind) async throws -> MLModel?
    func isAvailable(_ kind: ModelKind) -> Bool
}

/// Lets long work stop between tiles: cancelled by the person or by a memory warning.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _memory = false

    init() {}

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    var isMemoryPressure: Bool { lock.lock(); defer { lock.unlock() }; return _memory }

    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    func cancelForMemory() { lock.lock(); _cancelled = true; _memory = true; lock.unlock() }

    /// Throws `.memoryPressure` or `.cancelled` when the work should stop, also when the Swift task was cancelled.
    func check() throws {
        if isMemoryPressure { throw EnhanceError.memoryPressure }
        if isCancelled || Task.isCancelled { throw EnhanceError.cancelled }
    }
}
