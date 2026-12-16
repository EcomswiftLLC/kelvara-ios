import SwiftUI
import UIKit
import CoreImage

struct DesignExportOptions: Equatable {
    var format: OutputFormat = .jpeg
    /// Longest side in pixels. Nil keeps the full size.
    var maxLongSide: Int? = nil
    var quality: Double = 0.92
    var keepDetails = true
    var removePrivate = true
}

/// Why an export could not be made. Each case has wording the person can act on.
enum DesignExportError: Error, Equatable {
    case cutoutFailed, renderFailed, overlaysFailed, encodeFailed

    var message: String {
        switch self {
        case .cutoutFailed:
            return "The cut-out could not be repeated at this size, so nothing was saved. Try a smaller size, or turn the cut-out off."
        case .overlaysFailed:
            return "Your text, stickers or drawing could not be added at this size, so nothing was saved. Try a smaller size."
        case .renderFailed, .encodeFailed:
            return "Could not prepare the photo. Try a smaller size."
        }
    }
}

/// One editing session on top of a finished photo: the design, undo and redo, the live preview, the cut-out and export.
@MainActor
final class DesignModel: ObservableObject {
    let photo: LoadedPhoto

    @Published var state = DesignState() {
        didSet { if state != oldValue { requestRender() } }
    }
    @Published var tool: DesignTool? {
        didSet { if tool != .text && tool != .stickers { selectedOverlay = nil } }
    }
    @Published private(set) var preview: UIImage?
    @Published private(set) var originalPreview: UIImage?
    @Published private(set) var previewAspect: CGFloat = 1
    @Published var selectedOverlay: UUID?
    @Published var showingOriginal = false
    @Published private(set) var isCutting = false
    @Published private(set) var cutoutReady = false
    @Published var notice: String?

    // Brush settings for the Draw and Blur tools.
    @Published var penKind: PenKind = .pen
    @Published var penColorHex: UInt32 = 0xFFFFFF
    @Published var penWidth: Double = 0.012
    @Published var blurMode: BlurMode = .blur
    @Published var blurWidth: Double = 0.08

    private let source: CIImage
    private var proxy: CIImage
    private var maskProxy: CIImage?
    private var maskFull: CIImage?

    private var undoStack: [DesignState] = []
    private var redoStack: [DesignState] = []
    private var lastKey: DesignState?
    private var pending: DesignState?
    private var rendering = false

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasEdits: Bool { state != DesignState() }
    /// Width divided by height of the photo itself, without a frame.
    var sourceAspect: CGFloat { source.extent.width / max(1, source.extent.height) }

    init(photo: LoadedPhoto, tool: DesignTool? = nil, previewLongSide: Int = 2048) {
        self.photo = photo
        self.tool = tool
        let full = CIImage(cgImage: photo.image)
        source = full
        if let small = ImageCodec.scaled(photo.image, maxPixel: previewLongSide) {
            proxy = CIImage(cgImage: small)
            originalPreview = UIImage(cgImage: small)
        } else {
            proxy = full
            originalPreview = UIImage(cgImage: photo.image)
        }
        requestRender()
    }

    // MARK: Undo and redo

    /// Remembers the current design so the next change can be undone. Call before a change starts (once per gesture).
    func checkpoint() {
        undoStack.append(state)
        if undoStack.count > 80 { undoStack.removeFirst() }
        redoStack.removeAll()
        objectWillChange.send()
    }

    /// Runs one discrete change as a single undo step.
    func commit(_ change: (inout DesignState) -> Void) {
        checkpoint()
        var next = state
        change(&next)
        state = next
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(state)
        state = previous
        objectWillChange.send()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        state = next
        objectWillChange.send()
    }

    // MARK: Preview rendering (latest request wins)

    func requestRender() {
        var key = state
        key.overlays = []
        key.strokes = []
        if key == lastKey { return }
        lastKey = key
        pending = state
        if !rendering { startRender() }
    }

    private func startRender() {
        guard let job = pending else { return }
        pending = nil
        rendering = true
        let proxy = self.proxy
        let mask = maskProxy
        Task.detached(priority: .userInitiated) { [weak self] in
            let image = DesignPipeline.shared.render(source: proxy, mask: mask, state: job)
            let cg = DesignPipeline.shared.cgImage(image)
            await MainActor.run { self?.finishRender(cg) }
        }
    }

    private func finishRender(_ cg: CGImage?) {
        rendering = false
        if let cg {
            preview = UIImage(cgImage: cg)
            previewAspect = CGFloat(cg.width) / max(1, CGFloat(cg.height))
        }
        if pending != nil { startRender() }
    }

    // MARK: Cut-out

    func makeCutout() async {
        guard !isCutting else { return }
        isCutting = true
        notice = nil
        defer { isCutting = false }
        guard let small = ImageCodec.scaled(photo.image, maxPixel: 1600) else { return }
        if let mask = await AutoMasks.subjectImage(for: small) {
            // The preview can be larger than the mask source; the pipeline rescales the mask to fit.
            maskProxy = mask
            cutoutReady = true
            checkpoint()
            var next = state
            next.background.mode = .transparent
            state = next
            lastKey = nil
            requestRender()
            KVHaptics.success()
        } else {
            notice = "No clear subject was found in this photo. Try a photo with a person or object in front."
                + AutoMasks.olderSystemNote
            KVHaptics.warning()
        }
    }

    private func fullMask() async -> CIImage? {
        if let maskFull { return maskFull }
        maskFull = await AutoMasks.subjectImage(for: photo.image)
        return maskFull
    }

    // MARK: Overlays

    func addText() {
        add(Overlay(content: .text(TextStyle())))
    }

    /// A new sticker lands near the middle, a little off so that two in a row don't hide each other.
    func addSticker(_ shape: StickerShape, colorHex: UInt32) {
        let jitter = CGFloat.random(in: -0.05...0.05)
        add(Overlay(content: .sticker(StickerStyle(shape: shape, colorHex: colorHex)),
                    center: CGPoint(x: 0.5 + jitter, y: 0.5 + jitter)))
    }

    private func add(_ overlay: Overlay) {
        commit { $0.overlays.append(overlay) }
        selectedOverlay = overlay.id
    }

    func updateOverlay(_ id: UUID, _ change: (inout Overlay) -> Void) {
        guard let index = state.overlays.firstIndex(where: { $0.id == id }) else { return }
        var next = state
        change(&next.overlays[index])
        state = next
    }

    func deleteSelected() {
        guard let id = selectedOverlay else { return }
        commit { $0.overlays.removeAll { $0.id == id } }
        selectedOverlay = nil
    }

    func duplicateSelected() {
        guard let id = selectedOverlay, let original = state.overlays.first(where: { $0.id == id }) else { return }
        var copy = original
        copy.id = UUID()
        copy.center = CGPoint(x: min(0.95, original.center.x + 0.05), y: min(0.95, original.center.y + 0.05))
        add(copy)
    }

    func bringSelectedToFront() {
        guard let id = selectedOverlay, let index = state.overlays.firstIndex(where: { $0.id == id }),
              index != state.overlays.count - 1 else { return }
        commit { state in
            let item = state.overlays.remove(at: index)
            state.overlays.append(item)
        }
    }

    var selectedTextStyle: TextStyle? {
        guard let id = selectedOverlay, let overlay = state.overlays.first(where: { $0.id == id }) else { return nil }
        if case .text(let style) = overlay.content { return style }
        return nil
    }

    // MARK: Blur strokes

    /// Where a point on the finished picture (fractions of the framed canvas) lands on the source picture.
    func sourcePoint(forCanvasPoint point: CGPoint) -> CGPoint {
        StrokeSpace.sourcePoint(point, source: proxy.extent.size, frame: state.frame)
    }

    /// A blur brush width (fraction of the finished picture's shorter side) as a fraction of the source's shorter side.
    func sourceBrushWidth(_ width: Double) -> Double {
        StrokeSpace.sourceWidth(width, source: proxy.extent.size, frame: state.frame)
    }

    // MARK: Export

    /// Renders the finished picture at full size (or the chosen size) and encodes it. Never returns a picture that is
    /// missing something the person added: a text, sticker or cut-out that cannot be rendered is an error.
    func renderExport(options: DesignExportOptions) async -> Result<ExportItem, DesignExportError> {
        let snapshot = state
        var format = options.format
        let needsAlpha = snapshot.background.mode == .transparent && cutoutReady
        if needsAlpha && format == .jpeg { format = .png }

        var mask: CIImage?
        if cutoutReady && snapshot.background.mode != .original {
            mask = await fullMask()
            if mask == nil { return .failure(.cutoutFailed) }
        }

        let sourceImage = source
        let rendered: CGImage? = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let ci = DesignPipeline.shared.render(source: sourceImage, mask: mask, state: snapshot)
            return DesignPipeline.shared.cgImage(ci)
        }.value
        guard var cg = rendered else { return .failure(.renderFailed) }

        if let limit = options.maxLongSide, let smaller = ImageCodec.scaled(cg, maxPixel: limit) { cg = smaller }

        if snapshot.hasOverlays {
            let size = CGSize(width: cg.width, height: cg.height)
            let content = ZStack {
                Image(decorative: cg, scale: 1).resizable().frame(width: size.width, height: size.height)
                OverlayLayer(state: snapshot, canvasSize: size, selection: nil, interactive: false, model: nil)
            }
            .frame(width: size.width, height: size.height)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            renderer.isOpaque = !needsAlpha
            guard let composed = renderer.uiImage?.cgImage else { return .failure(.overlaysFailed) }
            cg = composed
        }

        let properties = ImageCodec.outgoing(photo.properties, keepDetails: options.keepDetails,
                                             removePrivate: options.removePrivate)
        guard let data = ImageCodec.encode(cg, format: format, quality: options.quality, properties: properties) else {
            return .failure(.encodeFailed)
        }
        return .success(ExportItem(data: data, filename: ExportItem.uniqueName("Kelvara", format: format)))
    }
}
