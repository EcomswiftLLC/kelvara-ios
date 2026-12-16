import CoreImage
import UIKit

/// Turns the photo plus a `DesignState` into pixels, with Core Image. The same code runs for the small preview and for
/// the full-size export, so they always match. Text, stickers and drawing are drawn on top by SwiftUI (`OverlayLayer`).
final class DesignPipeline {
    static let shared = DesignPipeline()

    let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// - Parameters:
    ///   - source: the picture, extent origin (0,0).
    ///   - mask: subject mask (white is the subject) of the same pixel size as `source`, if a cut-out was made.
    func render(source: CIImage, mask: CIImage?, state: DesignState) -> CIImage {
        var image = composeBackground(source: source, mask: mask, background: state.background)
        // Strokes are stored in source coordinates (see StrokeSpace), so they are applied before the frame.
        image = applyLocalEffects(image, state: state)
        return applyFrame(image, frame: state.frame)
    }

    func cgImage(_ image: CIImage) -> CGImage? {
        let raw = image.extent
        let extent = CGRect(x: raw.minX.rounded(), y: raw.minY.rounded(), width: raw.width.rounded(), height: raw.height.rounded())
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        return context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }

    // MARK: Cut-out background

    private func composeBackground(source: CIImage, mask: CIImage?, background: BackgroundState) -> CIImage {
        guard let mask, background.mode != .original else { return source }
        let extent = source.extent
        let backdrop: CIImage
        switch background.mode {
        case .original:
            return source
        case .transparent:
            backdrop = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
        case .color:
            backdrop = CIImage(color: CIColor(color: UIColor(hex: background.colorHex))).cropped(to: extent)
        case .blur:
            backdrop = source.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(extent.width, extent.height) * 0.02])
                .cropped(to: extent)
        case .mono:
            backdrop = source.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.0, kCIInputBrightnessKey: -0.08, kCIInputContrastKey: 1.05,
            ])
        }
        var fitted = mask
        if abs(mask.extent.width - extent.width) > 0.5 || abs(mask.extent.height - extent.height) > 0.5 {
            fitted = mask.transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width,
                                                            y: extent.height / mask.extent.height))
        }
        return source.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: backdrop,
            kCIInputMaskImageKey: fitted,
        ]).cropped(to: extent)
    }

    // MARK: Local blur, pixelate and smooth

    /// The Strength slider never goes below this, so a stroke always changes the pixels it covers.
    static let minBlurStrength: Double = 20

    private func applyLocalEffects(_ input: CIImage, state: DesignState) -> CIImage {
        guard !state.blurs.isEmpty else { return input }
        var image = input
        let extent = input.extent
        let minSide = min(extent.width, extent.height)
        for mode in BlurMode.allCases {
            let strokes = state.blurs.filter { $0.mode == mode }
            guard !strokes.isEmpty, let mask = maskImage(strokes: strokes, size: extent.size) else { continue }
            let strength = max(Self.minBlurStrength, min(100, state.blurStrength)) / 100
            let effect: CIImage
            switch mode {
            case .blur:
                effect = image.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: minSide * (0.004 + 0.03 * strength)])
                    .cropped(to: extent)
            case .smooth:
                effect = image.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: minSide * (0.002 + 0.008 * strength)])
                    .cropped(to: extent)
            case .pixelate:
                effect = image.applyingFilter("CIPixellate", parameters: [
                    kCIInputCenterKey: CIVector(x: 0, y: 0),
                    kCIInputScaleKey: max(4, minSide * (0.006 + 0.03 * strength)),
                ]).cropped(to: extent)
            }
            image = effect.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image,
                kCIInputMaskImageKey: mask,
            ]).cropped(to: extent)
        }
        return image
    }

    /// Black picture with the strokes painted white, in source pixels (points are fractions of `size`, from the top left).
    func maskImage(strokes: [BlurStroke], size: CGSize) -> CIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let minSide = min(size.width, size.height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in strokes {
                let lineWidth = max(2, CGFloat(stroke.width) * minSide)
                cg.setLineWidth(lineWidth)
                let points = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                guard let first = points.first else { continue }
                if points.count == 1 {
                    cg.fillEllipse(in: CGRect(x: first.x - lineWidth / 2, y: first.y - lineWidth / 2, width: lineWidth, height: lineWidth))
                } else {
                    cg.beginPath()
                    cg.move(to: first)
                    for p in points.dropFirst() { cg.addLine(to: p) }
                    cg.strokePath()
                }
            }
        }
        // The mask was drawn top-down in UIKit space; CIImage(cgImage:) keeps the same visual orientation.
        return image.cgImage.map { CIImage(cgImage: $0) }
    }

    // MARK: Frame (fit to a ratio, border)

    private func applyFrame(_ input: CIImage, frame: FrameState) -> CIImage {
        if frame.isIdentity { return input }
        var image = input
        let w = image.extent.width
        let h = image.extent.height

        if let aspect = frame.fit.aspect {
            let canvas = w / h > aspect ? CGSize(width: w, height: w / aspect) : CGSize(width: h * aspect, height: h)
            let canvasRect = CGRect(origin: .zero, size: canvas)
            let backdrop: CIImage
            if frame.blurFill {
                let cover = max(canvas.width / w, canvas.height / h)
                let scaled = image.transformed(by: CGAffineTransform(scaleX: cover, y: cover))
                let dx = (canvas.width - scaled.extent.width) / 2 - scaled.extent.minX
                let dy = (canvas.height - scaled.extent.height) / 2 - scaled.extent.minY
                backdrop = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
                    .clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(canvas.width, canvas.height) * 0.025])
                    .cropped(to: canvasRect)
            } else {
                backdrop = CIImage(color: CIColor(color: UIColor(hex: frame.fillHex))).cropped(to: canvasRect)
            }
            let placed = image.transformed(by: CGAffineTransform(
                translationX: (canvas.width - w) / 2 - image.extent.minX,
                y: (canvas.height - h) / 2 - image.extent.minY
            ))
            image = placed.composited(over: backdrop).cropped(to: canvasRect)
        }

        if frame.border > 0 {
            let side = min(image.extent.width, image.extent.height)
            let b = (side * frame.border / 100).rounded()
            if b >= 1 {
                let outer = CGRect(x: 0, y: 0, width: image.extent.width + 2 * b, height: image.extent.height + 2 * b)
                let color = CIImage(color: CIColor(color: UIColor(hex: frame.borderHex))).cropped(to: outer)
                let moved = image.transformed(by: CGAffineTransform(translationX: b - image.extent.minX, y: b - image.extent.minY))
                image = moved.composited(over: color).cropped(to: outer)
            }
        }
        return image
    }
}
