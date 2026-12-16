import CoreGraphics

/// Blur, pixelate and smooth strokes are stored in the coordinates of the SOURCE picture, before the frame, and the
/// effect is applied to the source pixels first. That way a stroke always lands on the same pixels, whatever frame is
/// chosen before or after it is painted.
///
/// The person paints on the finished picture (frame applied), so this turns a point on that picture back into source
/// coordinates. All values are fractions (0...1) measured from the top left. No Core Image here, so it can be unit tested.
enum StrokeSpace {
    /// Where the picture sits inside the framed canvas.
    struct FrameLayout: Equatable {
        /// Size of the finished picture, border included.
        let canvas: CGSize
        /// The picture inside that canvas.
        let content: CGRect
    }

    /// Canvas and picture position after the frame (fit to a ratio, border). Matches `DesignPipeline.applyFrame`.
    static func frameLayout(content: CGSize, frame: FrameState) -> FrameLayout {
        var canvas = content
        if let aspect = frame.fit.aspect, content.width > 0, content.height > 0 {
            if content.width / content.height > aspect {
                canvas = CGSize(width: content.width, height: content.width / aspect)
            } else {
                canvas = CGSize(width: content.height * aspect, height: content.height)
            }
        }
        var inset: CGFloat = 0
        if frame.border > 0 {
            let side = min(canvas.width, canvas.height)
            let b = (side * CGFloat(frame.border) / 100).rounded()
            if b >= 1 { inset = b }
        }
        let outer = CGSize(width: canvas.width + 2 * inset, height: canvas.height + 2 * inset)
        let origin = CGPoint(x: inset + (canvas.width - content.width) / 2, y: inset + (canvas.height - content.height) / 2)
        return FrameLayout(canvas: outer, content: CGRect(origin: origin, size: content))
    }

    /// A point on the finished picture (fractions of the framed canvas) as a point on the source picture (fractions).
    static func sourcePoint(_ point: CGPoint, source: CGSize, frame: FrameState) -> CGPoint {
        let layout = frameLayout(content: source, frame: frame)
        return CGPoint(x: (point.x * layout.canvas.width - layout.content.minX) / max(1, layout.content.width),
                       y: (point.y * layout.canvas.height - layout.content.minY) / max(1, layout.content.height))
    }

    /// A brush width given as a fraction of the shorter side of the finished picture, as a fraction of the shorter side
    /// of the source picture. The frame never rescales pixels, so only the two sides differ.
    static func sourceWidth(_ width: Double, source: CGSize, frame: FrameState) -> Double {
        let layout = frameLayout(content: source, frame: frame)
        let finishedSide = min(layout.canvas.width, layout.canvas.height)
        let sourceSide = max(1, min(source.width, source.height))
        return width * Double(finishedSide / sourceSide)
    }
}
