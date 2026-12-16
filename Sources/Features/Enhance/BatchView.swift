import SwiftUI

/// Batch queue: many photos, one preset for all of them, a preview on the first photo, then one export.
@MainActor
final class BatchModel: ObservableObject {
    @Published private(set) var assets: [PhotoAsset]
    @Published private(set) var thumbnails: [UUID: UIImage] = [:]
    @Published var preset: ToolSettings.Preset = ModelKind.supportedBySystem ? .upscale2x : .unblur
    @Published private(set) var before: UIImage?
    @Published private(set) var after: UIImage?
    @Published private(set) var previewing = false
    @Published private(set) var previewError: String?
    /// The preset `after` was made with, for the current first photo (nil until the current preview finishes).
    @Published private(set) var previewPreset: ToolSettings.Preset?
    private var previewTask: Task<Void, Never>?
    private var token: CancelToken?
    /// Bumped by every preview run, so a run that was replaced (preset changed, photo removed) never touches the
    /// state of the run that replaced it.
    private var previewGeneration = 0
    let enhancer: Enhancer

    init(assets: [PhotoAsset], enhancer: Enhancer = .shared) {
        self.assets = assets
        self.enhancer = enhancer
    }

    func loadThumbnails() async {
        for asset in assets where thumbnails[asset.id] == nil {
            let image = await Task.detached(priority: .utility) { () -> UIImage? in
                asset.decode(maxPixel: 300).map { UIImage(cgImage: $0) }
            }.value
            if let image { thumbnails[asset.id] = image }
        }
    }

    func remove(_ asset: PhotoAsset) {
        assets.removeAll { $0.id == asset.id }
        thumbnails[asset.id] = nil
        if assets.first?.id != nil { runPreview() }
    }

    func choose(_ preset: ToolSettings.Preset) {
        self.preset = preset
        runPreview()
    }

    /// Continue opens the export only for a finished preview of the chosen preset.
    var canContinue: Bool {
        !assets.isEmpty && !previewing && previewError == nil && after != nil && previewPreset == preset
    }

    /// The preset on the first photo at preview size, so the result is seen before anything is saved.
    func runPreview() {
        token?.cancel()
        previewTask?.cancel()
        previewGeneration += 1
        let generation = previewGeneration
        guard let first = assets.first else {
            previewing = false
            return
        }
        let preset = self.preset
        let recipe = preset.settings.recipe
        let newToken = CancelToken()
        token = newToken
        previewing = true
        previewError = nil
        previewPreset = nil
        let enhancer = self.enhancer
        previewTask = Task { [weak self] in
            do {
                let output = try await Task.detached(priority: .userInitiated) { () -> (CGImage, CGImage)? in
                    let scale = Recipe.totalScale(recipe)
                    guard let base = first.decode(maxPixel: max(256, 2048 / scale)) else { return nil }
                    let result = try await enhancer.run(recipe, on: base, applyCap: true, cancel: newToken)
                    return (base, result.image)
                }.value
                guard let self, generation == self.previewGeneration else { return }
                self.previewing = false
                if let output {
                    self.before = UIImage(cgImage: output.0)
                    self.after = UIImage(cgImage: output.1)
                    self.previewPreset = preset
                } else {
                    self.previewError = EnhanceError.unreadableImage.message
                }
            } catch let error as EnhanceError {
                guard let self, generation == self.previewGeneration else { return }
                self.previewing = false
                self.previewError = error == .cancelled ? nil : error.message
            } catch {
                guard let self, generation == self.previewGeneration else { return }
                self.previewing = false
                self.previewError = EnhanceError.modelFailed("\(error)").message
            }
        }
    }

    func makeExportModel() -> EnhanceExportModel {
        let settings = preset.settings
        let size: ExportSize = settings.enabled.contains(.upscale) ? .factor(settings.upscaleFactor) : .factor(1)
        let model = EnhanceExportModel(assets: assets, recipe: settings.recipe, size: size, before: before,
                                       after: after ?? before, enhancer: enhancer)
        model.thumbnails = assets.compactMap { thumbnails[$0.id] }
        if model.thumbnails.count != assets.count { model.thumbnails = [] }
        return model
    }
}

struct BatchView: View {
    @StateObject private var model: BatchModel
    var onClose: () -> Void
    @State private var exportModel: EnhanceExportModel?
    @State private var divider: Double = 0.5

    init(assets: [PhotoAsset], onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: BatchModel(assets: assets))
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 760
                ScrollView {
                    Group {
                        if wide {
                            HStack(alignment: .top, spacing: KV.Space.l) {
                                VStack(alignment: .leading, spacing: KV.Space.l) {
                                    preview(height: min(geo.size.height - 160, 560))
                                    queue(columns: 6)
                                }
                                .frame(maxWidth: .infinity)
                                presets.frame(width: KV.Layout.inspector)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: KV.Space.l) {
                                preview(height: min(max(geo.size.height * 0.36, 220), 420))
                                queue(columns: geo.size.width > 500 ? 6 : 4)
                                presets
                            }
                            .readableWidth(560 + 120)
                        }
                    }
                    .padding(.horizontal, KV.Space.m)
                    .padding(.bottom, KV.Space.xl)
                }
                .scrollBounceBasedOnSizeCompat()
            }
            .kvScreen()
            .navigationTitle("\(model.assets.count) photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", action: onClose).accessibilityIdentifier("tool.close")
                }
            }
            .sheet(item: $exportModel) { model in
                EnhanceExportView(model: model)
            }
            .task {
                model.runPreview()
                await model.loadThumbnails()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func preview(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            ZStack {
                CompareView(before: model.before, after: model.previewing ? nil : model.after, divider: $divider)
                if model.previewing {
                    ProgressView("Previewing on the first photo").tint(KV.Palette.tungsten)
                        .padding(KV.Space.m)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
                }
            }
            .frame(height: max(200, height))
            .clipShape(RoundedRectangle(cornerRadius: KV.Radius.tile, style: .continuous))
            if let error = model.previewError {
                Label(error, systemImage: "exclamationmark.triangle").font(KV.Font.caption).foregroundStyle(KV.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Preview of the first photo. Every photo in the batch gets the same enhancements.")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, KV.Space.s)
    }

    private func queue(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            KVSectionTitle(text: "Queue")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: KV.Space.s), count: columns), spacing: KV.Space.s) {
                ForEach(model.assets) { asset in
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if let image = model.thumbnails[asset.id] {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                KV.Palette.raised
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            if model.assets.count > 2 {
                                Button { model.remove(asset) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text("Remove \(asset.title) from the batch"))
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Text(asset.title))
                }
            }
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            KVSectionTitle(text: "Enhance every photo with")
            ForEach(ToolSettings.Preset.available) { preset in
                let selected = model.preset == preset
                Button { model.choose(preset) } label: {
                    HStack(spacing: KV.Space.m) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(selected ? KV.Palette.tungsten : KV.Palette.ash)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                            Text(preset.detail)
                                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(KV.Space.m)
                    .frame(minHeight: 56)
                    .background(
                        RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous)
                            .fill(selected ? KV.Palette.raised : KV.Palette.slate)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous)
                            .strokeBorder(selected ? KV.Palette.tungsten.opacity(0.6) : KV.Palette.line, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button {
                exportModel = model.makeExportModel()
            } label: {
                Label("Continue to export", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.kvPrimaryWide)
            .disabled(!model.canContinue)
            .padding(.top, KV.Space.s)
        }
    }
}
