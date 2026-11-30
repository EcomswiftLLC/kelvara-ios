import Foundation
import CoreGraphics

/// Rotation, flips, straightening and crop as one affine map, shared by the renderer and the canvas (so a tap on the
/// edited picture lands on the right spot of the original). Coordinates here are top-left based pixels.
struct GeometryMath {
    let sourceSize: CGSize
    let settings: GeometrySettings

    init(sourceSize: CGSize, settings: GeometrySettings) {
        self.sourceSize = sourceSize
        self.settings = settings
    }

    var turns: Int { ((settings.quarterTurns % 4) + 4) % 4 }

    /// Size after quarter turns (before straightening and crop).
    var frameSize: CGSize {
        turns % 2 == 1 ? CGSize(width: sourceSize.height, height: sourceSize.width) : sourceSize
    }

    var angle: CGFloat { CGFloat(settings.straighten * .pi / 180) }

    /// Scale that makes the straightened photo cover the whole frame (no empty corners).
    static func coverScale(size: CGSize, angle: CGFloat) -> CGFloat {
        let c = abs(cos(angle)), s = abs(sin(angle))
        guard size.width > 0, size.height > 0 else { return 1 }
        let bw = size.width * c + size.height * s
        let bh = size.width * s + size.height * c
        return max(bw / size.width, bh / size.height)
    }

    /// Source pixels (top-left) to frame pixels (top-left), before the crop.
    var sourceToFrame: CGAffineTransform {
        let W = sourceSize.width, H = sourceSize.height
        var t = CGAffineTransform.identity
        if settings.flipHorizontal { t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)) }
        if settings.flipVertical { t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)) }
        var w = W, h = H
        for _ in 0..<turns {
            // Clockwise quarter turn: (x, y) in w x h -> (h - y, x) in h x w.
            t = t.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0))
            swap(&w, &h)
        }
        if settings.straighten != 0 {
            let f = frameSize
            let scale = GeometryMath.coverScale(size: f, angle: angle)
            t = t.concatenating(CGAffineTransform(translationX: -f.width / 2, y: -f.height / 2))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: f.width / 2, y: f.height / 2))
        }
        return t
    }

    /// The crop in frame pixels (top-left).
    /// Snapped to whole pixels; with a fixed ratio the height follows the width exactly (a 1:1 crop is square, not
    /// 1590 x 1589).
    var cropRect: CGRect {
        let f = frameSize
        let c = settings.crop
        var w = max(1, (c.width * f.width).rounded()), h = max(1, (c.height * f.height).rounded())
        if let ratio = settings.aspect.ratio.map({ CGFloat($0) }), ratio > 0 {
            h = max(1, (w / ratio).rounded())
            let maxH = max(1, f.height.rounded(.down))
            if h > maxH {
                h = maxH
                w = max(1, (h * ratio).rounded())
            }
        }
        w = min(w, max(1, f.width.rounded(.down)))
        h = min(h, max(1, f.height.rounded(.down)))
        let x = min(max(0, (c.x * f.width).rounded()), max(0, f.width - w))
        let y = min(max(0, (c.y * f.height).rounded()), max(0, f.height - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Final output size in pixels.
    var outputSize: CGSize {
        let r = cropRect
        return CGSize(width: max(1, r.width.rounded()), height: max(1, r.height.rounded()))
    }

    /// Normalised source point to normalised output point (top-left).
    func forward(_ p: NormPoint) -> NormPoint {
        let pt = CGPoint(x: p.x * sourceSize.width, y: p.y * sourceSize.height).applying(sourceToFrame)
        let r = cropRect
        return NormPoint(Double((pt.x - r.minX) / r.width), Double((pt.y - r.minY) / r.height))
    }

    /// Normalised output point back to the normalised source point.
    func inverse(_ p: NormPoint) -> NormPoint {
        let r = cropRect
        let framePoint = CGPoint(x: r.minX + CGFloat(p.x) * r.width, y: r.minY + CGFloat(p.y) * r.height)
        let pt = framePoint.applying(sourceToFrame.inverted())
        return NormPoint(Double(pt.x / sourceSize.width), Double(pt.y / sourceSize.height))
    }

    /// Normalised source point to normalised frame point (no crop), for the crop tool's canvas.
    func forwardUncropped(_ p: NormPoint) -> NormPoint {
        let pt = CGPoint(x: p.x * sourceSize.width, y: p.y * sourceSize.height).applying(sourceToFrame)
        let f = frameSize
        return NormPoint(Double(pt.x / f.width), Double(pt.y / f.height))
    }

    func inverseUncropped(_ p: NormPoint) -> NormPoint {
        let f = frameSize
        let pt = CGPoint(x: CGFloat(p.x) * f.width, y: CGFloat(p.y) * f.height).applying(sourceToFrame.inverted())
        return NormPoint(Double(pt.x / sourceSize.width), Double(pt.y / sourceSize.height))
    }

    /// A crop rectangle with the given aspect (width / height in pixels), as large as fits, centred.
    static func centeredCrop(aspect: Double, frame: CGSize) -> NormRect {
        guard frame.width > 0, frame.height > 0, aspect > 0 else { return .full }
        let frameAspect = Double(frame.width / frame.height)
        if aspect > frameAspect {
            let h = frameAspect / aspect
            return NormRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        } else {
            let w = aspect / frameAspect
            return NormRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        }
    }

    /// Fits an existing crop to an aspect ratio, keeping its centre where possible.
    static func fit(_ crop: NormRect, aspect: Double, frame: CGSize) -> NormRect {
        guard frame.width > 0, frame.height > 0 else { return crop }
        let frameAspect = Double(frame.width / frame.height)
        // In normalised units, width / height = aspect / frameAspect.
        let target = aspect / frameAspect
        var w = crop.width, h = crop.height
        if w / h > target { w = h * target } else { h = w / target }
        if w > 1 { h /= w; w = 1 }
        if h > 1 { w /= h; h = 1 }
        let cx = crop.x + crop.width / 2, cy = crop.y + crop.height / 2
        return NormRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h).clamped(minSize: 0.02)
    }
}

extension GeometrySettings {
    /// The same picture mirrored left to right as it is seen, after rotation, straightening and crop.
    /// Flips are applied before the quarter turns, so after an odd number of turns the horizontal axis on screen is the
    /// photo's vertical one. A mirror also reverses the straightening angle and mirrors the crop.
    func mirroredHorizontally() -> GeometrySettings {
        var g = self
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns % 2 == 1 { g.flipVertical.toggle() } else { g.flipHorizontal.toggle() }
        g.straighten = straighten == 0 ? 0 : -straighten
        g.crop.x = min(max(1 - crop.x - crop.width, 0), 1)
        return g
    }
}
