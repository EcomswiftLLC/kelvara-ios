import SwiftUI
import PhotosUI
import UIKit

/// Collage tool: pick 2 to 9 photos, choose a layout and shape, frame each photo, then save a 2160 px JPEG.
@MainActor
struct CollageView: View {
    @StateObject private var model = ClgModel()
    @StateObject private var selection = PhotoSelection()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var replaceItem: PhotosPickerItem? = nil
    @State private var notice: String? = nil
    @State private var isPreparing: Bool = false

    init() {}

    var body: some View {
        ToolScreen(title: "Collage", subtitle: "Arrange two to nine photos in one frame.") {
            if model.photos.count >= 2 {
                editor
            } else {
                pickStep
            }
        }
        .onChangeCompat(of: pickerItems) { _, items in
            Task { await loadPicked(items) }
        }
        .onChangeCompat(of: replaceItem) { _, item in
            guard let item, let index = model.selectedCell else { return }
            Task { await replace(index: index, with: item) }
        }
        .onChangeCompat(of: model.customColor) { _, _ in
            model.backdrop = .custom
        }
    }

    // MARK: - Pick step

    private var pickStep: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 9, selectionBehavior: .ordered, matching: .images) {
                PickPhotosPrompt(
                    title: "Choose photos",
                    detail: "Pick two to nine, in the order you want them placed. You can swap them later.",
                    systemImage: "square.grid.2x2"
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Choose two to nine photos"))
            .disabled(isBusy)

            MoreSources(limit: 9) { photos in
                selection.add(photos, maxPixel: PhotoLoader.collageMaxPixel)
                Task { await prepareFromSelection() }
            }

            if isBusy {
                loadingRow
            }
            if let notice {
                Text(notice)
                    .font(KV.Font.callout)
                    .foregroundStyle(KV.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isBusy: Bool { selection.isLoading || isPreparing }

    private var loadingRow: some View {
        HStack(spacing: KV.Space.s) {
            ProgressView().tint(KV.Palette.tungsten)
            Text("Opening photos").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            Group {
                photosRow
                canvasSection
                selectionBar
                KVHairline()
                layoutSection
                KVHairline()
            }
            Group {
                shapeSection
                KVHairline()
                styleSection
                KVHairline()
                backgroundSection
                KVHairline()
                exportSection
            }
        }
    }

    private var photosRow: some View {
        HStack(spacing: KV.Space.s) {
            Text("\(model.photos.count) photos")
                .font(KV.Font.callout)
                .foregroundStyle(KV.Palette.ash)
            if isBusy {
                ProgressView().tint(KV.Palette.tungsten)
            }
            Spacer(minLength: KV.Space.s)
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 9, selectionBehavior: .ordered, matching: .images) {
                Text("Change photos")
            }
            .buttonStyle(.kvQuiet)
            .accessibilityLabel(Text("Change photos"))
            .disabled(isBusy)
        }
    }

    private var canvasSection: some View {
        let ratio: CGFloat = model.aspect.ratio
        let containerRatio: CGFloat = max(ratio, 0.8)
        return Color.clear
            .aspectRatio(containerRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay(
                GeometryReader { geo in
                    ClgCanvasView(
                        model: model,
                        size: CollageView.fitted(ratio: ratio, in: geo.size),
                        onTap: { index in tapCell(index) }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            )
    }

    @ViewBuilder
    private var selectionBar: some View {
        if model.isSwapping {
            HStack(spacing: KV.Space.s) {
                Text("Tap another photo to swap places.")
                    .font(KV.Font.callout)
                    .foregroundStyle(KV.Palette.paper)
                Spacer(minLength: KV.Space.s)
                Button("Cancel") {
                    model.isSwapping = false
                }
                .buttonStyle(.kvQuiet)
                .accessibilityLabel(Text("Cancel swap"))
            }
        } else if let index = model.selectedCell, index < model.photos.count {
            selectedActions(index: index)
        } else {
            Text("Tap a photo to move, zoom, swap or replace it.")
                .font(KV.Font.callout)
                .foregroundStyle(KV.Palette.ash)
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private func selectedActions(index: Int) -> some View {
        HStack(spacing: 0) {
            Button {
                KVHaptics.tap()
                model.isSwapping = true
            } label: {
                ClgActionLabel(title: "Swap", systemImage: "arrow.left.arrow.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Swap with another photo"))

            PhotosPicker(selection: $replaceItem, matching: .images) {
                ClgActionLabel(title: "Replace", systemImage: symbolCompat("photo.badge.plus", else: "photo.on.rectangle.angled"))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Replace this photo"))

            Button {
                KVHaptics.tap()
                model.resetFraming(at: index)
            } label: {
                ClgActionLabel(title: "Reset", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Reset framing"))

            Button {
                model.selectedCell = nil
            } label: {
                ClgActionLabel(title: "Done", systemImage: "checkmark", active: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Done editing this photo"))
        }
        .background(KV.Palette.slate, in: RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous))
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            HStack {
                Text("Layout").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
                Spacer()
                Text(model.layout?.name ?? "")
                    .font(KV.Font.label)
                    .foregroundStyle(KV.Palette.paper)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: KV.Space.s) {
                    ForEach(model.layouts) { layout in
                        ClgLayoutThumb(layout: layout, selected: layout.id == model.layout?.id) {
                            KVHaptics.tap()
                            model.layoutID = layout.id
                        }
                    }
                }
                .padding(.horizontal, KV.Space.m)
            }
            .padding(.horizontal, -KV.Space.m)
        }
    }

    private var shapeSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            Text("Shape").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
            KVChipRow {
                ForEach(ClgAspect.allCases) { aspect in
                    KVChip(title: aspect.title, selected: model.aspect == aspect) {
                        model.aspect = aspect
                    }
                    .accessibilityLabel(Text(aspect.spokenName))
                }
            }
            .padding(.horizontal, -KV.Space.m)
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            KVSlider(amount: "Spacing", value: $model.spacing, range: 0...40, neutral: 8)
            KVSlider(amount: "Corner radius", value: $model.cornerRadius, range: 0...60, neutral: 0)
            KVSlider(amount: "Outer margin", value: $model.margin, range: 0...40, neutral: 0)
        }
    }

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            Text("Background").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: KV.Space.s) {
                    ForEach(presetBackdrops) { backdrop in
                        ClgSwatchChip(
                            title: backdrop.title,
                            color: swatchColor(backdrop),
                            selected: model.backdrop == backdrop
                        ) {
                            model.backdrop = backdrop
                        }
                    }
                    customColorControl
                }
                .padding(.horizontal, KV.Space.m)
            }
            .padding(.horizontal, -KV.Space.m)
        }
    }

    private var presetBackdrops: [ClgBackdrop] {
        ClgBackdrop.allCases.filter { $0 != .custom }
    }

    private var customColorControl: some View {
        HStack(spacing: 6) {
            ColorPicker("Custom background color", selection: $model.customColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 44, height: 44)
            Text("Custom")
                .font(KV.Font.label)
                .foregroundStyle(model.backdrop == .custom ? KV.Palette.tungsten : KV.Palette.ash)
                .accessibilityHidden(true)
        }
        .padding(.trailing, KV.Space.s)
        .accessibilityElement(children: .contain)
    }

    private func swatchColor(_ backdrop: ClgBackdrop) -> Color {
        switch backdrop {
        case .black: return Color.black
        case .white: return Color.white
        case .amber: return KV.Palette.tungsten
        case .graphite: return KV.Palette.raised
        case .custom: return model.customColor
        }
    }

    @ViewBuilder
    private var exportSection: some View {
        VStack(alignment: .leading, spacing: KV.Space.m) {
            if model.exportItems.isEmpty {
                createButton
                Text("Saved as a JPEG, \(exportSizeText) pixels.")
                    .font(KV.Font.caption)
                    .foregroundStyle(KV.Palette.ash)
            } else {
                readyRow
                OutputBar(items: model.exportItems)
            }
            if let error = model.errorMessage {
                Text(error)
                    .font(KV.Font.callout)
                    .foregroundStyle(KV.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var createButton: some View {
        Button {
            model.selectedCell = nil
            model.isSwapping = false
            Task { await model.export() }
        } label: {
            HStack(spacing: 8) {
                if model.isRendering {
                    ProgressView().tint(KV.Palette.onTungsten)
                }
                Text(model.isRendering ? "Creating collage" : "Create collage")
            }
        }
        .buttonStyle(.kvPrimaryWide)
        .disabled(model.isRendering || model.layout == nil)
    }

    private var readyRow: some View {
        HStack(spacing: KV.Space.m) {
            if let preview = model.exportPreview {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Collage ready").font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                Text(readyDetail).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var exportSizeText: String {
        let size = ClgRenderer.canvasSize(aspect: model.aspect.ratio, longSide: ClgModel.exportLongSide)
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    private var readyDetail: String {
        let bytes = model.exportItems.first?.data.count ?? 0
        return "JPEG, \(exportSizeText) px, \(ByteText.string(bytes))"
    }

    // MARK: - Actions

    private func tapCell(_ index: Int) {
        KVHaptics.tap()
        if model.isSwapping {
            if let source = model.selectedCell, source != index {
                model.swapCells(source, index)
                model.selectedCell = index
            }
            model.isSwapping = false
        } else {
            model.selectedCell = model.selectedCell == index ? nil : index
        }
    }

    private func loadPicked(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        notice = nil
        await selection.load(items, maxPixel: PhotoLoader.collageMaxPixel)
        await prepareFromSelection()
    }

    private func prepareFromSelection() async {
        let picked: [LoadedPhoto] = Array(selection.photos.prefix(9))
        guard picked.count >= 2 || selection.photos.isEmpty else {
            notice = "Choose at least two photos to make a collage."
            if !model.photos.isEmpty { model.errorMessage = notice }
            return
        }
        guard !picked.isEmpty else {
            notice = "These photos could not be opened. Choose others."
            if !model.photos.isEmpty { model.errorMessage = notice }
            return
        }
        isPreparing = true
        // Decoding the files and making the screen copies both happen in the background. A file that cannot be
        // decoded is counted and left out, never drawn as an empty cell.
        let result: (photos: [ClgPhoto], failed: Int) = await Task.detached(priority: .userInitiated) { () -> (photos: [ClgPhoto], failed: Int) in
            var prepared: [ClgPhoto] = []
            var failed = 0
            for photo in picked {
                if let full = photo.decodedImage {
                    prepared.append(ClgPhoto(full: full))
                } else {
                    failed += 1
                }
            }
            return (prepared, failed)
        }.value
        isPreparing = false
        let unopened = selection.failedCount + result.failed
        guard result.photos.count >= 2 else {
            notice = result.photos.isEmpty
                ? "These photos could not be opened. Choose others."
                : "Only one photo could be opened. Choose at least two photos to make a collage."
            if !model.photos.isEmpty { model.errorMessage = notice }
            return
        }
        model.setPhotos(result.photos)
        if unopened > 0 {
            model.errorMessage = unopened == 1
                ? "One photo could not be opened and was left out."
                : "\(unopened) photos could not be opened and were left out."
        }
    }

    private func replace(index: Int, with item: PhotosPickerItem) async {
        defer { replaceItem = nil }
        guard let loaded = await PhotoLoader.load(item, maxPixel: PhotoLoader.collageMaxPixel, lazy: true) else {
            model.errorMessage = "That photo could not be opened. Choose another."
            return
        }
        let photo: ClgPhoto? = await Task.detached(priority: .userInitiated) { () -> ClgPhoto? in
            guard let full = loaded.decodedImage else { return nil }
            return ClgPhoto(full: full)
        }.value
        guard let photo else {
            model.errorMessage = "That photo could not be opened. Choose another."
            return
        }
        model.replacePhoto(at: index, with: photo)
        model.errorMessage = nil
    }

    // MARK: - Geometry

    static func fitted(ratio: CGFloat, in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0, ratio > 0 else { return .zero }
        if box.width / box.height > ratio {
            return CGSize(width: (box.height * ratio).rounded(.down), height: box.height.rounded(.down))
        }
        return CGSize(width: box.width.rounded(.down), height: (box.width / ratio).rounded(.down))
    }
}
