import SwiftUI

/// The photo with zoom, before/after, and the on-image controls of the current tool (gradients, brush, retouch
/// spots, crop frame). Touch points are mapped back to the original photo through the same geometry the renderer uses.
struct CanvasView: View {
    @ObservedObject var model: EditorModel
    @State private var zoom: CGFloat = 1
    @State private var zoomAtGestureStart: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panAtGestureStart: CGSize = .zero
    @State private var painting = false
    @State private var cropAtDragStart: NormRect?

    var body: some View {
        GeometryReader { geo in
            let rect = displayRect(in: geo.size)
            ZStack {
                KV.Palette.graphite
                photo(rect: rect)
                overlays(rect: rect, size: geo.size)
            }
            .contentShape(Rectangle())
            .gesture(canvasDrag(rect: rect))
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in zoom = min(6, max(1, zoomAtGestureStart * value)) }
                    .onEnded { _ in
                        zoomAtGestureStart = zoom
                        if zoom <= 1.01 { withAnimation(.easeOut(duration: 0.2)) { resetZoom() } }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.2)) {
                    if zoom > 1 { resetZoom() } else { zoom = 2.5; zoomAtGestureStart = 2.5 }
                }
            }
            .clipped()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Photo"))
    }

    private func resetZoom() {
        zoom = 1
        zoomAtGestureStart = 1
        pan = .zero
        panAtGestureStart = .zero
    }

    // MARK: Layout

    private var outputSize: CGSize {
        model.isCropping ? model.geometry.frameSize : model.geometry.outputSize
    }

    private func displayRect(in size: CGSize) -> CGRect {
        let inset: CGFloat = 12
        let avail = CGSize(width: max(1, size.width - inset * 2), height: max(1, size.height - inset * 2))
        let o = outputSize
        let s = min(avail.width / max(o.width, 1), avail.height / max(o.height, 1))
        let w = o.width * s * zoom, h = o.height * s * zoom
        return CGRect(x: (size.width - w) / 2 + pan.width, y: (size.height - h) / 2 + pan.height, width: w, height: h)
    }

    // MARK: Mapping

    private func viewToSource(_ pt: CGPoint, rect: CGRect) -> NormPoint {
        let n = NormPoint(Double((pt.x - rect.minX) / rect.width), Double((pt.y - rect.minY) / rect.height))
        return model.isCropping ? model.geometry.inverseUncropped(n) : model.geometry.inverse(n)
    }

    private func sourceToView(_ p: NormPoint, rect: CGRect) -> CGPoint {
        let n = model.isCropping ? model.geometry.forwardUncropped(p) : model.geometry.forward(p)
        return CGPoint(x: rect.minX + CGFloat(n.x) * rect.width, y: rect.minY + CGFloat(n.y) * rect.height)
    }

    /// A radius given as a share of the photo's long side, in view points.
    private func viewRadius(_ r: Double, at p: NormPoint, rect: CGRect) -> CGFloat {
        let size = model.sourceSize
        let dx = r * Double(max(size.width, size.height) / max(size.width, 1))
        let a = sourceToView(p, rect: rect)
        let b = sourceToView(NormPoint(p.x + dx, p.y), rect: rect)
        return hypot(b.x - a.x, b.y - a.y)
    }

    /// The inverse: view points to a share of the long side.
    private func sourceRadius(_ viewR: CGFloat, at p: NormPoint, rect: CGRect) -> Double {
        let unit = viewRadius(0.1, at: p, rect: rect)
        guard unit > 0 else { return 0.03 }
        return Double(viewR / unit) * 0.1
    }

    // MARK: Photo

    @ViewBuilder
    private func photo(rect: CGRect) -> some View {
        if let image = model.showingOriginal ? (model.original ?? model.preview) : model.preview {
            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: rect.width, height: rect.height)
                if model.compare == .split, !model.isCropping, let original = model.original {
                    Image(uiImage: original)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: rect.width * model.splitPosition)
                        }
                }
            }
            .position(x: rect.midX, y: rect.midY)
            .accessibilityHidden(true)
        } else {
            ProgressView()
                .tint(KV.Palette.paper)
                .accessibilityLabel(Text("Loading photo"))
        }
    }

    // MARK: Gestures

    private func canvasDrag(rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: activeInteraction == .pan ? 10 : 0)
            .onChanged { g in
                switch activeInteraction {
                case .brush:
                    let p = viewToSource(g.location, rect: rect)
                    if !painting {
                        painting = true
                        model.beginStroke(at: p)
                    } else {
                        model.continueStroke(to: p)
                    }
                case .retouch:
                    break
                case .pan:
                    guard zoom > 1 else { return }
                    pan = CGSize(width: panAtGestureStart.width + g.translation.width,
                                 height: panAtGestureStart.height + g.translation.height)
                }
            }
            .onEnded { g in
                switch activeInteraction {
                case .brush:
                    if painting {
                        painting = false
                        model.endStroke()
                    }
                case .retouch:
                    if hypot(g.translation.width, g.translation.height) < 10, rect.contains(g.location) {
                        model.addSpot(at: viewToSource(g.location, rect: rect))
                    }
                case .pan:
                    panAtGestureStart = pan
                }
            }
    }

    private enum Interaction { case brush, retouch, pan }

    private var activeInteraction: Interaction {
        if model.tool == .masks, let mask = model.selectedMask, mask.kind == .brush || mask.kind.isAutomatic {
            return .brush
        }
        if model.tool == .retouch { return .retouch }
        return .pan
    }

    // MARK: Overlays

    @ViewBuilder
    private func overlays(rect: CGRect, size: CGSize) -> some View {
        if model.compare == .split && !model.isCropping && !model.showingOriginal {
            splitHandle(rect: rect)
        }
        if model.tool == .masks, let mask = model.selectedMask, model.compare == .off {
            switch mask.kind {
            case .linear: linearHandles(mask, rect: rect)
            case .radial: radialHandles(mask, rect: rect)
            default: EmptyView()
            }
        }
        if model.tool == .retouch {
            retouchOverlay(rect: rect)
        }
        if model.isCropping {
            cropOverlay(rect: rect)
        }
    }

    private func splitHandle(rect: CGRect) -> some View {
        let x = rect.minX + rect.width * model.splitPosition
        return ZStack {
            Rectangle().fill(KV.Palette.paper).frame(width: 2, height: rect.height)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(KV.Palette.graphite)
                .frame(width: 34, height: 34)
                .background(KV.Palette.paper, in: Circle())
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .position(x: x, y: rect.midY)
        .gesture(DragGesture().onChanged { g in
            model.splitPosition = min(1, max(0, (g.location.x - rect.minX) / max(rect.width, 1)))
        })
        .accessibilityElement()
        .accessibilityLabel(Text("Before and after divider"))
        .accessibilityValue(Text("\(Int(model.splitPosition * 100)) percent before"))
        .accessibilityAdjustableAction { dir in
            model.splitPosition = min(1, max(0, model.splitPosition + (dir == .increment ? 0.1 : -0.1)))
        }
    }

    private func handle(_ label: String, filled: Bool = true) -> some View {
        Circle()
            .fill(filled ? KV.Palette.paper : Color.clear)
            .overlay(Circle().strokeBorder(KV.Palette.paper, lineWidth: 2))
            .shadow(color: .black.opacity(0.5), radius: 3)
            .frame(width: 22, height: 22)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(Text(label))
    }

    private func linearHandles(_ mask: MaskLayer, rect: CGRect) -> some View {
        let a = sourceToView(mask.start, rect: rect)
        let b = sourceToView(mask.end, rect: rect)
        let dx = b.x - a.x, dy = b.y - a.y
        // Lines across the photo, perpendicular to the gradient direction, at start, middle and end.
        let len = hypot(dx, dy)
        let nx = len > 0 ? -dy / len : 0, ny = len > 0 ? dx / len : 1
        let reach = max(rect.width, rect.height) * 1.5
        return ZStack {
            Path { p in
                for t in [CGFloat(0), CGFloat(0.5), CGFloat(1)] {
                    let c = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
                    p.move(to: CGPoint(x: c.x - nx * reach, y: c.y - ny * reach))
                    p.addLine(to: CGPoint(x: c.x + nx * reach, y: c.y + ny * reach))
                }
            }
            .stroke(KV.Palette.paper.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .allowsHitTesting(false)
            handle("Gradient start")
                .position(a)
                .gesture(DragGesture()
                    .onChanged { g in model.updateMask("", live: true) { $0.start = viewToSource(g.location, rect: rect) } }
                    .onEnded { _ in model.commit("Move gradient") })
            handle("Gradient end", filled: false)
                .position(b)
                .gesture(DragGesture()
                    .onChanged { g in model.updateMask("", live: true) { $0.end = viewToSource(g.location, rect: rect) } }
                    .onEnded { _ in model.commit("Move gradient") })
        }
    }

    private func radialHandles(_ mask: MaskLayer, rect: CGRect) -> some View {
        let c = sourceToView(mask.center, rect: rect)
        let rx = viewRadius(mask.radiusX, at: mask.center, rect: rect)
        let ry = viewRadius(mask.radiusY, at: mask.center, rect: rect)
        return ZStack {
            Ellipse()
                .stroke(KV.Palette.paper.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .frame(width: rx * 2, height: ry * 2)
                .position(c)
                .allowsHitTesting(false)
            handle("Radial centre")
                .position(c)
                .gesture(DragGesture()
                    .onChanged { g in model.updateMask("", live: true) { $0.center = viewToSource(g.location, rect: rect) } }
                    .onEnded { _ in model.commit("Move radial") })
            handle("Radial width", filled: false)
                .position(x: c.x + rx, y: c.y)
                .gesture(DragGesture()
                    .onChanged { g in
                        let r = sourceRadius(max(8, abs(g.location.x - c.x)), at: mask.center, rect: rect)
                        model.updateMask("", live: true) { $0.radiusX = min(2, r) }
                    }
                    .onEnded { _ in model.commit("Resize radial") })
            handle("Radial height", filled: false)
                .position(x: c.x, y: c.y - ry)
                .gesture(DragGesture()
                    .onChanged { g in
                        let r = sourceRadius(max(8, abs(g.location.y - c.y)), at: mask.center, rect: rect)
                        model.updateMask("", live: true) { $0.radiusY = min(2, r) }
                    }
                    .onEnded { _ in model.commit("Resize radial") })
        }
    }

    private func retouchOverlay(rect: CGRect) -> some View {
        ZStack {
            ForEach(model.recipe.retouch.spots) { spot in
                let c = sourceToView(spot.center, rect: rect)
                let s = sourceToView(spot.source, rect: rect)
                let r = viewRadius(spot.radius, at: spot.center, rect: rect)
                Path { p in
                    p.move(to: c)
                    p.addLine(to: s)
                }
                .stroke(KV.Palette.paper.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .allowsHitTesting(false)
                Circle()
                    .strokeBorder(KV.Palette.paper, lineWidth: 1.5)
                    .frame(width: r * 2, height: r * 2)
                    .position(c)
                    .allowsHitTesting(false)
                Circle()
                    .strokeBorder(KV.Palette.tungsten, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: max(r * 2, 22), height: max(r * 2, 22))
                    .frame(width: max(r * 2, 44), height: max(r * 2, 44))
                    .contentShape(Circle())
                    .position(s)
                    .gesture(DragGesture()
                        .onChanged { g in model.moveSpotSource(spot.id, to: viewToSource(g.location, rect: rect), live: true) }
                        .onEnded { g in model.moveSpotSource(spot.id, to: viewToSource(g.location, rect: rect), live: false) })
                    .accessibilityLabel(Text("\(spot.mode.title) source"))
                    .accessibilityHint(Text("Drag to choose where the replacement comes from."))
            }
        }
    }

    // MARK: Crop

    private func cropOverlay(rect: CGRect) -> some View {
        let c = model.recipe.geometry.crop
        let crop = CGRect(x: rect.minX + CGFloat(c.x) * rect.width, y: rect.minY + CGFloat(c.y) * rect.height,
                          width: CGFloat(c.width) * rect.width, height: CGFloat(c.height) * rect.height)
        return ZStack {
            Path { p in
                p.addRect(rect)
                p.addRect(crop)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            Path { p in
                for i in 1...2 {
                    let x = crop.minX + crop.width * CGFloat(i) / 3
                    let y = crop.minY + crop.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: crop.minY)); p.addLine(to: CGPoint(x: x, y: crop.maxY))
                    p.move(to: CGPoint(x: crop.minX, y: y)); p.addLine(to: CGPoint(x: crop.maxX, y: y))
                }
            }
            .stroke(KV.Palette.paper.opacity(0.35), lineWidth: 1)
            .allowsHitTesting(false)
            Rectangle()
                .strokeBorder(KV.Palette.paper, lineWidth: 1.5)
                .frame(width: crop.width, height: crop.height)
                .contentShape(Rectangle())
                .position(x: crop.midX, y: crop.midY)
                .gesture(DragGesture()
                    .onChanged { g in moveCrop(by: g.translation, rect: rect) }
                    .onEnded { _ in endCropDrag() })
                .accessibilityLabel(Text("Crop frame"))
            ForEach(0..<4, id: \.self) { corner in
                let pt = CGPoint(x: corner % 2 == 0 ? crop.minX : crop.maxX, y: corner < 2 ? crop.minY : crop.maxY)
                cornerHandle()
                    .position(pt)
                    .gesture(DragGesture()
                        .onChanged { g in resizeCrop(corner: corner, by: g.translation, rect: rect) }
                        .onEnded { _ in endCropDrag() })
                    .accessibilityLabel(Text(["Top left", "Top right", "Bottom left", "Bottom right"][corner] + " crop corner"))
            }
        }
    }

    private func cornerHandle() -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(KV.Palette.paper)
            .frame(width: 16, height: 16)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func moveCrop(by t: CGSize, rect: CGRect) {
        if cropAtDragStart == nil { cropAtDragStart = model.recipe.geometry.crop }
        guard let start = cropAtDragStart else { return }
        var c = start
        c.x = start.x + Double(t.width / rect.width)
        c.y = start.y + Double(t.height / rect.height)
        let clamped = c.clamped(minSize: 0.02)
        model.setLive { $0.geometry.crop = clamped }
    }

    private func resizeCrop(corner: Int, by t: CGSize, rect: CGRect) {
        if cropAtDragStart == nil { cropAtDragStart = model.recipe.geometry.crop }
        guard let s = cropAtDragStart else { return }
        let dx = Double(t.width / rect.width), dy = Double(t.height / rect.height)
        var minX = s.x, minY = s.y, maxX = s.x + s.width, maxY = s.y + s.height
        if corner % 2 == 0 { minX += dx } else { maxX += dx }
        if corner < 2 { minY += dy } else { maxY += dy }
        minX = max(0, min(minX, maxX - 0.05)); maxX = min(1, max(maxX, minX + 0.05))
        minY = max(0, min(minY, maxY - 0.05)); maxY = min(1, max(maxY, minY + 0.05))
        var c = NormRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let aspect = model.recipe.geometry.aspect
        let ratio: Double? = aspect == .original ? Double(model.sourceSize.width / max(model.sourceSize.height, 1)) : aspect.ratio
        if let ratio {
            let frame = model.geometry.frameSize
            let target = ratio / Double(frame.width / max(frame.height, 1))
            // Keep the opposite corner fixed while holding the ratio.
            let w = max(c.width, c.height * target)
            var h = w / target
            var ww = w
            if h > 1 { h = 1; ww = target }
            if ww > 1 { ww = 1; h = 1 / target }
            let anchorX = corner % 2 == 0 ? maxX : minX
            let anchorY = corner < 2 ? maxY : minY
            c = NormRect(x: corner % 2 == 0 ? anchorX - ww : anchorX, y: corner < 2 ? anchorY - h : anchorY, width: ww, height: h)
        }
        let clamped = c.clamped(minSize: 0.02)
        model.setLive { $0.geometry.crop = clamped }
    }

    private func endCropDrag() {
        cropAtDragStart = nil
        model.commit("Crop")
    }
}

/// Small RGB histogram with clipping readouts.
struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { ctx, size in
            func area(_ values: [Double], _ color: Color) {
                guard values.count > 1 else { return }
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in values.enumerated() {
                    p.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1), y: size.height * (1 - CGFloat(v))))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(color))
            }
            area(histogram.normalized(histogram.luminance), Color.white.opacity(0.16))
            area(histogram.normalized(histogram.red), Color(hex: 0xE5484D).opacity(0.38))
            area(histogram.normalized(histogram.green), Color(hex: 0x46A758).opacity(0.38))
            area(histogram.normalized(histogram.blue), Color(hex: 0x3E7BFA).opacity(0.42))
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Histogram"))
        .accessibilityValue(Text(summary))
    }

    private var summary: String {
        let hi = histogram.clippedHighlights * 100, lo = histogram.clippedShadows * 100
        return String(format: "%.1f percent of highlights clipped, %.1f percent of shadows clipped", hi, lo)
    }
}
