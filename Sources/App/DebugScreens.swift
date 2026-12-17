#if DEBUG
import SwiftUI
import UIKit
import ImageIO

/// Debug builds can open a screen directly so CI can capture every screen without tapping through:
/// `xcrun simctl launch <device> com.ecomswift.kelvara -kvNoAds YES -kvScreen shot-editor-curves`.
/// Every capture shows the real app working on the bundled sample photos. None of this exists in Release builds.
enum DebugScreens {
    /// Set by the `tool-<name>` screens: the tool's empty state fills itself with the bundled samples.
    static var autoSample = false

    /// A sample with camera, date and location tags written into it, so Photo details has something to show.
    static var taggedSample: [ToolPhoto] {
        guard let photo = ToolSample.scenes.first?.photo,
              let source = CGImageSourceCreateWithData(photo.data as CFData, nil),
              let type = CGImageSourceGetType(source) else { return [] }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type, 1, nil) else { return [] }
        let tags: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 16 Pro",
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:11:02 18:41:07",
                kCGImagePropertyExifFNumber as String: 1.8,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifFocalLength as String: 6.9,
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 51.5007,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 0.1246,
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, tags as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return [] }
        return [ToolPhoto(data: out as Data, name: "Tagged sample")]
    }

    static var requested: String? {
        guard let value = UserDefaults.standard.string(forKey: "kvScreen"), !value.isEmpty else { return nil }
        return value
    }

    /// `-kvResetData YES`: start from an empty library, no presets or LUTs, default export settings and the welcome
    /// screen (UI tests). `-kvSeedSamples YES` then skips the welcome screen and imports every sample photo unedited.
    static func resetIfRequested() {
        guard UserDefaults.standard.bool(forKey: "kvResetData") else { return }
        let fm = FileManager.default
        let kelvara = ProjectStore.shared.root.deletingLastPathComponent()
        try? fm.removeItem(at: ProjectStore.shared.root)
        try? fm.removeItem(at: kelvara.appendingPathComponent("presets.json"))
        try? fm.removeItem(at: kelvara.appendingPathComponent("LUTs", isDirectory: true))
        try? fm.createDirectory(at: ProjectStore.shared.root, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "kv.exportSettings")
        for key in [ReviewPromptTracker.Key.exports, ReviewPromptTracker.Key.sessions, ReviewPromptTracker.Key.install,
                    ReviewPromptTracker.Key.lastPrompt, ReviewPromptTracker.Key.lastVersion] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set(false, forKey: "kv.hasOnboarded")
        if UserDefaults.standard.bool(forKey: "kvSeedLUTs") { seedLUTs() }
        guard UserDefaults.standard.bool(forKey: "kvSeedSamples") else { return }
        UserDefaults.standard.set(true, forKey: "kv.hasOnboarded")
        for sample in SamplePhotos.all.reversed() {
            guard let url = SamplePhotos.url(sample) else { continue }
            _ = try? ProjectStore.shared.importFile(at: url, displayName: sample.title)
        }
    }

    /// `-kvSeedLUTs YES`: two LUTs written by the app's own LUT writer, so a UI test can reach "Delete a LUT".
    private static func seedLUTs() {
        let data = ColorMath.cubeData(CubeSettings(recipe: EditRecipe(), isRAW: false), dimension: 2)
        for name in ["Test LUT one", "Test LUT two"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".cube")
            try? CubeLUT.serialize(title: name, dimension: 2, data: data).write(to: url, atomically: true, encoding: .utf8)
            _ = try? LUTLibrary.shared.importLUT(from: url)
        }
    }

    @MainActor @ViewBuilder
    static func view(for screen: String) -> some View {
        switch screen {
        case "onboarding":
            OnboardingView().environmentObject(AppState())
        case "settings":
            NavigationStack { SettingsView() }
        case "tools":
            ToolsDemo()
        case _ where screen.hasPrefix("tool-"):
            ToolsDemo(tool: AppTool(rawValue: String(screen.dropFirst(5))))
        default:
            DemoScreen(name: screen.hasPrefix("shot-") ? String(screen.dropFirst(5)) : screen)
        }
    }
}

/// The Tools screen, or one tool filled with the samples.
struct ToolsDemo: View {
    var tool: AppTool?
    @StateObject private var library = LibraryModel()

    var body: some View {
        Group {
            if let tool {
                ToolHost(request: ToolRequest(tool: tool)) {}
            } else {
                NavigationStack {
                    ToolsView { _ in }.navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .environmentObject(library)
        .preferredColorScheme(.dark)
        .tint(KV.Palette.tungsten)
    }

    init(tool: AppTool? = nil) {
        self.tool = tool
        DebugScreens.autoSample = tool != nil
    }
}

/// Sample projects with edits made in this app's own editor model, for captures.
enum DemoLibrary {
    /// Imports the samples once and applies the demo edits. Returns the projects by sample file name.
    static func ensure() -> [String: Project] {
        let store = ProjectStore.shared
        var byName: [String: Project] = [:]
        for p in store.loadAll() { byName[p.displayName] = p }
        // Store captures use only the samples without people (the portraits are left out of the store pictures).
        for sample in SamplePhotos.all.reversed() where byName[sample.title] == nil && !sample.file.hasPrefix("portrait") && sample.ext == "jpg" {
            guard let url = SamplePhotos.url(sample), var p = try? store.importFile(at: url, displayName: sample.title) else { continue }
            p.commit(recipe(for: sample.file), label: "Demo edit")
            try? store.save(p)
            Renderer.shared.writeThumbnail(for: p, store: store)
            byName[sample.title] = p
        }
        var out: [String: Project] = [:]
        for s in SamplePhotos.all { out[s.file] = byName[s.title] }
        return out
    }

    static func recipe(for file: String) -> EditRecipe {
        var r = EditRecipe()
        switch file {
        case "lake-autumn":
            r.light.exposure = 0.15; r.light.contrast = 14; r.light.highlights = -38; r.light.shadows = 28
            r.light.clarity = 12; r.color.vibrance = 18; r.color.temperature = 6
            r.curves.rgb = [CurvePoint(0, 0.02), CurvePoint(0.25, 0.21), CurvePoint(0.75, 0.8), CurvePoint(1, 1)]
            r.grading.shadows = GradeWheel(hue: 205, saturation: 14, luminance: 0)
            r.grading.highlights = GradeWheel(hue: 40, saturation: 16, luminance: 0)
            var sky = MaskLayer(name: "Sky gradient", kind: .linear)
            sky.start = NormPoint(0.5, 0.0); sky.end = NormPoint(0.5, 0.42)
            sky.adjust.exposure = -0.35; sky.adjust.saturation = 12; sky.adjust.temperature = -10
            r.masks = [sky]
            r.effects.vignetteAmount = -14
        case "kingfisher":
            r.light.contrast = 12; r.light.texture = 18; r.color.vibrance = 14
            r.hsl[.blue] = HSLBand(hue: -8, saturation: 22, luminance: -6)
            r.hsl[.aqua] = HSLBand(hue: 4, saturation: 18, luminance: 0)
            r.hsl[.orange] = HSLBand(hue: -4, saturation: 16, luminance: 6)
            r.hsl[.green] = HSLBand(hue: 10, saturation: -30, luminance: -12)
            r.detail.sharpenAmount = 40
            var spot = MaskLayer(name: "Bird", kind: .radial)
            spot.center = NormPoint(0.5, 0.5); spot.radiusX = 0.2; spot.radiusY = 0.2
            spot.adjust.exposure = 0.25; spot.adjust.clarity = 15
            r.masks = [spot]
        case "historic-building":
            r = BuiltInPresets.all.first { $0.id == "kv.harbor" }?.apply(to: r) ?? r
            r.light.shadows = 20; r.light.highlights = -20
            r.lens.distortion = 8
        case "street-sign":
            r = BuiltInPresets.all.first { $0.id == "kv.sodium" }?.apply(to: r) ?? r
            r.effects.grainAmount = 14
        case "tabby-cat":
            r.light.exposure = 0.2; r.light.contrast = 10; r.light.shadows = 22; r.color.temperature = 8
            r.light.texture = 14; r.detail.sharpenAmount = 30; r.detail.noiseLuminance = 12
            r.grading.midtones = GradeWheel(hue: 35, saturation: 8, luminance: 0)
        case "portrait-woman":
            r = BuiltInPresets.all.first { $0.id == "kv.honey" }?.apply(to: r) ?? r
        case "portrait-man":
            r = BuiltInPresets.all.first { $0.id == "kv.noir" }?.apply(to: r) ?? r
        default:
            break
        }
        return r
    }
}

/// A screen built from real sample projects: `library`, `editor-<tool>`, `compare`, `retouch`, `export`, `batch`.
struct DemoScreen: View {
    let name: String
    @State private var projects: [String: Project]?
    @State private var model: EditorModel?

    var body: some View {
        ZStack {
            if name == "library" || name == "home" {
                if projects != nil { LibraryView() } else { ProgressView() }
            } else if name == "batch", let projects {
                Color.clear.sheet(isPresented: .constant(true)) { ExportSheet(projects: Array(projects.values)) }
            } else if name == "export", let model, let projects {
                EditorView(model: model) {}.sheet(isPresented: .constant(true)) {
                    ExportSheet(projects: [projects["lake-autumn"]].compactMap { $0 })
                }
            } else if let model {
                EditorView(model: model) {}
            } else {
                ProgressView()
            }
        }
        .preferredColorScheme(.dark)
        .task {
            let p = DemoLibrary.ensure()
            projects = p
            if let setup = editorSetup(p) {
                model = setup
            }
        }
    }

    @MainActor
    private func editorSetup(_ p: [String: Project]) -> EditorModel? {
        let tool: EditorTool
        var file = "lake-autumn"
        switch name {
        case "editor-light", "export": tool = .light
        case "editor-color": tool = .color; file = "tabby-cat"
        case "editor-curves": tool = .curves
        case "editor-mixer": tool = .mixer; file = "kingfisher"
        case "editor-grading": tool = .grading
        case "editor-masks": tool = .masks
        case "editor-looks": tool = .looks; file = "historic-building"
        case "editor-retouch", "retouch": tool = .retouch; file = "tabby-cat"
        case "editor-detail": tool = .detail; file = "kingfisher"
        case "editor-lens": tool = .lens; file = "historic-building"
        case "editor-effects": tool = .effects; file = "street-sign"
        case "editor-crop": tool = .crop; file = "kingfisher"
        case "compare": tool = .light; file = "tabby-cat"
        default: return nil
        }
        guard let project = p[file], let model = try? EditorModel(project: project) else { return nil }
        model.tool = tool
        if name == "compare" {
            model.compare = .split
            model.splitPosition = 0.5
        }
        if tool == .masks { model.selectedMaskID = project.recipe.masks.first?.id }
        if tool == .retouch {
            model.retouchMode = .heal
            if model.recipe.retouch.spots.isEmpty {
                model.retouchRadius = 0.03
                model.addSpot(at: NormPoint(0.3, 0.75))
                model.addSpot(at: NormPoint(0.72, 0.2))
            }
        }
        if tool == .crop {
            let frame = model.geometry.frameSize
            let crop = GeometryMath.centeredCrop(aspect: 0.8, frame: frame)
            model.apply("Aspect") { $0.geometry.aspect = .fourFive; $0.geometry.crop = crop }
        }
        return model
    }
}
/// Describes exported files for UI tests: extension, type, pixel size, bit depth, whether the file decodes, and bytes.
enum ExportProbe {
    static func describe(_ urls: [URL], failure: String?) -> String {
        var parts = urls.map { url -> String in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let type = CGImageSourceGetType(src) as String?,
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else {
                return "\(url.pathExtension) unreadable"
            }
            let w = props[kCGImagePropertyPixelWidth as String] as? Int ?? 0
            let h = props[kCGImagePropertyPixelHeight as String] as? Int ?? 0
            let depth = props[kCGImagePropertyDepth as String] as? Int ?? 0
            let decodes = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 96,
            ] as CFDictionary) != nil
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return "\(url.pathExtension) \(type) \(w)x\(h) d\(depth) \(decodes ? "decodes" : "nodecode") \(bytes)b"
        }
        if let failure { parts.append("fail \(failure)") }
        return "n=\(urls.count) " + parts.joined(separator: " | ")
    }
}
#endif
