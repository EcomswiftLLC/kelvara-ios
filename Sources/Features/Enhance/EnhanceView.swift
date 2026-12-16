import SwiftUI

/// The Enhance workspace: the comparison, the tools and their controls, and Export.
/// Side by side on wide windows (iPad, iPhone in landscape); stacked on narrow ones.
struct EnhanceView: View {
    @StateObject private var model: EnhanceModel
    var onClose: () -> Void
    @State private var exportModel: EnhanceExportModel?
    @State private var confirmingClose = false

    init(asset: PhotoAsset, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: EnhanceModel(asset: asset))
        self.onClose = onClose
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700 || (geo.size.width >= 560 && geo.size.width > geo.size.height)
            VStack(spacing: 0) {
                topBar
                if wide {
                    HStack(spacing: 0) {
                        compareArea.padding(KV.Space.m)
                        inspector(width: min(KV.Layout.inspector, geo.size.width * 0.4))
                    }
                } else {
                    compareArea
                        .padding(.horizontal, KV.Space.s)
                        .frame(maxHeight: .infinity)
                    statusLine.padding(.horizontal, KV.Space.m).padding(.top, KV.Space.s)
                    toolStrip.padding(.top, KV.Space.s)
                    ScrollView {
                        controls
                            .padding(.horizontal, KV.Space.m)
                            .padding(.vertical, KV.Space.m)
                    }
                    .scrollBounceBasedOnSizeCompat()
                    .frame(maxHeight: min(260, geo.size.height * 0.34))
                }
            }
        }
        .kvScreen()
        .task {
            await model.load()
            #if DEBUG
            // Captures show a result, not an untouched photo.
            if DebugScreens.autoSample {
                model.selectedTool = .restore
                model.setEnabled(.restore, true)
            }
            #endif
        }
        .sheet(item: $exportModel) { export in
            EnhanceExportView(model: export)
        }
        .confirmationDialog("Close this photo?", isPresented: $confirmingClose, titleVisibility: .visible) {
            Button("Close without saving", role: .destructive) { close() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Your enhancements are not saved until you export.")
        }
    }

    private func close() {
        model.cancel()
        onClose()
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: KV.Space.s) {
            KVIconButton(symbol: "xmark", label: "Close") {
                if model.hasChanges { confirmingClose = true } else { close() }
            }
            .accessibilityIdentifier("tool.close")
            Text(model.asset.title)
                .font(KV.Font.headline)
                .foregroundStyle(KV.Palette.paper)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Button("Export") {
                exportModel = EnhanceExportModel(assets: [model.asset], recipe: model.recipe, size: model.defaultExportSize,
                                                 before: model.beforeImage, after: model.afterImage ?? model.beforeImage)
            }
            .buttonStyle(KVButtonStyle(kind: .primary, horizontalPadding: 18, minHeight: 44))
            .disabled(!model.canExport)
            .accessibilityHint(Text("Choose a format and size, then save or share"))
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("enhance.export")
        }
        .padding(.horizontal, KV.Space.m)
        .padding(.vertical, KV.Space.s)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var compareArea: some View {
        ZStack {
            if model.beforeImage == nil && model.errorMessage == nil {
                ProgressView().tint(KV.Palette.tungsten)
            }
            CompareView(before: model.beforeImage, after: model.afterImage, divider: $model.divider)
                .clipShape(RoundedRectangle(cornerRadius: KV.Radius.tile, style: .continuous))
            if model.isProcessing {
                VStack {
                    Spacer()
                    ProgressView(value: model.progress)
                        .tint(KV.Palette.tungsten)
                        .padding(.horizontal, KV.Space.l)
                        .padding(.bottom, KV.Space.m)
                }
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: KV.Space.s) {
            if model.isProcessing {
                Text("Enhancing on this device, \(Int((model.progress * 100).rounded())) %")
                    .font(KV.Font.caption)
                    .foregroundStyle(KV.Palette.ash)
                    .accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength: 0)
                Button { model.cancel() } label: {
                    Text("Cancel").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .font(KV.Font.label)
                .foregroundStyle(KV.Palette.tungsten)
            } else if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(KV.Font.caption)
                    .foregroundStyle(KV.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else if let message = model.message {
                Text(message)
                    .font(KV.Font.caption)
                    .foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                Text(model.afterImage == nil ? "Turn on a tool to see the result." : "Drag the divider. Pinch to zoom. Touch and hold to see the original.")
                    .font(KV.Font.caption)
                    .foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Tools

    private var toolStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: KV.Space.s) {
                    ForEach(ToolKind.offered) { tool in
                        toolButton(tool, compact: true).id(tool)
                    }
                }
                .padding(.horizontal, KV.Space.m)
            }
            .onAppear { proxy.scrollTo(model.selectedTool, anchor: .center) }
            .onChangeCompat(of: model.selectedTool) { _, tool in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(tool, anchor: .center) }
            }
        }
    }

    private func toolButton(_ tool: ToolKind, compact: Bool) -> some View {
        let selected = model.selectedTool == tool
        let on = model.settings.enabled.contains(tool)
        return Button {
            model.selectedTool = tool
        } label: {
            Group {
                if compact {
                    VStack(spacing: 6) {
                        toolIcon(tool, on: on)
                        Text(tool.shortTitle).font(KV.Font.caption).lineLimit(1).fixedSize()
                    }
                    .frame(minWidth: 72, minHeight: 64)
                    .padding(.horizontal, 6)
                } else {
                    HStack(spacing: KV.Space.m) {
                        toolIcon(tool, on: on)
                        Text(tool.title).font(KV.Font.body)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if on {
                            Text("On").font(KV.Font.label).foregroundStyle(KV.Palette.tungsten)
                        }
                    }
                    .padding(.horizontal, KV.Space.m)
                    .frame(minHeight: 48)
                }
            }
            .foregroundStyle(selected ? KV.Palette.paper : KV.Palette.ash)
            .background(
                RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous)
                    .fill(selected ? KV.Palette.raised : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous)
                    .strokeBorder(selected ? KV.Palette.tungsten.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tool.title))
        .accessibilityValue(Text(on ? "On" : "Off"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("enhance.tool.\(tool.rawValue)")
    }

    private func toolIcon(_ tool: ToolKind, on: Bool) -> some View {
        Image(systemName: tool.symbol)
            .font(.system(size: 18, weight: .regular))
            .frame(width: 26, height: 26)
            .overlay(alignment: .topTrailing) {
                if on {
                    Circle().fill(KV.Palette.tungsten).frame(width: 7, height: 7).offset(x: 4, y: -2)
                }
            }
            .accessibilityHidden(true)
    }

    private func inspector(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.m) {
                    VStack(spacing: 2) {
                        ForEach(ToolKind.offered) { tool in toolButton(tool, compact: false) }
                    }
                    KVHairline()
                    controls
                    statusLine
                }
                .padding(KV.Space.m)
            }
        }
        .frame(width: width)
        .background(KV.Palette.slate.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .leading) { Rectangle().fill(KV.Palette.line).frame(width: 1) }
    }

    // MARK: Controls for the selected tool

    private var controls: some View {
        let tool = model.selectedTool
        return VStack(alignment: .leading, spacing: KV.Space.m) {
                Toggle(isOn: Binding(
                    get: { model.settings.enabled.contains(tool) },
                    set: { model.setEnabled(tool, $0) }
                )) {
                    Text(tool.title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                }
                .tint(KV.Palette.tungsten)
                .frame(minHeight: 44)
                .disabled(!model.isAvailable(tool))
                .accessibilityIdentifier("enhance.on")

                Text(tool.blurb)
                    .font(KV.Font.callout)
                    .foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)

                if model.isAvailable(tool) {
                    parameters(for: tool)
                } else {
                    Text(EnhanceError.modelUnavailable(tool.requiredModel ?? .superResolution).message)
                        .font(KV.Font.callout)
                        .foregroundStyle(KV.Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func parameters(for tool: ToolKind) -> some View {
        switch tool {
        case .upscale:
            FlowLayout(spacing: KV.Space.s) {
                ForEach([2, 4, 8], id: \.self) { factor in
                    KVChip(title: "\(factor)×", selected: model.settings.upscaleFactor == factor) {
                        model.settings.upscaleFactor = factor
                        model.setEnabled(.upscale, true)
                    }
                    .accessibilityLabel(Text("Upscale \(factor) times"))
                }
            }
            Text("Output is limited to 8,192 px on the long side and 48 MP. Larger photos are reduced first, and the export screen says so.")
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
        case .denoise:
            slider(\.denoiseStrength, neutral: 80, tool: .denoise)
        case .restore:
            slider(\.restoreStrength, neutral: 60, tool: .restore)
        case .unblur, .portrait, .colorize:
            EmptyView()
        }
    }

    /// A strength from 0 to 100 %. The photo is processed again when the finger lifts.
    private func slider(_ key: WritableKeyPath<ToolSettings, Double>, neutral: Double, tool: ToolKind) -> some View {
        KVSlider(amount: "Strength",
                 value: Binding(get: { model.settings[keyPath: key] * 100 },
                                set: { model.settings[keyPath: key] = $0 / 100 }),
                 range: 0...100, neutral: neutral, unit: "%",
                 onEditingChanged: { editing in
                     guard !editing else { return }
                     if model.settings.enabled.contains(tool) { model.settingsChanged() } else { model.setEnabled(tool, true) }
                 })
    }
}
