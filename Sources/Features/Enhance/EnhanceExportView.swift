import SwiftUI

/// Export: the result and its before and after come first, then format, size, quality and photo details, then the
/// same finishing buttons as every other tool.
struct EnhanceExportView: View {
    @StateObject private var model: EnhanceExportModel
    @Environment(\.dismiss) private var dismiss
    @State private var divider: Double = 0.5
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var customFocused: Bool

    init(model: EnhanceExportModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 700
                ScrollView {
                    Group {
                        if wide {
                            HStack(alignment: .top, spacing: KV.Space.l) {
                                preview(height: min(geo.size.height - 120, 620)).frame(maxWidth: .infinity)
                                options.frame(width: 360)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: KV.Space.l) {
                                preview(height: min(max(geo.size.height * 0.42, 220), 460))
                                options
                            }
                            .readableWidth(640)
                        }
                    }
                    .padding(.horizontal, KV.Space.m)
                    .padding(.bottom, KV.Space.xl)
                }
                .scrollBounceBasedOnSizeCompat()
            }
            .kvScreen()
            .navigationTitle(model.isBatch ? "Export \(model.assets.count) photos" : "Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        model.cancel()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Set size") {
                        customFocused = false
                        model.customChanged()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.rendering)
    }

    // MARK: Preview

    private func preview(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            CompareView(before: model.before, after: model.after, divider: $divider)
                .frame(height: max(200, height))
                .clipShape(RoundedRectangle(cornerRadius: KV.Radius.tile, style: .continuous))
            Text(model.isBatch
                 ? "The first photo of \(model.assets.count). Every photo gets the same enhancement."
                 : "This is your result. The saved file is made at full size.")
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
            if model.isBatch {
                BatchQueueStrip(model: model)
            }
        }
        .padding(.top, KV.Space.s)
    }

    // MARK: Options

    private var options: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            group("Format") {
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(OutputFormat.exportFormats) { format in
                        KVChip(title: format.title, selected: model.options.format == format) { model.options.format = format }
                    }
                }
                Text(model.options.format.detail).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
            }

            group("Size") {
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(model.factors, id: \.self) { factor in
                        let size = ExportSize.factor(factor)
                        KVChip(title: size.title, selected: model.options.size == size) { model.selectSize(size) }
                            .accessibilityLabel(Text(factor == 1 ? "Full size" : "Upscale \(factor) times"))
                    }
                    ForEach(ExportSettings.sizeOptions.compactMap { $0 }, id: \.self) { long in
                        let size = ExportSize.longSide(long)
                        KVChip(title: size.title, selected: model.options.size == size) { model.selectSize(size) }
                    }
                    if model.canUpscale {
                        KVChip(title: "Custom", selected: isCustom) { model.selectSize(.custom(model.customLongSide)) }
                    }
                }
                if isCustom {
                    let row = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: KV.Space.s))
                        : AnyLayout(HStackLayout())
                    row {
                        Text("Long side").font(KV.Font.callout).foregroundStyle(KV.Palette.paper)
                        if !typeSize.isAccessibilitySize { Spacer() }
                        TextField("Pixels", value: $model.customLongSide, format: .number)
                            .keyboardType(.numberPad)
                            .focused($customFocused)
                            .multilineTextAlignment(.trailing)
                            .font(KV.Font.readout)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 120, minHeight: 44)
                            .padding(.horizontal, KV.Space.s)
                            .background(KV.Palette.raised, in: RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
                            .onSubmit { model.customChanged() }
                            .onChangeCompat(of: model.customLongSide) { _, _ in model.customTyped() }
                            .accessibilityLabel(Text("Long side in pixels"))
                        Text("px").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    }
                }
                let summary = model.sizeSummary
                Text(summary.text).font(KV.Font.readout).foregroundStyle(KV.Palette.paper)
                    .accessibilityIdentifier("enhance.size")
                if summary.capped {
                    Text("Limited to 8,192 px on the long side and 48 MP, so the photo is reduced before upscaling.")
                        .font(KV.Font.caption).foregroundStyle(KV.Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if model.options.format.usesQuality {
                group("Quality") {
                    KVSlider(amount: "Higher keeps more detail",
                             value: Binding(get: { model.options.quality * 100 }, set: { model.options.quality = $0 / 100 }),
                             range: 50...100, neutral: 92, unit: "%")
                }
            }

            group("Photo details") {
                PhotoDetailSwitches(keepDetails: $model.options.keepMetadata, removePrivate: $model.options.removePrivate)
            }

            actions
        }
        .disabled(model.rendering)
        .overlay(alignment: .bottom) { if model.rendering { progressPanel } }
    }

    private var isCustom: Bool {
        if case .custom = model.options.size { return true }
        return false
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            KVSectionTitle(text: title)
            content()
        }
    }

    // MARK: Actions

    private var actions: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OutputBar(make: { await model.make() }, resetKey: model.options.hashValue)
            ForEach(model.notes, id: \.self) { note in
                Text(note).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label("Your photos are processed on your device.", systemImage: "lock.shield")
                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: model.progress).tint(KV.Palette.tungsten)
            HStack {
                Text(model.isBatch
                     ? "Enhancing photo \(model.currentIndex + 1) of \(model.assets.count) at full size"
                     : "Enhancing at full size, \(Int((model.progress * 100).rounded())) %")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.paper)
                Spacer()
                Button("Cancel") { model.cancel() }
                    .font(KV.Font.label).foregroundStyle(KV.Palette.tungsten)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(KV.Space.m)
        .kvPanel(radius: KV.Radius.tile)
    }
}

/// The batch queue: every photo with its own progress.
struct BatchQueueStrip: View {
    @ObservedObject var model: EnhanceExportModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: KV.Space.s) {
                ForEach(Array(model.assets.enumerated()), id: \.offset) { index, _ in
                    tile(index: index)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func tile(index: Int) -> some View {
        let status = index < model.itemStatus.count ? model.itemStatus[index] : .waiting
        return ZStack {
            if index < model.thumbnails.count {
                Image(uiImage: model.thumbnails[index]).resizable().scaledToFill()
            } else {
                KV.Palette.raised
            }
            switch status {
            case .waiting:
                EmptyView()
            case .working(let value):
                Color.black.opacity(0.45)
                ProgressView(value: value).progressViewStyle(.circular).tint(KV.Palette.tungsten)
            case .done:
                Color.black.opacity(0.25)
                Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(KV.Palette.success)
            case .failed:
                Color.black.opacity(0.45)
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundStyle(KV.Palette.danger)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Photo \(index + 1), \(Self.describe(status))"))
    }

    static func describe(_ status: EnhanceExportModel.ItemStatus) -> String {
        switch status {
        case .waiting: return "waiting"
        case .working(let value): return "enhancing, \(Int((value * 100).rounded())) percent"
        case .done: return "done"
        case .failed: return "failed"
        }
    }
}
