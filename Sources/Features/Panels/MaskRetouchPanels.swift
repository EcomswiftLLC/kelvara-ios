import SwiftUI

struct MasksPanel: View {
    @ObservedObject var model: EditorModel
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Masks") {
                if model.recipe.masks.isEmpty {
                    Text("Masks apply light and color to part of the photo. Choose how to select it.")
                        .font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: KV.Space.s) {
                            ForEach(model.recipe.masks) { mask in
                                KVChip(title: mask.name, systemImage: mask.kind.symbol, selected: model.selectedMaskID == mask.id) {
                                    model.selectedMaskID = mask.id
                                    model.render(interactive: false)
                                }
                            }
                        }
                    }
                }
                Text("Add a mask").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(MaskKind.allCases) { kind in
                        KVChip(title: kind.title, systemImage: kind.symbol, selected: false) { model.addMask(kind) }
                            .accessibilityLabel(Text("Add \(kind.title.lowercased()) mask"))
                    }
                }
            }
            if let mask = model.selectedMask {
                selectedMask(mask)
            }
        }
        .alert("Rename mask", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.updateMask("Rename mask") { $0.name = String(name.prefix(30)) } }
            }
        }
    }

    @ViewBuilder
    private func selectedMask(_ mask: MaskLayer) -> some View {
        PanelSection(title: mask.name, reset: {
            model.updateMask("Reset mask adjustments") { $0.adjust = LocalAdjustment() }
        }) {
            Text(hint(mask.kind)).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Show mask overlay", isOn: Binding(get: { model.showMaskOverlay }, set: { v in
                model.showMaskOverlay = v
                model.render(interactive: false)
            }))
            .tint(KV.Palette.tungsten).frame(minHeight: 44)
            Toggle("Invert", isOn: Binding(get: { mask.inverted }, set: { v in model.updateMask("Invert mask") { $0.inverted = v } }))
                .tint(KV.Palette.tungsten).frame(minHeight: 44)
            if mask.kind == .brush || mask.kind.isAutomatic {
                Text(mask.kind == .brush ? "Brush" : "Refine with the brush").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
                FlowLayout(spacing: KV.Space.s) {
                    KVChip(title: "Paint", systemImage: "paintbrush.pointed", selected: !model.brushErase) { model.brushErase = false }
                    KVChip(title: "Erase", systemImage: "eraser", selected: model.brushErase) { model.brushErase = true }
                }
                KVSlider(title: "Brush size", value: $model.brushRadius, range: 0.005...0.15, neutral: 0.03, step: 0.001,
                         format: { "\(Int(($0 * 1000).rounded()))" })
                KVSlider(title: "Brush feather", value: $model.brushFeather, range: 0...1, neutral: 0.5, step: 0.01, format: Formats.percent)
            }
            if mask.kind == .radial {
                MaskSlider(model: model, title: "Width", keyPath: \.radiusX, range: 0.02...1, neutral: 0.22, step: 0.005, format: Formats.percent)
                MaskSlider(model: model, title: "Height", keyPath: \.radiusY, range: 0.02...1, neutral: 0.22, step: 0.005, format: Formats.percent)
                MaskSlider(model: model, title: "Feather", keyPath: \.feather, range: 0...1, neutral: 0.5, step: 0.01, format: Formats.percent)
            }
            MaskSlider(model: model, title: "Amount", keyPath: \.opacity, range: 0...1, neutral: 1, step: 0.01, format: Formats.percent)
            Group {
                MaskSlider(model: model, title: "Exposure", keyPath: \.adjust.exposure, range: -4...4, step: 0.05, format: Formats.ev)
                MaskSlider(model: model, title: "Contrast", keyPath: \.adjust.contrast)
                MaskSlider(model: model, title: "Highlights", keyPath: \.adjust.highlights)
                MaskSlider(model: model, title: "Shadows", keyPath: \.adjust.shadows)
                MaskSlider(model: model, title: "Temperature", keyPath: \.adjust.temperature)
                MaskSlider(model: model, title: "Tint", keyPath: \.adjust.tint)
                MaskSlider(model: model, title: "Saturation", keyPath: \.adjust.saturation)
                MaskSlider(model: model, title: "Clarity", keyPath: \.adjust.clarity)
                MaskSlider(model: model, title: "Sharpness", keyPath: \.adjust.sharpness)
            }
            FlowLayout(spacing: KV.Space.s) {
                Button {
                    newName = mask.name
                    renaming = true
                } label: { Label("Rename", systemImage: "pencil") }
                .buttonStyle(.kvSecondary)
                Button { model.duplicateSelectedMask() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    .buttonStyle(.kvSecondary)
                Button(role: .destructive) { model.deleteSelectedMask() } label: { Label("Delete", systemImage: "trash") }
                    .buttonStyle(.kvSecondary)
            }
        }
    }

    private func hint(_ kind: MaskKind) -> String {
        switch kind {
        case .brush: return "Paint on the photo where the adjustments should go."
        case .linear: return "Drag the two handles. The effect is full at the solid handle and fades out by the hollow one."
        case .radial: return "Drag the centre to move it and the hollow handles to resize. Invert it to adjust the outside."
        case .subject: return "Found on your device with Apple's Vision framework. Refine the edges with the brush."
        case .sky: return "Open sky found from the top of the frame by color and brightness. Refine it with the brush."
        case .background: return "Everything except the subject. Refine the edges with the brush."
        }
    }
}

struct RetouchPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Retouch", reset: {
                model.apply("Remove all spots") { $0.retouch.spots = [] }
            }) {
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(RetouchMode.allCases) { mode in
                        KVChip(title: mode.title, systemImage: mode.symbol, selected: model.retouchMode == mode) { model.retouchMode = mode }
                    }
                }
                Text(hint).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
                KVSlider(title: "Size", value: $model.retouchRadius, range: 0.005...0.12, neutral: 0.025, step: 0.001,
                         format: { "\(Int(($0 * 1000).rounded()))" })
                HStack {
                    Text(spotCount).font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    Spacer()
                    Button { model.removeLastSpot() } label: { Label("Undo last spot", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.kvQuiet)
                        .disabled(model.recipe.retouch.spots.isEmpty)
                }
            }
            PanelSection(title: "Skin") {
                KVSlider(title: "Skin smoothing", value: model.binding(\.retouch.skinSmoothing), range: 0...100, step: 1,
                         format: Formats.plain, onEditingChanged: { active in
                             if active { model.ensureFaces() }
                             model.editing(active, label: "Skin smoothing")
                         })
                Text(faceText).font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if model.recipe.retouch.skinSmoothing > 0 { model.ensureFaces() } }
    }

    private var hint: String {
        switch model.retouchMode {
        case .heal: return "Tap a spot to heal it. Texture comes from a nearby area and blends into the colors around the spot."
        case .clone: return "Tap to copy an area exactly, then drag the dashed circle to choose the source."
        case .remove: return "Tap a small object or blemish. Kelvara picks the best-matching nearby patch and heals it in."
        }
    }

    private var spotCount: String {
        let n = model.recipe.retouch.spots.count
        return n == 1 ? "1 spot" : "\(n) spots"
    }

    private var faceText: String {
        guard let faces = model.project.faces else { return "Smooths skin inside the faces Kelvara finds in the photo." }
        if faces.isEmpty { return "No face found in this photo." }
        return faces.count == 1 ? "1 face found." : "\(faces.count) faces found."
    }
}
