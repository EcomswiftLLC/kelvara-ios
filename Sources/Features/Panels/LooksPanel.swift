import SwiftUI
import UniformTypeIdentifiers

/// Renders small previews of every look on the current photo, one after another in the background.
@MainActor
final class LookThumbnailer: ObservableObject {
    @Published private(set) var images: [String: UIImage] = [:]
    private var requested: Set<String> = []
    private let queue = DispatchQueue(label: "kelvara.look-thumbnails", qos: .utility)

    /// Renders the looks that have no preview yet, so a preset saved while the panel is open gets one too.
    func start(model: EditorModel, presets: [Preset]) {
        let missing = presets.filter { !requested.contains($0.id) }
        guard !missing.isEmpty else { return }
        requested.formUnion(missing.map(\.id))
        let project = model.project, source = model.source, base = model.recipe
        queue.async { [weak self] in
            for preset in missing {
                let recipe = preset.apply(to: base)
                let cg = autoreleasepool {
                    Renderer.shared.render(project: project, source: source, recipe: recipe, maxLongSide: 220, draft: true)
                }
                guard let cg else { continue }
                let image = UIImage(cgImage: cg)
                DispatchQueue.main.async { self?.images[preset.id] = image }
            }
        }
    }
}

struct LooksPanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var luts = LUTLibrary.shared
    @ObservedObject private var userPresets = UserPresets.shared
    @StateObject private var thumbs = LookThumbnailer()
    @State private var importing = false
    @State private var naming = false
    @State private var presetName = ""
    @State private var shareItem: ShareItem?

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Looks") {
                Text("Each look sets color, curves and grading. Your exposure, highlights and shadows stay as they are.")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
                if !userPresets.presets.isEmpty {
                    family("My presets", userPresets.presets, deletable: true)
                }
                ForEach(BuiltInPresets.families, id: \.self) { fam in
                    family(fam, BuiltInPresets.all.filter { $0.family == fam }, deletable: false)
                }
                Button {
                    presetName = ""
                    naming = true
                } label: { Label("Save current edits as a preset", systemImage: "plus.circle") }
                .buttonStyle(.kvSecondary)
            }
            PanelSection(title: "LUTs") {
                Text("Import 3D LUTs in the .cube format from Files. They are stored on this device.")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: KV.Space.s) {
                    KVChip(title: "None", selected: model.recipe.look.lutID == nil) {
                        model.apply("Remove LUT") { $0.look.lutID = nil }
                    }
                    ForEach(luts.entries) { entry in
                        KVChip(title: entry.name, selected: model.recipe.look.lutID == entry.id) {
                            model.apply("LUT \(entry.name)") { $0.look.lutID = entry.id; $0.look.lutIntensity = 100 }
                        }
                        .contextMenu {
                            Button(role: .destructive) { deleteLUT(entry) } label: { Label("Delete LUT", systemImage: "trash") }
                        }
                    }
                }
                if !luts.entries.isEmpty {
                    deleteMenu("Delete a LUT", luts.entries, name: \.name) { deleteLUT($0) }
                }
                if model.recipe.look.lutID != nil {
                    RecipeSlider(model: model, title: "LUT intensity", keyPath: \.look.lutIntensity, range: 0...100, neutral: 100, format: Formats.plain)
                }
                FlowLayout(spacing: KV.Space.s) {
                    Button { importing = true } label: { Label("Import .cube", systemImage: "square.and.arrow.down") }
                        .buttonStyle(.kvSecondary)
                    Button { exportLUT() } label: { Label("Export color as LUT", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.kvSecondary)
                        .accessibilityHint(Text("Saves white balance, tone, curves, mixer and grading as a .cube file for other apps."))
                }
                Text("Exporting a LUT never shows an ad.")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { thumbs.start(model: model, presets: userPresets.presets + BuiltInPresets.all) }
        .onChangeCompat(of: userPresets.presets.map(\.id)) { thumbs.start(model: model, presets: userPresets.presets) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .text], allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .alert("Save preset", isPresented: $naming) {
            TextField("Preset name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                userPresets.add(name: presetName, recipe: model.recipe, groups: Preset.lookGroups.union([.light, .detail, .lens, .overlay]))
                model.noticeMessage = "Preset saved"
            }
        } message: {
            Text("Saves color, tone, curves, grading, detail, lens and effects. Masks, retouch and crop stay with this photo.")
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url]).ignoresSafeArea()
        }
    }

    private func family(_ title: String, _ presets: [Preset], deletable: Bool) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            Text(title).font(KV.Font.label).foregroundStyle(KV.Palette.ash).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: KV.Space.s) {
                    ForEach(presets) { preset in
                        Button { model.applyPreset(preset) } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: KV.Radius.chip).fill(KV.Palette.raised)
                                    if let img = thumbs.images[preset.id] {
                                        Image(uiImage: img).resizable().scaledToFill().allowsHitTesting(false)
                                    }
                                }
                                .frame(width: 84, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
                                .contentShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
                                .overlay(RoundedRectangle(cornerRadius: KV.Radius.chip)
                                    .strokeBorder(model.recipe.look.presetName == preset.name ? KV.Palette.tungsten : Color.clear, lineWidth: 2))
                                Text(preset.name).font(KV.Font.caption).foregroundStyle(KV.Palette.paper)
                                    .lineLimit(1).frame(width: 84)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Look \(preset.name)"))
                        .accessibilityAddTraits(model.recipe.look.presetName == preset.name ? .isSelected : [])
                        .contextMenu {
                            if deletable {
                                Button(role: .destructive) { userPresets.remove(preset.id) } label: { Label("Delete preset", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
            if deletable {
                deleteMenu("Delete a preset", presets, name: \.name) { userPresets.remove($0.id) }
            }
        }
    }

    /// A visible way to delete a saved preset or LUT. Touch and hold on the item does the same.
    private func deleteMenu<Item: Identifiable>(_ title: String, _ items: [Item], name: KeyPath<Item, String>,
                                                delete: @escaping (Item) -> Void) -> some View {
        Menu {
            ForEach(items) { item in
                Button(role: .destructive) { delete(item) } label: { Label("Delete \(item[keyPath: name])", systemImage: "trash") }
            }
        } label: {
            Label(title, systemImage: "trash")
                .font(KV.Font.label)
                .foregroundStyle(KV.Palette.tungsten)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private func deleteLUT(_ entry: LUTEntry) {
        if model.recipe.look.lutID == entry.id { model.apply("Remove LUT") { $0.look.lutID = nil } }
        luts.remove(entry.id)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var imported = 0
        var lastError: String?
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard url.pathExtension.lowercased() == "cube" else {
                lastError = "\(url.lastPathComponent) isn't a .cube file."
                continue
            }
            do {
                let entry = try luts.importLUT(from: url)
                imported += 1
                if urls.count == 1 { model.apply("LUT \(entry.name)") { $0.look.lutID = entry.id; $0.look.lutIntensity = 100 } }
            } catch {
                lastError = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        if let lastError { model.errorMessage = lastError } else if imported > 1 { model.noticeMessage = "\(imported) LUTs imported" }
    }

    private func exportLUT() {
        let settings = CubeSettings(recipe: model.recipe, isRAW: false)
        let n = 33
        let text = CubeLUT.serialize(title: model.project.displayName, dimension: n, data: ColorMath.cubeData(settings, dimension: n))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Kelvara \(model.project.displayName).cube")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            shareItem = ShareItem(url: url)
        } catch {
            model.errorMessage = "The LUT couldn't be written."
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// The system share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    var completion: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, completed, _, _ in completion?(completed) }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
