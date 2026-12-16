import SwiftUI
import UIKit

/// The picture, its overlays and the brush layer of the Draw and Blur tools.
struct DesignCanvas: View {
    @ObservedObject var model: DesignModel

    var body: some View {
        GeometryReader { geo in
            let available = CGSize(width: max(1, geo.size.width - 24), height: max(1, geo.size.height - 24))
            let aspect = model.showingOriginal ? model.sourceAspect : model.previewAspect
            let fitted = Self.fit(aspect: aspect, in: available)
            ZStack {
                if showsChecker { CheckerBoard() }
                picture
                    .frame(width: fitted.width, height: fitted.height)
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectedOverlay = nil }
                    .accessibilityElement()
                    .accessibilityLabel(Text(model.showingOriginal ? "Original photo" : "Your photo"))
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("design.canvas")
                if !model.showingOriginal {
                    OverlayLayer(state: model.state, canvasSize: fitted, selection: model.selectedOverlay,
                                 interactive: overlaysInteractive, model: model)
                    toolLayer(size: fitted)
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .clipped()
            .coordinateSpace(name: "kvDesignCanvas")
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private var showsChecker: Bool {
        model.cutoutReady && model.state.background.mode == .transparent && !model.showingOriginal
    }

    private var overlaysInteractive: Bool {
        model.tool != .draw && model.tool != .blur
    }

    @ViewBuilder
    private var picture: some View {
        if let image = model.showingOriginal ? model.originalPreview : model.preview {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            ProgressView().tint(KV.Palette.tungsten)
        }
    }

    @ViewBuilder
    private func toolLayer(size: CGSize) -> some View {
        switch model.tool {
        case .draw: BrushCapture(model: model, size: size, target: .pen)
        case .blur: BrushCapture(model: model, size: size, target: .blur)
        default: EmptyView()
        }
    }

    static func fit(aspect: CGFloat, in box: CGSize) -> CGSize {
        let a = max(0.05, aspect)
        if box.width / box.height > a {
            return CGSize(width: box.height * a, height: box.height)
        }
        return CGSize(width: box.width, height: box.width / a)
    }
}

/// Grey and white squares behind a transparent cut-out.
struct CheckerBoard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 12
            for row in 0..<(Int(size.height / cell) + 1) {
                for column in 0..<(Int(size.width / cell) + 1) where (row + column) % 2 == 0 {
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    context.fill(Path(rect), with: .color(Color.white.opacity(0.10)))
                }
            }
        }
        .background(KV.Palette.raised)
        .allowsHitTesting(false)
    }
}

/// Turns a finger drag into a pen or blur stroke.
struct BrushCapture: View {
    enum Target { case pen, blur }

    @ObservedObject var model: DesignModel
    let size: CGSize
    let target: Target

    @State private var activeID: UUID?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in handle(value.location) }
                    .onEnded { _ in activeID = nil }
            )
    }

    private func handle(_ location: CGPoint) {
        guard size.width > 0, size.height > 0 else { return }
        let point = CGPoint(x: min(1, max(0, location.x / size.width)), y: min(1, max(0, location.y / size.height)))
        if let id = activeID {
            appendPoint(point, to: id)
        } else {
            begin(at: point)
        }
    }

    private func begin(at point: CGPoint) {
        model.checkpoint()
        var next = model.state
        switch target {
        case .pen:
            let stroke = DrawStroke(points: [point], colorHex: model.penColorHex, width: model.penWidth, kind: model.penKind)
            activeID = stroke.id
            next.strokes.append(stroke)
        case .blur:
            // Blur strokes are stored on the source picture, so they stay put when the frame changes.
            let stroke = BlurStroke(points: [model.sourcePoint(forCanvasPoint: point)],
                                    width: model.sourceBrushWidth(model.blurWidth), mode: model.blurMode)
            activeID = stroke.id
            next.blurs.append(stroke)
        }
        model.state = next
    }

    private func appendPoint(_ point: CGPoint, to id: UUID) {
        var next = model.state
        switch target {
        case .pen:
            guard let index = next.strokes.firstIndex(where: { $0.id == id }) else { return }
            if let last = next.strokes[index].points.last, hypot(last.x - point.x, last.y - point.y) < 0.002 { return }
            next.strokes[index].points.append(point)
        case .blur:
            guard let index = next.blurs.firstIndex(where: { $0.id == id }) else { return }
            let onSource = model.sourcePoint(forCanvasPoint: point)
            if let last = next.blurs[index].points.last, hypot(last.x - onSource.x, last.y - onSource.y) < 0.0015 { return }
            next.blurs[index].points.append(onSource)
        }
        model.state = next
    }
}
