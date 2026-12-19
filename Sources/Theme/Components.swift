import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Buttons

enum KVButtonKind { case primary, secondary, quiet }

struct KVButtonStyle: ButtonStyle {
    var kind: KVButtonKind = .primary
    var fullWidth: Bool = false
    var horizontalPadding: CGFloat = KV.Space.l
    var minHeight: CGFloat = 50
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(KV.Font.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, minHeight < 50 ? 8 : 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .background(background(pressed: configuration.isPressed))
            .overlay(
                RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous)
                    .strokeBorder(kind == .secondary ? KV.Palette.lineStrong : Color.clear, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: KV.Radius.control, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return KV.Palette.onTungsten
        case .secondary: return KV.Palette.paper
        case .quiet: return KV.Palette.tungsten
        }
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        switch kind {
        case .primary:
            pressed ? KV.Palette.tungstenDeep : KV.Palette.tungsten
        case .secondary:
            pressed ? KV.Palette.raisedStrong : KV.Palette.raised
        case .quiet:
            Color.clear
        }
    }
}

extension ButtonStyle where Self == KVButtonStyle {
    static var kvPrimary: KVButtonStyle { KVButtonStyle(kind: .primary) }
    static var kvPrimaryWide: KVButtonStyle { KVButtonStyle(kind: .primary, fullWidth: true) }
    static var kvSecondary: KVButtonStyle { KVButtonStyle(kind: .secondary) }
    static var kvSecondaryWide: KVButtonStyle { KVButtonStyle(kind: .secondary, fullWidth: true) }
    static var kvQuiet: KVButtonStyle { KVButtonStyle(kind: .quiet) }
}

/// Round icon button with a 44 pt target.
struct KVIconButton: View {
    let symbol: String
    let label: String
    var disabled: Bool = false
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? KV.Palette.onTungsten : KV.Palette.paper)
                .frame(width: 44, height: 44)
                .background(active ? KV.Palette.tungsten : KV.Palette.raised.opacity(0.9), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Small pill for options (format, size, blend mode, mask kind).
struct KVChip: View {
    let title: String
    var systemImage: String? = nil
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                }
                Text(title).font(KV.Font.label).lineLimit(1).fixedSize()
            }
            .foregroundStyle(selected ? KV.Palette.onTungsten : KV.Palette.paper)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(selected ? KV.Palette.tungsten : KV.Palette.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Lays children out left to right and wraps instead of truncating.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth + 0.5 {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let lines = rows(maxWidth: maxWidth, subviews: subviews)
        var height: CGFloat = 0
        var widest: CGFloat = 0
        for (i, line) in lines.enumerated() {
            let lineWidth = line.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, line.count - 1))
            widest = max(widest, lineWidth)
            height += (line.map { $0.size.height }.max() ?? 0) + (i > 0 ? spacing : 0)
        }
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let lines = rows(maxWidth: proposal.width ?? bounds.width, subviews: subviews)
        var y = bounds.minY
        for line in lines {
            var x = bounds.minX
            let lineHeight = line.map { $0.size.height }.max() ?? 0
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += lineHeight + spacing
        }
    }
}

/// A row of chips that scrolls sideways.
struct KVChipRow<Content: View>: View {
    var inset: CGFloat = KV.Space.m
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: KV.Space.s) { content() }
                .padding(.horizontal, inset)
        }
    }
}

struct KVHairline: View {
    var body: some View {
        Rectangle().fill(KV.Palette.line).frame(height: 1)
    }
}

struct KVSectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(KV.Font.label)
            .foregroundStyle(KV.Palette.ash)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct KVHeader: View {
    let title: String
    var subtitle: String? = nil
    var size: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).kvDisplay(size)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KVRow: View {
    let title: String
    let symbol: String
    var value: String? = nil
    /// A second line under the title, for a row that only states something.
    var detail: String? = nil
    /// A row that only states something and cannot be tapped: its icon is muted so it does not look like a control.
    var muted: Bool = false
    var showsChevron: Bool = true
    var external: Bool = false

    var body: some View {
        HStack(spacing: KV.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(muted ? KV.Palette.ash : KV.Palette.tungsten)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KV.Font.body).foregroundStyle(KV.Palette.paper)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).font(KV.Font.callout).foregroundStyle(KV.Palette.ash).multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(systemName: external ? "arrow.up.right" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(KV.Palette.ash)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

// MARK: - Adjustment slider

/// The editing slider: a fine track that fills from its neutral point, the value on the right, double-tap to reset.
/// VoiceOver adjusts it in steps; the label and value are read together.
/// The visible height of the editor's tool panel. Controls that take every drag for themselves (the tone curve, the
/// colour wheel) size themselves to it, so part of the panel is always free to scroll with a finger.
private struct KVPanelViewportKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

extension EnvironmentValues {
    var kvPanelViewport: CGFloat {
        get { self[KVPanelViewportKey.self] }
        set { self[KVPanelViewportKey.self] = newValue }
    }
}

enum KVDragArea {
    /// Side of a square drag area (curve, wheel) in a panel `viewport` points tall: at most `largest`, and never
    /// taller than the visible panel minus `free` points, so it is narrower than the panel and its sides scroll.
    static func side(largest: CGFloat, smallest: CGFloat, viewport: CGFloat, free: CGFloat = 48) -> CGFloat {
        guard viewport.isFinite else { return largest }
        return min(largest, max(smallest, viewport - free))
    }
}

#if DEBUG
/// Debug-build switch for CI diagnostics.
enum KVDebugSwitches {
    static let plainSliders = UserDefaults.standard.bool(forKey: "kvPlainSliders")
}
#endif

struct KVSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var neutral: Double = 0
    var step: Double = 1
    var format: (Double) -> String = { v in
        let r = Int(v.rounded())
        return r > 0 ? "+\(r)" : "\(r)"
    }
    var gradient: LinearGradient? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    @State private var startValue: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(KV.Font.label).foregroundStyle(value == neutral ? KV.Palette.ash : KV.Palette.paper)
                Spacer()
                Text(format(value)).font(KV.Font.readout)
                    .foregroundStyle(value == neutral ? KV.Palette.ash : KV.Palette.tungsten)
            }
            GeometryReader { geo in
                // The track is inset by the knob radius so the knob never leaves the panel at either end.
                let inset: CGFloat = 12
                let width = max(geo.size.width - inset * 2, 1)
                let span = range.upperBound - range.lowerBound
                let x = inset + CGFloat((value - range.lowerBound) / span) * width
                let x0 = inset + CGFloat((neutral - range.lowerBound) / span) * width
                ZStack(alignment: .leading) {
                    if let gradient {
                        Capsule().fill(gradient).frame(width: width, height: 4).opacity(0.85).offset(x: inset)
                    } else {
                        Capsule().fill(KV.Palette.raisedStrong).frame(width: width, height: 4).offset(x: inset)
                        Capsule().fill(KV.Palette.tungsten)
                            .frame(width: abs(x - x0), height: 4)
                            .offset(x: min(x, x0))
                    }
                    Rectangle().fill(KV.Palette.smoke).frame(width: 1, height: 10).offset(x: x0 - 0.5)
                    Circle()
                        .fill(KV.Palette.paper)
                        .frame(width: dragging ? 24 : 20, height: dragging ? 24 : 20)
                        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                        .offset(x: x - (dragging ? 12 : 10))
                }
                .frame(height: 44)
                .overlay {
                    #if DEBUG
                    if !KVDebugSwitches.plainSliders { touchLayer(width: width, span: span) }
                    #else
                    touchLayer(width: width, span: span)
                    #endif
                }
            }
            .frame(height: 44)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(format(value)))
        .accessibilityAction(named: Text("Reset")) {
            onEditingChanged(true)
            value = neutral
            onEditingChanged(false)
        }
        .accessibilityAdjustableAction { direction in
            let unit = max(step, (range.upperBound - range.lowerBound) / 50)
            onEditingChanged(true)
            switch direction {
            case .increment: value = snap(value + unit)
            case .decrement: value = snap(value - unit)
            @unknown default: break
            }
            onEditingChanged(false)
        }
    }

    /// A UIKit pan that only starts for a mostly sideways movement: a vertical swipe that lands on the slider goes to
    /// the panel's scroll view instead (a SwiftUI drag here kept the panel from scrolling).
    private func touchLayer(width: CGFloat, span: Double) -> KVHorizontalPan {
        KVHorizontalPan(
            onBegan: {
                dragging = true
                startValue = value
                onEditingChanged(true)
            },
            onChanged: { dx in
                // Relative drag: the value follows the finger without jumping to where it landed.
                value = snap(startValue + Double(dx / width) * span)
            },
            onEnded: { endDrag() },
            onDoubleTap: {
                onEditingChanged(true)
                value = neutral
                onEditingChanged(false)
            }
        )
    }

    private func endDrag() {
        if dragging {
            dragging = false
            onEditingChanged(false)
        }
    }

    private func snap(_ v: Double) -> Double {
        let clamped = min(max(v, range.lowerBound), range.upperBound)
        let stepped = (clamped / step).rounded() * step
        // A small magnetic zone around the neutral point makes it easy to return to "no change".
        let span = range.upperBound - range.lowerBound
        if abs(stepped - neutral) < span * 0.012 { return neutral }
        return min(max(stepped, range.lowerBound), range.upperBound)
    }
}

// MARK: - Brand mark

/// The Kelvara mark: an aperture ring whose stroke runs through the Kelvin gradient, warm to daylight.
struct KelvaraMark: View {
    var lineWidth: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [Color(hex: 0xF0A45A), Color(hex: 0xEDE6D6), Color(hex: 0x8FB8E8), Color(hex: 0xF0A45A)],
                                        center: .center),
                        lineWidth: lineWidth)
                Circle()
                    .fill(KV.Palette.paper)
                    .frame(width: side * 0.22, height: side * 0.22)
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension KVSlider {
    /// A plain amount with a unit ("75%", "500 KB") for the tools. `neutral` is where a double tap returns to.
    init(amount title: String, value: Binding<Double>, range: ClosedRange<Double>, neutral: Double, unit: String = "",
         decimals: Int = 0, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.init(title: title, value: value, range: range, neutral: neutral,
                  step: pow(10, -Double(decimals)),
                  format: { String(format: "%.\(decimals)f", $0) + unit },
                  onEditingChanged: onEditingChanged)
    }
}

enum KVHaptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// A pan that remembers where the finger touched down, so a slider can follow the whole movement of the finger.
final class KVPanRecognizer: UIPanGestureRecognizer {
    private(set) var touchDown: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if touchDown == nil, let t = touches.first { touchDown = t.location(in: view) }
    }

    override func reset() {
        super.reset()
        touchDown = nil
    }

    /// Horizontal distance from the touch-down point to the finger now.
    var travel: CGFloat {
        KVPanRecognizer.travel(from: touchDown, to: location(in: view), fallback: translation(in: view).x)
    }

    static func travel(from start: CGPoint?, to now: CGPoint, fallback: CGFloat) -> CGFloat {
        guard let start else { return fallback }
        return now.x - start.x
    }
}

/// The slider's touch handling in UIKit. The pan begins only when the finger moves more sideways than up or down,
/// so vertical swipes are left to the enclosing scroll view (the way nested scroll views share directions).
/// Cancelled pans (a call, Control Center) also end the edit, so it is always recorded and saved.
struct KVHorizontalPan: UIViewRepresentable {
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: () -> Void
    var onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = KVPanRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
        tap.numberOfTapsRequired = 2
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: KVHorizontalPan
        private var active = false

        init(_ parent: KVHorizontalPan) { self.parent = parent }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                active = true
                parent.onBegan()
                parent.onChanged(travel(g))
            case .changed:
                parent.onChanged(travel(g))
            case .ended, .cancelled, .failed:
                if active { parent.onEnded() }
                active = false
            default:
                break
            }
        }

        /// Sideways movement since the finger touched down. UIKit's translation starts only once the pan is
        /// recognised, which lost the first 10-20 pt of every drag (a short drag barely moved the value).
        private func travel(_ g: UIPanGestureRecognizer) -> CGFloat {
            (g as? KVPanRecognizer)?.travel ?? g.translation(in: g.view).x
        }

        @objc func doubleTap() { parent.onDoubleTap() }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            let t = pan.translation(in: pan.view)
            // Velocity decides; the translation covers very slow drags where the velocity is close to zero.
            if abs(v.x) + abs(v.y) > 1 { return abs(v.x) > abs(v.y) }
            return abs(t.x) >= abs(t.y)
        }

        /// The panel's scroll view waits for this pan to decide, so a sideways drag on a slider always moves the
        /// slider (never a race with the scroll view), while a vertical drag fails this pan at once and scrolls.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard g is UIPanGestureRecognizer, let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}
