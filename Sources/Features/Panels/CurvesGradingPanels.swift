import SwiftUI

struct CurvesPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.kvPanelViewport) private var viewport
    @State private var channel: CurveChannel = .rgb
    @State private var selected: Int?
    @State private var dragIndex: Int?

    private var points: [CurvePoint] { ColorMath.sanitized(model.recipe.curves[channel]) }

    var body: some View {
        PanelSection(title: "Tone curve", reset: {
            model.apply("Reset \(channel.title) curve") { $0.curves[channel] = ToneCurves.identity }
            selected = nil
        }) {
            FlowLayout(spacing: KV.Space.s) {
                ForEach(CurveChannel.allCases) { c in
                    KVChip(title: c.title, selected: channel == c) {
                        channel = c
                        selected = nil
                    }
                }
            }
            // Dragging on the curve edits it, so it never fills the whole visible panel (the rest scrolls).
            editor
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: KVDragArea.side(largest: 420, smallest: 150, viewport: viewport))
                .frame(maxWidth: .infinity)
            FlowLayout(spacing: KV.Space.s) {
                Menu {
                    Button("Linear") { setCurve([(0, 0), (1, 1)]) }
                    Button("Gentle contrast") { setCurve([(0, 0), (0.25, 0.21), (0.75, 0.79), (1, 1)]) }
                    Button("Strong contrast") { setCurve([(0, 0), (0.25, 0.16), (0.75, 0.85), (1, 1)]) }
                    Button("Matte fade") { setCurve([(0, 0.1), (0.3, 0.3), (0.75, 0.76), (1, 0.95)]) }
                    Button("Brighten midtones") { setCurve([(0, 0), (0.5, 0.6), (1, 1)]) }
                } label: {
                    Label("Shapes", systemImage: "chart.xyaxis.line")
                }
                .buttonStyle(.kvSecondary)
                if let i = selected, i > 0, i < points.count - 1 {
                    Button(role: .destructive) {
                        var p = points
                        p.remove(at: i)
                        model.apply("Remove curve point") { $0.curves[channel] = p }
                        selected = nil
                    } label: {
                        Label("Remove point", systemImage: "minus.circle")
                    }
                    .buttonStyle(.kvSecondary)
                }
            }
            Text("Tap the curve to add a point, drag a point to shape the tones.")
                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
        }
    }

    private func setCurve(_ pts: [(Double, Double)]) {
        let c = pts.map { CurvePoint($0.0, $0.1) }
        model.apply("\(channel.title) curve") { $0.curves[channel] = c }
        selected = nil
    }

    private var curveColor: Color {
        switch channel {
        case .rgb: return KV.Palette.paper
        case .red: return Color(hex: 0xFF6B6B)
        case .green: return Color(hex: 0x6BD47A)
        case .blue: return Color(hex: 0x6E9BFF)
        }
    }

    private var editor: some View {
        GeometryReader { geo in
            let size = geo.size
            let pts = points
            ZStack {
                Canvas { ctx, s in
                    var grid = Path()
                    for i in 1..<4 {
                        let x = s.width * CGFloat(i) / 4, y = s.height * CGFloat(i) / 4
                        grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: s.height))
                        grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: s.width, y: y))
                    }
                    ctx.stroke(grid, with: .color(KV.Palette.line), lineWidth: 1)
                    let lum = model.histogram.normalized(model.histogram.luminance)
                    if lum.count > 1 {
                        var h = Path()
                        h.move(to: CGPoint(x: 0, y: s.height))
                        for (i, v) in lum.enumerated() {
                            h.addLine(to: CGPoint(x: s.width * CGFloat(i) / CGFloat(lum.count - 1), y: s.height * (1 - CGFloat(v) * 0.6)))
                        }
                        h.addLine(to: CGPoint(x: s.width, y: s.height))
                        ctx.fill(h, with: .color(Color.white.opacity(0.06)))
                    }
                    var diag = Path()
                    diag.move(to: CGPoint(x: 0, y: s.height)); diag.addLine(to: CGPoint(x: s.width, y: 0))
                    ctx.stroke(diag, with: .color(KV.Palette.smoke.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    let table = ColorMath.curveTable(pts, size: 128)
                    var curve = Path()
                    for (i, v) in table.enumerated() {
                        let p = CGPoint(x: s.width * CGFloat(i) / 127, y: s.height * (1 - CGFloat(v)))
                        if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                    }
                    ctx.stroke(curve, with: .color(curveColor), lineWidth: 2)
                }
                .background(KV.Palette.graphite, in: RoundedRectangle(cornerRadius: KV.Radius.control))
                .overlay(RoundedRectangle(cornerRadius: KV.Radius.control).strokeBorder(KV.Palette.line))
                ForEach(Array(pts.enumerated()), id: \.offset) { i, p in
                    Circle()
                        .fill(selected == i ? KV.Palette.tungsten : KV.Palette.paper)
                        .frame(width: 14, height: 14)
                        .position(x: size.width * CGFloat(p.x), y: size.height * (1 - CGFloat(p.y)))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in drag(g.location, size: size) }
                .onEnded { _ in
                    dragIndex = nil
                    model.editing(false, label: "\(channel.title) curve")
                })
        }
        .accessibilityElement()
        .accessibilityLabel(Text("\(channel.title) tone curve"))
        .accessibilityValue(Text(ToneCurves.isIdentity(points) ? "Straight" : "\(points.count) points"))
        .accessibilityHint(Text("Use Shapes for preset curves."))
    }

    private func drag(_ loc: CGPoint, size: CGSize) {
        let x = Double(min(max(loc.x / max(size.width, 1), 0), 1))
        let y = Double(min(max(1 - loc.y / max(size.height, 1), 0), 1))
        var pts = points
        if dragIndex == nil {
            model.editing(true, label: "\(channel.title) curve")
            // Pick the nearest point within reach, or add one on the curve.
            let reach = 24 / Double(max(size.width, 1))
            if let near = pts.indices.min(by: { hypot(pts[$0].x - x, pts[$0].y - y) < hypot(pts[$1].x - x, pts[$1].y - y) }),
               hypot(pts[near].x - x, pts[near].y - y) < reach * 1.5 {
                dragIndex = near
            } else if pts.count < 12 {
                pts.append(CurvePoint(x, ColorMath.evaluateCurve(pts, at: x)))
                pts.sort { $0.x < $1.x }
                dragIndex = pts.firstIndex { abs($0.x - x) < 1e-9 }
            }
            selected = dragIndex
        }
        guard let i = dragIndex, pts.indices.contains(i) else { return }
        var nx = x
        if i == 0 { nx = min(nx, pts.count > 1 ? pts[1].x - 0.02 : 1) }
        else if i == pts.count - 1 { nx = max(nx, pts[i - 1].x + 0.02) }
        else { nx = min(max(nx, pts[i - 1].x + 0.02), pts[i + 1].x - 0.02) }
        pts[i] = CurvePoint(nx, y)
        let ch = channel
        model.setLive { $0.curves[ch] = pts }
    }
}

struct GradingPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.kvPanelViewport) private var viewport
    @State private var range: GradeRange = .shadows

    var body: some View {
        PanelSection(title: "Color grading", reset: {
            model.apply("Reset grading") { $0.grading = ColorGrading() }
        }) {
            Picker("Range", selection: $range) {
                ForEach(GradeRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            ColorWheel(wheel: model.recipe.grading[range]) { hue, sat, done in
                let r = range
                if done {
                    model.commit("\(r.title) grade")
                } else {
                    model.setLive { $0.grading[r].hue = hue; $0.grading[r].saturation = sat }
                }
            }
            .frame(width: wheelSide, height: wheelSide)
            .frame(maxWidth: .infinity)
            RecipeSlider(model: model, title: "Hue", keyPath: path(\.hue), range: 0...360, format: Formats.hue,
                         gradient: .across(stride(from: 0.0, through: 360, by: 60).map { h in
                             let (r, g, b) = ColorMath.hslToRGB(h, 0.7, 0.55)
                             return Color(.sRGB, red: r, green: g, blue: b)
                         }))
            RecipeSlider(model: model, title: "Saturation", keyPath: path(\.saturation), range: 0...100, format: Formats.plain)
            RecipeSlider(model: model, title: "Luminance", keyPath: path(\.luminance))
            RecipeSlider(model: model, title: "Blending", keyPath: \.grading.blending, range: 0...100, neutral: 50, format: Formats.plain)
            RecipeSlider(model: model, title: "Balance", keyPath: \.grading.balance)
        }
    }

    /// Dragging on the wheel grades, so it never fills the whole visible panel (the rest scrolls).
    private var wheelSide: CGFloat { KVDragArea.side(largest: 200, smallest: 150, viewport: viewport, free: 60) }

    private func path(_ field: WritableKeyPath<GradeWheel, Double>) -> WritableKeyPath<EditRecipe, Double> {
        switch range {
        case .shadows: return (\EditRecipe.grading.shadows).appending(path: field)
        case .midtones: return (\EditRecipe.grading.midtones).appending(path: field)
        case .highlights: return (\EditRecipe.grading.highlights).appending(path: field)
        }
    }
}

/// Hue around the ring, saturation from the centre out.
struct ColorWheel: View {
    let wheel: GradeWheel
    let onChange: (Double, Double, Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side / 2
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let angle = wheel.hue * .pi / 180
            let dist = CGFloat(wheel.saturation / 100) * radius
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: stride(from: 0.0, through: 360, by: 30).map { h in
                        let (r, g, b) = ColorMath.hslToRGB(-h, 0.8, 0.5)
                        return Color(.sRGB, red: r, green: g, blue: b)
                    }, center: .center))
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0x8A8A8A), Color(hex: 0x8A8A8A).opacity(0)], center: .center,
                                         startRadius: 0, endRadius: radius))
                Circle().strokeBorder(KV.Palette.line, lineWidth: 1)
                Circle()
                    .strokeBorder(KV.Palette.paper, lineWidth: 2.5)
                    .background(Circle().fill(Color.black.opacity(0.25)))
                    .frame(width: 22, height: 22)
                    .position(x: center.x + CGFloat(cos(angle)) * dist, y: center.y - CGFloat(sin(angle)) * dist)
            }
            .frame(width: side, height: side)
            .position(center)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let (h, s) = values(at: g.location, center: center, radius: radius)
                    onChange(h, s, false)
                }
                .onEnded { _ in onChange(wheel.hue, wheel.saturation, true) })
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Color wheel"))
        .accessibilityValue(Text("Hue \(Int(wheel.hue)) degrees, saturation \(Int(wheel.saturation))"))
        .accessibilityHint(Text("Use the Hue and Saturation sliders below to adjust."))
    }

    private func values(at p: CGPoint, center: CGPoint, radius: CGFloat) -> (Double, Double) {
        let dx = p.x - center.x, dy = center.y - p.y
        var deg = atan2(dy, dx) * 180 / .pi
        if deg < 0 { deg += 360 }
        let s = min(1, hypot(dx, dy) / max(radius, 1))
        return (Double(deg.rounded()), Double((s * 100).rounded()))
    }
}
