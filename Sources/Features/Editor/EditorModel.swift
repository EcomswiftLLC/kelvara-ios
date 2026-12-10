import SwiftUI
import UIKit
import CoreImage

enum EditorTool: String, CaseIterable, Identifiable {
    case looks, light, color, curves, mixer, grading, masks, retouch, detail, lens, effects, crop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .looks: return "Looks"
        case .light: return "Light"
        case .color: return "Color"
        case .curves: return "Curves"
        case .mixer: return "Mixer"
        case .grading: return "Grading"
        case .masks: return "Masks"
        case .retouch: return "Retouch"
        case .detail: return "Detail"
        case .lens: return "Lens"
        case .effects: return "Effects"
        case .crop: return "Crop"
        }
    }
    var symbol: String {
        switch self {
        case .looks: return "camera.filters"
        case .light: return "sun.max"
        case .color: return "thermometer.medium"
        case .curves: return symbolCompat("point.topleft.down.to.point.bottomright.curvepath", else: "point.topleft.down.curvedto.point.bottomright.up")
        case .mixer: return "slider.horizontal.3"
        case .grading: return "circle.circle"
        case .masks: return "circle.lefthalf.filled"
        case .retouch: return "bandage"
        case .detail: return "triangle"
        case .lens: return "camera.aperture"
        case .effects: return "sparkles"
        case .crop: return "crop.rotate"
        }
    }
}

enum CompareMode: Equatable { case off, split }

/// Process-wide clipboard for "Copy edits" / "Paste edits".
final class EditClipboard: ObservableObject {
    static let shared = EditClipboard()
    @Published var recipe: EditRecipe?
    @Published var groups: Set<EditGroup> = EditGroup.defaultSelection
}

/// Everything the editor screen shows and does for one project.
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var project: Project
    /// The recipe on screen, including a slider that is still moving.
    @Published var recipe: EditRecipe
    @Published private(set) var preview: UIImage?
    @Published private(set) var original: UIImage?
    @Published private(set) var histogram = Histogram()
    @Published var tool: EditorTool = .light
    @Published var showHistogram = true
    @Published var showClipping = false
    @Published var showingOriginal = false
    @Published var compare: CompareMode = .off
    @Published var splitPosition: CGFloat = 0.5
    @Published var selectedMaskID: UUID?
    @Published var showMaskOverlay = true
    @Published var brushRadius: Double = 0.03
    @Published var brushFeather: Double = 0.5
    @Published var brushErase = false
    @Published var retouchMode: RetouchMode = .heal
    @Published var retouchRadius: Double = 0.025
    @Published var busyMessage: String?
    @Published var errorMessage: String?
    @Published var noticeMessage: String?
    @Published private(set) var isRendering = false

    let source: PhotoSource
    let store: ProjectStore
    private let renderer = Renderer.shared
    private let queue = DispatchQueue(label: "kelvara.preview", qos: .userInitiated)
    private var pendingJob: Job?
    private var running = false
    private var interacting = false
    private var saveWork: DispatchWorkItem?
    private var thumbWork: DispatchWorkItem?
    private var analysisPixels: RGBAPixels?
    private var liveStroke: BrushStroke?
    private var detectingFaces = false
    private var preparingPixels = false
    private var memoryObserver: NSObjectProtocol?
    /// Computed masks still being made. Mask files are not pruned meanwhile, so a new mask is never deleted before
    /// its layer is added.
    private var computingMasks = 0
    /// Set when the library thumbnail could not be drawn because the app was in the background (no GPU work there).
    private var thumbnailPending = false
    var onChange: ((Project) -> Void)?
    /// Called on the main thread after a new library thumbnail was written.
    var onThumbnail: (() -> Void)?

    struct Job {
        var recipe: EditRecipe
        var interactive: Bool
        var options: RenderOptions
        var project: Project
    }

    init(project: Project, store: ProjectStore = .shared) throws {
        self.project = project
        self.recipe = project.recipe
        self.store = store
        self.source = try PhotoSource(url: store.originalURL(project))
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleMemoryWarning() }
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
    }

    /// Preview size: enough for a sharp full-screen picture, never the whole 48 MP original.
    var previewLongSide: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 2560 : 2048
    }

    var sourceSize: CGSize { CGSize(width: project.pixelWidth, height: project.pixelHeight) }
    var geometry: GeometryMath { GeometryMath(sourceSize: sourceSize, settings: recipe.geometry) }
    var isCropping: Bool { tool == .crop }

    // MARK: Rendering

    func start() {
        render(interactive: false)
        renderOriginal()
        preparePixels()
    }

    func render(interactive: Bool) {
        var options = RenderOptions()
        options.clipping = showClipping && !interactive
        options.skipCropOnly = isCropping
        if tool == .masks, showMaskOverlay, let id = selectedMaskID { options.showMask = id }
        var r = recipe
        if let stroke = liveStroke, let id = selectedMaskID, let i = r.masks.firstIndex(where: { $0.id == id }) {
            r.masks[i].strokes.append(stroke)
        }
        pendingJob = Job(recipe: r, interactive: interactive, options: options, project: project)
        runNext()
    }

    private func runNext() {
        guard !running, let job = pendingJob else { return }
        pendingJob = nil
        running = true
        isRendering = true
        let long = job.interactive ? min(1280, previewLongSide) : previewLongSide
        let renderer = self.renderer
        let source = self.source
        queue.async { [weak self] in
            let cg = autoreleasepool {
                renderer.render(project: job.project, source: source, recipe: job.recipe, maxLongSide: long,
                                options: job.options, draft: job.interactive)
            }
            // The histogram reads the plain edited picture, never the clipping or mask overlays. While one is showing,
            // that takes a second, small render without it.
            let plain = !job.options.clipping && job.options.showMask == nil
            let unmarked = plain ? cg : autoreleasepool { () -> CGImage? in
                var options = job.options
                options.clipping = false
                options.showMask = nil
                return renderer.render(project: job.project, source: source, recipe: job.recipe, maxLongSide: 400,
                                       options: options, draft: true)
            }
            let hist = unmarked.flatMap { RGBAPixels($0, maxSide: 200) }.map(Histogram.init)
            DispatchQueue.main.async {
                guard let self else { return }
                if let cg { self.preview = UIImage(cgImage: cg) }
                if let hist { self.histogram = hist }
                self.running = false
                if self.pendingJob != nil {
                    self.runNext()
                } else {
                    self.isRendering = false
                    if job.interactive && !self.interacting { self.render(interactive: false) }
                }
            }
        }
    }

    private func renderOriginal() {
        var r = EditRecipe()
        r.geometry = recipe.geometry
        let project = self.project, source = self.source, long = previewLongSide
        queue.async { [weak self] in
            let cg = Renderer.shared.render(project: project, source: source, recipe: r, maxLongSide: long)
            DispatchQueue.main.async { self?.original = cg.map { UIImage(cgImage: $0) } }
        }
    }

    private func handleMemoryWarning() {
        source.dropCaches()
        renderer.dropCaches()
        analysisPixels = nil
    }

    // MARK: Editing

    /// Sliders call this while moving (true) and when released (false).
    func editing(_ active: Bool, label: String) {
        interacting = active
        if !active { commit(label) }
    }

    /// Live change while a control moves: re-render quickly, commit later.
    func setLive(_ change: (inout EditRecipe) -> Void) {
        change(&recipe)
        render(interactive: true)
    }

    /// A finished change (a tap, a released slider): recorded in history and saved.
    func apply(_ label: String, _ change: (inout EditRecipe) -> Void) {
        change(&recipe)
        commit(label)
    }

    func commit(_ label: String) {
        let geometryChanged = recipe.geometry != project.recipe.geometry
        guard recipe != project.recipe else {
            render(interactive: false)
            return
        }
        project.commit(recipe, label: label)
        render(interactive: false)
        if geometryChanged { renderOriginal() }
        scheduleSave()
    }

    func binding(_ keyPath: WritableKeyPath<EditRecipe, Double>) -> Binding<Double> {
        Binding(get: { self.recipe[keyPath: keyPath] },
                set: { v in self.setLive { $0[keyPath: keyPath] = v } })
    }

    func undo() {
        project.undo()
        recipe = project.recipe
        afterHistoryJump()
    }

    func redo() {
        project.redo()
        recipe = project.recipe
        afterHistoryJump()
    }

    func jump(to index: Int) {
        project.jump(to: index)
        recipe = project.recipe
        afterHistoryJump()
    }

    private func afterHistoryJump() {
        if let id = selectedMaskID, !recipe.masks.contains(where: { $0.id == id }) { selectedMaskID = nil }
        render(interactive: false)
        renderOriginal()
        scheduleSave()
    }

    func resetAll() {
        apply("Reset all") { r in
            let geometry = r.geometry
            r = EditRecipe()
            r.geometry = geometry
        }
    }

    // MARK: Versions

    func saveVersion(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        project.versions.insert(EditVersion(name: trimmed.isEmpty ? "Version \(project.versions.count + 1)" : String(trimmed.prefix(40)),
                                            recipe: recipe), at: 0)
        scheduleSave()
        noticeMessage = "Version saved"
    }

    func restoreVersion(_ version: EditVersion) {
        apply("Restored \(version.name)") { $0 = version.recipe }
        renderOriginal()
    }

    func deleteVersion(_ version: EditVersion) {
        project.versions.removeAll { $0.id == version.id }
        scheduleSave()
    }

    // MARK: Copy and paste

    func copyEdits(groups: Set<EditGroup>) {
        EditClipboard.shared.recipe = recipe
        EditClipboard.shared.groups = groups
        noticeMessage = "Edits copied"
    }

    func pasteEdits() {
        guard let copied = EditClipboard.shared.recipe else { return }
        let groups = EditClipboard.shared.groups
        apply("Pasted edits") { $0.paste(copied, groups: groups) }
        if groups.contains(.masks) { recomputeAutoMasks() }
    }

    // MARK: Looks

    func applyPreset(_ preset: Preset) {
        apply("Look: \(preset.name)") { $0 = preset.apply(to: $0) }
    }

    // MARK: Persistence

    func scheduleSave() {
        saveWork?.cancel()
        let snapshot = project
        let store = self.store
        let work = DispatchWorkItem {
            try? store.save(snapshot)
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
        onChange?(snapshot)
        scheduleThumbnail(after: 1.5)
    }

    /// Draws the library thumbnail in the background, then tells the library to show it.
    private func scheduleThumbnail(after delay: Double) {
        thumbWork?.cancel()
        let snapshot = project, source = self.source, store = self.store
        // Held directly: the editor is released as soon as it closes, often before the thumbnail has been drawn.
        let showThumbnail = onThumbnail
        let thumb = DispatchWorkItem { [weak self] in
            let written = Renderer.shared.writeThumbnail(for: snapshot, source: source, store: store)
            DispatchQueue.main.async {
                if written { showThumbnail?() } else if AppActivity.isInBackground { self?.thumbnailPending = true }
            }
        }
        thumbWork = thumb
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: thumb)
    }

    /// Called when the editor closes or the app leaves the foreground: writes immediately.
    func flush() {
        saveWork?.cancel()
        // A gesture that iOS cancelled (a call, Control Center, an alert) never reports its end. Whatever is on screen
        // is what the person sees, so it is what gets saved.
        interacting = false
        liveStroke = nil
        if recipe != project.recipe {
            project.commit(recipe, label: "Edit")
        }
        try? store.save(project)
        if computingMasks == 0 { store.pruneMasks(project) }
        // Background apps can't use the GPU: the thumbnail is drawn when the app is back on screen.
        if AppActivity.isInBackground {
            thumbWork?.cancel()
            thumbnailPending = true
        } else {
            scheduleThumbnail(after: 0)
        }
        onChange?(project)
    }

    /// The app is on screen again: draw a thumbnail that had to wait.
    func becameActive() {
        guard thumbnailPending else { return }
        thumbnailPending = false
        scheduleThumbnail(after: 0.3)
    }

    // MARK: Analysis image

    /// The unedited (but lens-corrected for RAW) photo, as the detectors expect natural colors. Safe off the main thread.
    nonisolated static func analysisImage(source: PhotoSource, lens: LensSettings, maxSide: CGFloat = 1536) -> CGImage? {
        var r = EditRecipe()
        r.lens = lens
        guard let input = source.image(maxLongSide: maxSide, recipe: r) else { return nil }
        return Renderer.shared.context.createCGImage(input, from: input.extent.integral, format: .RGBA8,
                                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
    }

    /// Small pixel copy for the Remove tool's source search, prepared in the background when the editor opens.
    private func preparePixels() {
        guard analysisPixels == nil, !preparingPixels else { return }
        preparingPixels = true
        let source = self.source, lens = recipe.lens
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let px = EditorModel.analysisImage(source: source, lens: lens, maxSide: 768).flatMap { RGBAPixels($0, maxSide: 768) }
            DispatchQueue.main.async {
                self?.analysisPixels = px
                self?.preparingPixels = false
            }
        }
    }

    private func pixels() -> RGBAPixels? {
        if analysisPixels == nil { preparePixels() }
        return analysisPixels
    }

    // MARK: Masks

    var selectedMask: MaskLayer? {
        guard let id = selectedMaskID else { return nil }
        return recipe.masks.first { $0.id == id }
    }

    func addMask(_ kind: MaskKind) {
        let count = recipe.masks.filter { $0.kind == kind }.count
        var layer = MaskLayer(name: count == 0 ? kind.title : "\(kind.title) \(count + 1)", kind: kind)
        if kind == .radial {
            layer.radiusX = 0.22
            layer.radiusY = 0.22
        }
        if kind.isAutomatic {
            computeAutoMask(kind) { [weak self] file in
                guard let self else { return }
                layer.autoMaskFile = file
                self.apply("Add \(kind.title.lowercased()) mask") { $0.masks.append(layer) }
                self.selectedMaskID = layer.id
            }
        } else {
            apply("Add \(kind.title.lowercased())") { $0.masks.append(layer) }
            selectedMaskID = layer.id
        }
    }

    private func computeAutoMask(_ kind: MaskKind, completion: @escaping (String) -> Void) {
        busyMessage = kind == .sky ? "Finding the sky" : "Finding the subject"
        computingMasks += 1
        let pid = project.id
        let store = self.store
        let source = self.source, lens = recipe.lens
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<String, Error> = Result {
                guard let image = EditorModel.analysisImage(source: source, lens: lens) else {
                    throw AutoMasks.Failure.unreadable
                }
                let mask = kind == .sky ? try AutoMasks.skyMask(for: image) : try AutoMasks.subjectMask(for: image)
                return try store.saveMask(mask, project: pid)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.computingMasks -= 1
                self.busyMessage = nil
                switch result {
                case .success(let file): completion(file)
                case .failure(let error): self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// After pasting masks onto another photo, computed masks are made again from this photo.
    func recomputeAutoMasks() {
        for layer in recipe.masks where layer.kind.isAutomatic && layer.autoMaskFile == nil {
            let id = layer.id
            computeAutoMask(layer.kind) { [weak self] file in
                self?.apply("Update mask") { r in
                    if let i = r.masks.firstIndex(where: { $0.id == id }) { r.masks[i].autoMaskFile = file }
                }
            }
        }
    }

    func updateMask(_ label: String, live: Bool = false, _ change: (inout MaskLayer) -> Void) {
        guard let id = selectedMaskID, let i = recipe.masks.firstIndex(where: { $0.id == id }) else { return }
        if live {
            setLive { change(&$0.masks[i]) }
        } else {
            apply(label) { change(&$0.masks[i]) }
        }
    }

    func deleteSelectedMask() {
        guard let id = selectedMaskID else { return }
        apply("Delete mask") { $0.masks.removeAll { $0.id == id } }
        selectedMaskID = recipe.masks.last?.id
    }

    func duplicateSelectedMask() {
        guard var copy = selectedMask else { return }
        copy.id = UUID()
        copy.name += " copy"
        apply("Duplicate mask") { $0.masks.append(copy) }
        selectedMaskID = copy.id
    }

    func maskBinding(_ keyPath: WritableKeyPath<MaskLayer, Double>) -> Binding<Double> {
        Binding(get: { self.selectedMask?[keyPath: keyPath] ?? 0 },
                set: { v in self.updateMask("", live: true) { $0[keyPath: keyPath] = v } })
    }

    // Brush painting (points in normalised source coordinates).

    func beginStroke(at p: NormPoint) {
        guard selectedMask != nil else { return }
        interacting = true
        liveStroke = BrushStroke(points: [p], radius: brushRadius, feather: brushFeather, erase: brushErase)
        render(interactive: true)
    }

    func continueStroke(to p: NormPoint) {
        guard var stroke = liveStroke else { return }
        if let last = stroke.points.last, last.distance(to: p, aspect: project.aspect) < brushRadius * 0.15 { return }
        stroke.points.append(p)
        liveStroke = stroke
        render(interactive: true)
    }

    func endStroke() {
        interacting = false
        guard let stroke = liveStroke else { return }
        liveStroke = nil
        // Long strokes are thinned so a project file stays small.
        var s = stroke
        if s.points.count > 400 {
            let step = Double(s.points.count) / 400
            s.points = (0..<400).map { s.points[Int(Double($0) * step)] }
        }
        updateMask(stroke.erase ? "Erase" : "Brush") { $0.strokes.append(s) }
    }

    // MARK: Retouch

    func addSpot(at p: NormPoint) {
        let r = retouchRadius
        var source: NormPoint
        switch retouchMode {
        case .clone:
            // Start the clone source to the side; the person drags it where they want.
            // Radius is a share of the long side; convert it to a share of the width.
            let dx = r * 2.6 * (project.aspect >= 1 ? 1 : 1 / project.aspect)
            source = NormPoint(p.x + dx < 0.98 ? p.x + dx : p.x - dx, p.y)
        case .heal, .remove:
            if let px = pixels() {
                source = RetouchSearch.bestSource(in: px, center: p, radius: retouchMode == .remove ? r * 1.15 : r)
            } else {
                source = NormPoint(min(0.98, p.x + r * 2.6), p.y)
            }
        }
        source = clampedSource(source, radius: retouchMode == .remove ? r * 1.15 : r)
        let spot = RetouchSpot(mode: retouchMode, center: p, source: source,
                               radius: retouchMode == .remove ? r * 1.15 : r, feather: retouchMode == .clone ? 0.35 : 0.55)
        apply(retouchMode.title) { $0.retouch.spots.append(spot) }
    }

    /// Keeps a source patch fully inside the photo, so no empty pixels are copied in.
    func clampedSource(_ p: NormPoint, radius: Double) -> NormPoint {
        let a = project.aspect
        let rx = min(0.45, radius * (a >= 1 ? 1 : 1 / a))
        let ry = min(0.45, radius * (a >= 1 ? a : 1))
        return NormPoint(min(max(p.x, rx), 1 - rx), min(max(p.y, ry), 1 - ry))
    }

    func moveSpotSource(_ id: UUID, to p: NormPoint, live: Bool) {
        let radius = recipe.retouch.spots.first { $0.id == id }?.radius ?? retouchRadius
        let q = clampedSource(p, radius: radius)
        let change: (inout EditRecipe) -> Void = { r in
            if let i = r.retouch.spots.firstIndex(where: { $0.id == id }) { r.retouch.spots[i].source = q }
        }
        if live { setLive(change) } else { apply("Move source", change) }
    }

    func removeLastSpot() {
        guard !recipe.retouch.spots.isEmpty else { return }
        apply("Remove spot") { _ = $0.retouch.spots.popLast() }
    }

    func ensureFaces() {
        guard project.faces == nil, !detectingFaces else { return }
        detectingFaces = true
        let source = self.source, lens = recipe.lens
        DispatchQueue.global(qos: .userInitiated).async {
            let faces = EditorModel.analysisImage(source: source, lens: lens, maxSide: 1024).map { AutoMasks.faces(in: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.detectingFaces = false
                self.project.faces = faces
                self.scheduleSave()
                if faces.isEmpty {
                    self.noticeMessage = "No face found. Skin smoothing only works on faces."
                }
                self.render(interactive: false)
            }
        }
    }

    // MARK: Crop

    func setAspect(_ aspect: AspectKind) {
        let frame = geometry.frameSize
        apply("Aspect \(aspect.title)") { r in
            r.geometry.aspect = aspect
            switch aspect {
            case .free: break
            case .original:
                r.geometry.crop = .full
            default:
                if let ratio = aspect.ratio {
                    r.geometry.crop = GeometryMath.centeredCrop(aspect: ratio, frame: frame)
                }
            }
        }
    }

    func rotateLeft() {
        apply("Rotate") { r in
            r.geometry.quarterTurns = (r.geometry.quarterTurns + 3) % 4
            r.geometry.crop = .full
            r.geometry.aspect = .free
        }
    }

    func flipHorizontal() {
        apply("Flip") { $0.geometry = $0.geometry.mirroredHorizontally() }
    }

    func resetGeometry() {
        apply("Reset crop") { $0.geometry = GeometrySettings() }
    }
}

extension EditorModel {
    /// Sets exposure, whites and blacks from the current histogram: mid-tones towards middle grey, the ends just short
    /// of clipping. One history step, fully adjustable afterwards.
    func autoTone() {
        let h = histogram
        guard h.total > 0 else { return }
        var mean = 0.0
        for (i, c) in h.luminance.enumerated() { mean += Double(i) / 255 * Double(c) }
        mean /= Double(h.total)
        func percentile(_ p: Double) -> Double {
            let target = Double(h.total) * p
            var acc = 0.0
            for (i, c) in h.luminance.enumerated() {
                acc += Double(c)
                if acc >= target { return Double(i) / 255 }
            }
            return 1
        }
        let low = percentile(0.005), high = percentile(0.995)
        let delta = min(1.5, max(-1.5, log2(0.46 / max(mean, 0.02)))) * 0.8
        var whites = 0.0, blacks = 0.0
        if h.clippedHighlights > 0.01 { whites = -min(40, h.clippedHighlights * 400) } else if high < 0.93 { whites = min(40, (0.97 - high) * 150) }
        if low > 0.06 { blacks = -min(40, (low - 0.02) * 200) } else if h.clippedShadows > 0.02 { blacks = min(30, h.clippedShadows * 300) }
        apply("Auto tone") { r in
            r.light.exposure = min(5, max(-5, ((r.light.exposure + delta) * 20).rounded() / 20))
            r.light.whites = min(100, max(-100, (r.light.whites + whites).rounded()))
            r.light.blacks = min(100, max(-100, (r.light.blacks + blacks).rounded()))
        }
    }
}
