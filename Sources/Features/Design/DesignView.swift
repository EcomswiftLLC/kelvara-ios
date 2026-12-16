import SwiftUI
import UIKit
import PhotosUI

/// "Remove background" and "Text, stickers and blur": choose a photo, then design on top of it.
struct DesignHome: View {
    let tool: DesignTool
    var initial: [ToolPhoto] = []
    var onClose: () -> Void

    @State private var model: DesignModel?
    @State private var item: PhotosPickerItem?
    @State private var opening = false
    @State private var failed = false

    private var cuttingOut: Bool { tool == .cutout }

    var body: some View {
        Group {
            if let model {
                DesignView(model: model, onClose: onClose)
            } else {
                chooser
            }
        }
        .task {
            if model == nil, let first = initial.first { open(first.data, name: first.name) }
        }
        .onChangeCompat(of: item) { _, picked in
            guard let picked else { return }
            item = nil
            opening = true
            Task {
                guard let data = try? await picked.loadTransferable(type: Data.self) else {
                    opening = false
                    failed = true
                    return
                }
                open(data, name: "Photo")
            }
        }
    }

    private var chooser: some View {
        NavigationStack {
            ToolScreen(
                title: cuttingOut ? "Remove background" : "Text, stickers and blur",
                subtitle: cuttingOut
                    ? "Lift the subject off a photo, then keep it on a clear, colored or blurred background."
                    : "Add words, stickers, drawings and frames, or blur a detail you don't want seen."
            ) {
                if opening {
                    HStack(spacing: KV.Space.s) {
                        ProgressView().tint(KV.Palette.tungsten)
                        Text("Opening your photo").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    VStack(spacing: KV.Space.m) {
                        PhotosPicker(selection: $item, matching: .images) {
                            PickPhotosPrompt(title: "Choose a photo",
                                             detail: cuttingOut ? "A person or object in front works best." : "Any photo from your library.",
                                             systemImage: cuttingOut ? "person.crop.circle.dashed" : "textformat")
                        }
                        .buttonStyle(.plain)
                        MoreSources(samples: cuttingOut ? ToolSample.subjects : ToolSample.scenes) { photos in
                            if let first = photos.first { open(first.data, name: first.name) }
                        }
                        if failed {
                            Text("That photo could not be opened. Try another one.")
                                .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose).accessibilityIdentifier("tool.close")
                }
            }
        }
    }

    private func open(_ data: Data, name: String) {
        opening = true
        failed = false
        Task {
            let photo = await Task.detached(priority: .userInitiated) {
                PhotoLoader.load(data: data, maxPixel: PhotoLoader.editorMaxPixel, name: name)
            }.value
            opening = false
            guard let photo else {
                failed = true
                return
            }
            model = DesignModel(photo: photo, tool: tool)
            #if DEBUG
            if DebugScreens.autoSample && tool == .text {
                // A real caption for the captures: the sample is Lago di Tovel.
                model?.addText()
                if let id = model?.selectedOverlay {
                    model?.updateOverlay(id) { overlay in
                        if case .text(var style) = overlay.content {
                            style.text = "Lago di Tovel"
                            overlay.content = .text(style)
                        }
                    }
                }
            }
            #endif
        }
    }
}

/// The full-screen design editor.
struct DesignView: View {
    @ObservedObject var model: DesignModel
    var onClose: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showExport = false
    @State private var confirmClose = false
    /// The design as it was last saved or shared, so closing does not warn about work that is already out.
    @State private var exported: DesignState?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if verticalSizeClass == .compact {
                // iPhone in landscape: the panel goes in a scrolling column beside the photo, so the photo keeps the height.
                HStack(spacing: 0) {
                    DesignCanvas(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let tool = model.tool {
                        ScrollView {
                            panel(for: tool).padding(.vertical, KV.Space.s)
                        }
                        .frame(width: 340)
                        .frame(maxHeight: .infinity)
                        .background(KV.Palette.slate)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                DesignCanvas(model: model).frame(maxHeight: .infinity)
                if let tool = model.tool {
                    panel(for: tool)
                        .padding(.vertical, KV.Space.s)
                        .frame(maxWidth: KV.Layout.readable)
                        .frame(maxWidth: .infinity)
                        .background(KV.Palette.slate)
                }
            }
            toolTray
        }
        .kvScreen()
        .sheet(isPresented: $showExport) {
            DesignExportSheet(model: model) { exported = model.state }
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive, action: onClose)
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("They have not been saved.")
        }
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            KVIconButton(symbol: "xmark", label: "Close") {
                if model.hasEdits && model.state != exported { confirmClose = true } else { onClose() }
            }
            .accessibilityIdentifier("design.close")
            Spacer()
            KVIconButton(symbol: "arrow.uturn.backward", label: "Undo", disabled: !model.canUndo) { model.undo() }
                .accessibilityIdentifier("design.undo")
            KVIconButton(symbol: "arrow.uturn.forward", label: "Redo", disabled: !model.canRedo) { model.redo() }
            compareButton
            Spacer()
            Button("Export") {
                model.tool = nil
                showExport = true
            }
            .buttonStyle(KVButtonStyle(kind: .primary, horizontalPadding: 18, minHeight: 44))
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("design.export")
        }
        .padding(.horizontal, KV.Space.m)
        .frame(height: 52)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Press and hold to see the original.
    private var compareButton: some View {
        Image(systemName: "square.split.2x1")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(model.showingOriginal ? KV.Palette.tungsten : KV.Palette.paper)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !model.showingOriginal { model.showingOriginal = true } }
                    .onEnded { _ in model.showingOriginal = false }
            )
            .accessibilityLabel(Text("Hold to compare with the original"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.showingOriginal.toggle() }
    }

    @ViewBuilder
    private func panel(for tool: DesignTool) -> some View {
        switch tool {
        case .text: TextPanel(model: model)
        case .stickers: StickerPanel(model: model)
        case .draw: DrawPanel(model: model)
        case .blur: BlurPanel(model: model)
        case .cutout: CutoutPanel(model: model)
        case .frame: FramePanel(model: model)
        }
    }

    private var trayRow: some View {
        HStack(spacing: 4) {
            ForEach(DesignTool.allCases) { trayButton($0) }
        }
        .padding(.horizontal, KV.Space.s)
    }

    private var toolTray: some View {
        // Centered when every tool fits, scrolling when the window or the text size does not allow it.
        ViewThatFits(in: .horizontal) {
            trayRow.frame(maxWidth: .infinity)
            ScrollView(.horizontal, showsIndicators: false) { trayRow }
        }
        // Grows with the text size up to a limit, instead of clipping the tool names.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(minHeight: 64)
        .fixedSize(horizontal: false, vertical: true)
        .background(KV.Palette.graphite)
        .overlay(alignment: .top) { KVHairline() }
    }

    private func trayButton(_ tool: DesignTool) -> some View {
        let selected = model.tool == tool
        return Button {
            KVHaptics.tap()
            model.tool = selected ? nil : tool
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tool.symbol).font(.system(size: 19))
                Text(tool.title).font(KV.Font.caption).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? KV.Palette.tungsten : KV.Palette.paper)
            .frame(minWidth: 60, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tool.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("design.tool.\(tool.rawValue)")
    }
}

/// Format and size, then the same finishing buttons as every other tool.
struct DesignExportSheet: View {
    @ObservedObject var model: DesignModel
    /// Called once the file is saved or shared, so closing the editor no longer warns about the work.
    var onMade: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var options = DesignExportOptions()
    @State private var item: ExportItem?
    @State private var rendering = false
    @State private var failureMessage: String?

    /// The editor opens photos at up to `PhotoLoader.editorMaxPixel` on the long side. For bigger photos the first
    /// choice says so instead of calling a scaled-down copy the full size.
    private var sizes: [(title: String, value: Int?)] {
        ExportSettings.sizeOptions.map { edge in (edge.map { "\($0) px" } ?? model.photo.fullSizeChipTitle, edge) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.l) {
                    KVHeader(title: "Export", subtitle: "Choose a format and size, then save or share.", size: 28)
                    preview
                    optionsSection
                    summary
                    OutputBar(items: item.map { [$0] } ?? [], onFinished: onMade)
                }
                .padding(.horizontal, KV.Space.m)
                .padding(.bottom, KV.Space.xl)
                .readableWidth(560)
            }
            .kvScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: options) { await render() }
    }

    @ViewBuilder
    private var preview: some View {
        if let image = model.preview {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("Preview of your photo"))
        }
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            VStack(alignment: .leading, spacing: KV.Space.s) {
                KVSectionTitle(text: "Format")
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(OutputFormat.exportFormats) { format in
                        KVChip(title: format.title, selected: options.format == format) { options.format = format }
                    }
                }
            }
            VStack(alignment: .leading, spacing: KV.Space.s) {
                KVSectionTitle(text: "Size")
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(sizes, id: \.title) { size in
                        KVChip(title: size.title, selected: options.maxLongSide == size.value) { options.maxLongSide = size.value }
                    }
                }
            }
            if options.format.usesQuality {
                KVSlider(amount: "Quality",
                         value: Binding(get: { options.quality * 100 }, set: { options.quality = $0 / 100 }),
                         range: 50...100, neutral: 92, unit: "%")
            }
            VStack(alignment: .leading, spacing: KV.Space.s) {
                KVSectionTitle(text: "Photo details")
                PhotoDetailSwitches(keepDetails: $options.keepDetails, removePrivate: $options.removePrivate)
            }
        }
    }

    @ViewBuilder
    private var summary: some View {
        HStack(spacing: KV.Space.s) {
            if rendering {
                ProgressView().tint(KV.Palette.tungsten)
                Text("Preparing your photo").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
            } else if let item {
                Text("\((item.filename as NSString).pathExtension.uppercased()), \(ByteText.string(item.data.count))")
                    .font(KV.Font.readout).foregroundStyle(KV.Palette.paper)
                    .accessibilityIdentifier("design.summary")
                if model.state.background.mode == .transparent && model.cutoutReady && options.format == .jpeg {
                    Text("Saved as PNG to keep transparency").font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                }
            } else if let failureMessage {
                Label(failureMessage, systemImage: "exclamationmark.triangle")
                    .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 24)
    }

    private func render() async {
        rendering = true
        failureMessage = nil
        item = nil
        // A short delay, so quick changes of the options do not each start a render.
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let result = await model.renderExport(options: options)
        if Task.isCancelled { return }
        switch result {
        case .success(let made):
            item = made
        case .failure(let error):
            failureMessage = error.message
        }
        rendering = false
    }
}
