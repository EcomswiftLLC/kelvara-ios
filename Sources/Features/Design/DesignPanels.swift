import SwiftUI
import UIKit

// MARK: - Shared pieces

struct SwatchRow: View {
    let selected: UInt32
    var allowsCustom: Bool = true
    let onPick: (UInt32) -> Void

    var body: some View {
        KVChipRow {
            ForEach(Swatches.colors, id: \.self) { hex in
                Button {
                    onPick(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(KV.Palette.paper.opacity(0.3), lineWidth: 1))
                        .overlay(Circle().strokeBorder(KV.Palette.tungsten, lineWidth: selected == hex ? 2.5 : 0).padding(-4))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(Swatches.name(for: hex)))
                .accessibilityAddTraits(selected == hex ? .isSelected : [])
            }
            if allowsCustom {
                ColorPicker("Custom color", selection: Binding(
                    get: { Color(hex: selected) },
                    set: { onPick($0.hexValue) }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 44, height: 44)
            }
        }
    }
}

/// Header of a panel: the tool name, an optional reset, and a button that closes the tool.
struct DesignPanelHeader: View {
    let title: String
    var onReset: (() -> Void)? = nil
    let onDone: () -> Void

    var body: some View {
        HStack {
            Text(title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let onReset {
                Button(action: onReset) {
                    Text("Reset").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .font(KV.Font.label)
                .foregroundStyle(KV.Palette.ash)
            }
            Button(action: onDone) {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(KV.Palette.onTungsten)
                    .frame(width: 44, height: 44)
                    .background(KV.Palette.tungsten, in: Capsule())
            }
            .accessibilityLabel(Text("Done"))
            .accessibilityIdentifier("design.done")
        }
        .padding(.horizontal, KV.Space.m)
    }
}

// MARK: - Text

struct TextPanel: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Text", onDone: { model.tool = nil })
            if let style = model.selectedTextStyle, let id = model.selectedOverlay {
                editor(style: style, id: id)
            } else {
                VStack(spacing: KV.Space.s) {
                    Text("Add a title or caption, then drag, pinch and rotate it on the photo.")
                        .font(KV.Font.callout)
                        .foregroundStyle(KV.Palette.ash)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, KV.Space.l)
                    Button { model.addText() } label: { Label("Add text", systemImage: "plus") }
                        .buttonStyle(.kvPrimary)
                        .accessibilityIdentifier("design.addText")
                }
                .padding(.vertical, KV.Space.s)
            }
        }
    }

    private func editor(style: TextStyle, id: UUID) -> some View {
        VStack(spacing: KV.Space.s) {
            HStack(spacing: KV.Space.s) {
                TextField("Your text", text: textBinding(id), axis: .vertical)
                    .lineLimit(1...3)
                    .font(KV.Font.body)
                    .foregroundStyle(KV.Palette.paper)
                    .tint(KV.Palette.tungsten)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(KV.Palette.raised, in: RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
                    .accessibilityIdentifier("design.textField")
                KVIconButton(symbol: "plus", label: "Add another text") { model.addText() }
                KVIconButton(symbol: "plus.square.on.square", label: "Duplicate") { model.duplicateSelected() }
                KVIconButton(symbol: "trash", label: "Delete") { model.deleteSelected() }
            }
            .padding(.horizontal, KV.Space.m)
            KVChipRow {
                ForEach(FontChoice.allCases) { choice in
                    let selected = style.font == choice
                    Button {
                        change(id) { $0.font = choice }
                    } label: {
                        Text(choice.title)
                            .font(Font(choice.uiFont(size: 15) as CTFont))
                            .foregroundStyle(selected ? KV.Palette.onTungsten : KV.Palette.paper)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(selected ? KV.Palette.tungsten : KV.Palette.raised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            SwatchRow(selected: style.colorHex) { hex in change(id) { $0.colorHex = hex } }
            KVChipRow {
                ForEach(TextBackground.allCases) { plate in
                    KVChip(title: plate.title, selected: style.background == plate) { change(id) { $0.background = plate } }
                }
                KVChip(title: "Shadow", selected: style.shadow) { change(id) { $0.shadow.toggle() } }
            }
            KVSlider(amount: "Size",
                     value: Binding(get: { style.size * 100 }, set: { value in updateStyle(id) { $0.size = value / 100 } }),
                     range: 3...30, neutral: 9,
                     onEditingChanged: { editing in if editing { model.checkpoint() } })
                .padding(.horizontal, KV.Space.m)
        }
    }

    private func textBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { model.selectedTextStyle?.text ?? "" },
                set: { value in updateStyle(id) { $0.text = value } })
    }

    private func change(_ id: UUID, _ edit: (inout TextStyle) -> Void) {
        model.checkpoint()
        updateStyle(id, edit)
    }

    private func updateStyle(_ id: UUID, _ edit: (inout TextStyle) -> Void) {
        model.updateOverlay(id) { overlay in
            if case .text(var style) = overlay.content {
                edit(&style)
                overlay.content = .text(style)
            }
        }
    }
}

// MARK: - Stickers

struct StickerPanel: View {
    @ObservedObject var model: DesignModel
    @State private var category: String = "Smiles"
    @State private var symbolColor: UInt32 = 0xFFFFFF

    private let emoji: [(name: String, items: [String])] = [
        ("Smiles", ["😀", "😂", "😍", "🥰", "😎", "🤩", "😘", "😜", "🤔", "😴", "🥳", "😇", "🤗", "😭", "😡", "🙌"]),
        ("Love", ["❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "💖", "💕", "💞", "😻", "💋", "🌹", "💍", "🎁"]),
        ("Sparkle", ["✨", "💫", "🌟", "⭐️", "🔥", "💥", "💯", "🎉", "🎊", "🏆", "👑", "💎", "🌈", "☀️", "🌙", "⚡️"]),
        ("Nature", ["🌸", "🌺", "🌻", "🌿", "🍀", "🌴", "🌊", "🏔️", "🌅", "🦋", "🐶", "🐱", "🦁", "🐼", "🦄", "🌍"]),
        ("Food", ["🍕", "🍔", "🍟", "🍣", "🍩", "🍰", "🍓", "🍉", "🥑", "☕️", "🍷", "🍹", "🥂", "🍿", "🌮", "🍦"]),
        ("Travel", ["✈️", "🚗", "🏝️", "🗼", "🗽", "🏖️", "⛺️", "🎡", "📸", "🧳", "🗺️", "🚲", "⛵️", "🚀", "🏙️", "🎭"]),
        ("Hands", ["👍", "👏", "🙏", "💪", "✌️", "🤞", "👌", "🤙", "👋", "🫶", "👀", "🧿", "💬", "💭", "✅", "❌"]),
    ]

    private let symbols: [(name: String, spoken: String)] = [
        ("arrow.up.right", "Arrow up and right"), ("arrow.right", "Arrow right"), ("heart.fill", "Heart"),
        ("star.fill", "Star"), ("sparkle", "Sparkle"), ("bolt.fill", "Lightning"), ("flame.fill", "Flame"),
        ("crown.fill", "Crown"), ("sun.max.fill", "Sun"), ("moon.fill", "Moon"), ("leaf.fill", "Leaf"),
        ("camera.fill", "Camera"), ("music.note", "Music note"), ("location.fill", "Location arrow"),
        ("checkmark.circle.fill", "Check mark"), ("xmark.circle.fill", "Cross"),
        ("exclamationmark.circle.fill", "Exclamation"), ("questionmark.circle.fill", "Question"), ("circle", "Circle"),
        ("square", "Square"), ("triangle", "Triangle"), ("hexagon", "Hexagon"), ("diamond.fill", "Diamond"),
        ("seal.fill", "Seal"),
    ]

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Stickers", onDone: { model.tool = nil })
            KVChipRow {
                ForEach(emoji, id: \.name) { group in
                    KVChip(title: group.name, selected: category == group.name) { category = group.name }
                }
                KVChip(title: "Shapes", selected: category == "Shapes") { category = "Shapes" }
            }
            if category == "Shapes" {
                SwatchRow(selected: symbolColor, allowsCustom: false) { hex in
                    symbolColor = hex
                    recolorSelected(hex)
                }
                KVChipRow {
                    ForEach(symbols, id: \.name) { symbol in
                        stickerButton(label: symbol.spoken) {
                            model.addSymbol(symbol.name, colorHex: symbolColor)
                        } content: {
                            Image(systemName: symbol.name)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Color(hex: symbolColor))
                        }
                    }
                }
            } else {
                KVChipRow {
                    ForEach(emoji.first(where: { $0.name == category })?.items ?? [], id: \.self) { item in
                        stickerButton(label: "Sticker \(item)") {
                            model.addEmoji(item)
                        } content: {
                            Text(item).font(.system(size: 30))
                        }
                    }
                }
            }
            if model.selectedOverlay != nil, model.selectedTextStyle == nil {
                HStack(spacing: KV.Space.s) {
                    KVIconButton(symbol: "plus.square.on.square", label: "Duplicate") { model.duplicateSelected() }
                    KVIconButton(symbol: "square.3.layers.3d.top.filled", label: "Bring to front") { model.bringSelectedToFront() }
                    KVIconButton(symbol: "trash", label: "Delete") { model.deleteSelected() }
                    Spacer()
                    Text("Drag, pinch and rotate on the photo")
                        .font(KV.Font.caption)
                        .foregroundStyle(KV.Palette.ash)
                }
                .padding(.horizontal, KV.Space.m)
            }
        }
    }

    private func stickerButton<Content: View>(label: String, action: @escaping () -> Void,
                                              @ViewBuilder content: () -> Content) -> some View {
        Button {
            action()
            KVHaptics.tap()
        } label: {
            content()
                .frame(width: 52, height: 52)
                .background(KV.Palette.raised, in: RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func recolorSelected(_ hex: UInt32) {
        guard let id = model.selectedOverlay else { return }
        model.checkpoint()
        model.updateOverlay(id) { overlay in
            if case .symbol(var style) = overlay.content {
                style.colorHex = hex
                overlay.content = .symbol(style)
            }
        }
    }
}

// MARK: - Draw

struct DrawPanel: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Draw", onDone: { model.tool = nil })
            HStack(alignment: .top, spacing: KV.Space.s) {
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(PenKind.allCases) { kind in
                        KVChip(title: kind.title, selected: model.penKind == kind) { model.penKind = kind }
                    }
                }
                KVIconButton(symbol: "arrow.uturn.backward", label: "Remove last stroke", disabled: model.state.strokes.isEmpty) {
                    model.commit { $0.strokes.removeLast() }
                }
                KVIconButton(symbol: "trash", label: "Clear drawing", disabled: model.state.strokes.isEmpty) {
                    model.commit { $0.strokes.removeAll() }
                }
            }
            .padding(.horizontal, KV.Space.m)
            SwatchRow(selected: model.penColorHex) { model.penColorHex = $0 }
            KVSlider(amount: "Brush size",
                     value: Binding(get: { model.penWidth * 1000 }, set: { model.penWidth = $0 / 1000 }),
                     range: 2...40, neutral: 12)
                .padding(.horizontal, KV.Space.m)
        }
    }
}

// MARK: - Blur

struct BlurPanel: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Blur", onDone: { model.tool = nil })
            HStack(alignment: .top, spacing: KV.Space.s) {
                FlowLayout(spacing: KV.Space.s) {
                    ForEach(BlurMode.allCases) { mode in
                        KVChip(title: mode.title, selected: model.blurMode == mode) { model.blurMode = mode }
                    }
                }
                KVIconButton(symbol: "arrow.uturn.backward", label: "Remove last stroke", disabled: model.state.blurs.isEmpty) {
                    model.commit { $0.blurs.removeLast() }
                }
                KVIconButton(symbol: "trash", label: "Clear effect", disabled: model.state.blurs.isEmpty) {
                    model.commit { $0.blurs.removeAll() }
                }
            }
            .padding(.horizontal, KV.Space.m)
            Text("Paint over a face, a number plate or any detail. Blur and pixelate reduce detail but may not hide it, so cover anything sensitive with a Draw stroke.")
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KV.Space.m)
            KVSlider(amount: "Brush size",
                     value: Binding(get: { model.blurWidth * 100 }, set: { model.blurWidth = $0 / 100 }),
                     range: 2...25, neutral: 8)
                .padding(.horizontal, KV.Space.m)
            KVSlider(amount: "Strength",
                     value: Binding(get: { model.state.blurStrength }, set: { model.state.blurStrength = $0 }),
                     range: DesignPipeline.minBlurStrength...100, neutral: 60,
                     onEditingChanged: { editing in if editing { model.checkpoint() } })
                .padding(.horizontal, KV.Space.m)
        }
    }
}

// MARK: - Cut-out

struct CutoutPanel: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Cut out", onReset: model.cutoutReady ? restore : nil, onDone: { model.tool = nil })
            if !model.cutoutReady {
                Text("Lift the main subject off its background. This runs on your device.")
                    .font(KV.Font.callout)
                    .foregroundStyle(KV.Palette.ash)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, KV.Space.l)
                Button {
                    Task { await model.makeCutout() }
                } label: {
                    HStack(spacing: 8) {
                        if model.isCutting { ProgressView().tint(KV.Palette.onTungsten) }
                        Text(model.isCutting ? "Finding the subject" : "Remove background")
                    }
                }
                .buttonStyle(.kvPrimary)
                .disabled(model.isCutting)
                .accessibilityIdentifier("design.removeBackground")
                if let notice = model.notice {
                    Text(notice)
                        .font(KV.Font.caption)
                        .foregroundStyle(KV.Palette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, KV.Space.l)
                        .accessibilityIdentifier("design.notice")
                }
            } else {
                KVChipRow {
                    ForEach(BackgroundMode.allCases) { mode in
                        KVChip(title: mode.title, selected: model.state.background.mode == mode) {
                            model.commit { $0.background.mode = mode }
                        }
                    }
                }
                if model.state.background.mode == .color {
                    SwatchRow(selected: model.state.background.colorHex) { hex in
                        model.commit { $0.background.colorHex = hex }
                    }
                }
                if model.state.background.mode == .transparent {
                    Text("A transparent background is saved as PNG or HEIC.")
                        .font(KV.Font.caption)
                        .foregroundStyle(KV.Palette.ash)
                }
            }
        }
    }

    private func restore() {
        model.commit { $0.background = BackgroundState() }
    }
}

// MARK: - Frame

struct FramePanel: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        VStack(spacing: KV.Space.s) {
            DesignPanelHeader(title: "Frame", onReset: { model.commit { $0.frame = FrameState() } }, onDone: { model.tool = nil })
            KVChipRow {
                ForEach(FrameFit.allCases) { fit in
                    KVChip(title: fit.title, selected: model.state.frame.fit == fit) { model.commit { $0.frame.fit = fit } }
                }
            }
            if model.state.frame.fit != .off {
                KVChipRow {
                    KVChip(title: "Blurred photo", selected: model.state.frame.blurFill) {
                        model.commit { $0.frame.blurFill = true }
                    }
                    KVChip(title: "Solid color", selected: !model.state.frame.blurFill) {
                        model.commit { $0.frame.blurFill = false }
                    }
                }
                if !model.state.frame.blurFill {
                    SwatchRow(selected: model.state.frame.fillHex) { hex in model.commit { $0.frame.fillHex = hex } }
                }
            }
            KVSlider(amount: "Border",
                     value: Binding(get: { model.state.frame.border }, set: { model.state.frame.border = $0 }),
                     range: 0...20, neutral: 0, unit: "%",
                     onEditingChanged: { editing in if editing { model.checkpoint() } })
                .padding(.horizontal, KV.Space.m)
            if model.state.frame.border > 0 {
                SwatchRow(selected: model.state.frame.borderHex) { hex in model.commit { $0.frame.borderHex = hex } }
            }
        }
    }
}
