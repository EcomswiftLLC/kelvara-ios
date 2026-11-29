import CoreImage
import CoreImage.CIFilterBuiltins

/// Texture overlays generated on the device from gradients and noise (no bundled third-party textures).
enum Textures {
    static func image(_ kind: TextureKind, for photo: CIImage, seed: Int, flipped: Bool, ext: CGRect) -> CIImage {
        var tex: CIImage
        switch kind {
        case .warmLeak:
            tex = leak(ext: ext, colors: [CIColor(red: 1.0, green: 0.42, blue: 0.12), CIColor(red: 1.0, green: 0.78, blue: 0.35)], seed: seed)
        case .coolLeak:
            tex = leak(ext: ext, colors: [CIColor(red: 0.2, green: 0.55, blue: 1.0), CIColor(red: 0.55, green: 0.95, blue: 0.9)], seed: seed)
        case .dust:
            tex = dust(ext: ext, seed: seed)
        case .paper:
            tex = paper(ext: ext, seed: seed)
        case .halation:
            tex = halation(photo, ext: ext)
        }
        if flipped {
            tex = tex.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: ext.width + 2 * ext.minX, ty: ext.height + 2 * ext.minY))
        }
        return tex.cropped(to: ext)
    }

    private static func black(_ ext: CGRect) -> CIImage { CIImage(color: .black).cropped(to: ext) }

    /// Two soft color blooms entering from one edge, like light leaking into a film camera.
    static func leak(ext: CGRect, colors: [CIColor], seed: Int) -> CIImage {
        let long = max(ext.width, ext.height)
        var out = black(ext)
        let offsets: [CGFloat] = [0.28, 0.72]
        for (i, color) in colors.enumerated() {
            let g = CIFilter.radialGradient()
            let jitter = CGFloat((seed * 37 + i * 53) % 100) / 100
            g.center = CGPoint(x: ext.minX - long * 0.05, y: ext.minY + ext.height * (offsets[i % offsets.count] + (jitter - 0.5) * 0.25))
            g.radius0 = 0
            g.radius1 = Float(long * (0.45 + 0.15 * jitter))
            g.color0 = color
            g.color1 = .black
            if let bloom = g.outputImage?.cropped(to: ext) {
                out = bloom.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: ext)
            }
        }
        return out
    }

    /// Sparse light specks of different sizes.
    static func dust(ext: CGRect, seed: Int) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return black(ext) }
        let long = max(ext.width, ext.height)
        let shifted = noise.transformed(by: CGAffineTransform(translationX: CGFloat(seed * 811 % 4096), y: CGFloat(seed * 467 % 4096)))
        var out = black(ext)
        for (scale, threshold) in [(long / 1800, 0.9975), (long / 700, 0.9992)] as [(CGFloat, Double)] {
            let specks = shifted
                .transformed(by: CGAffineTransform(scaleX: max(1, scale), y: max(1, scale)))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
                .applyingFilter("CIColorClamp", parameters: [:])
                .applyingFilter("CIToneCurve", parameters: [
                    "inputPoint0": CIVector(x: 0, y: 0),
                    "inputPoint1": CIVector(x: CGFloat(threshold - 0.002), y: 0),
                    "inputPoint2": CIVector(x: CGFloat(threshold), y: 0.05),
                    "inputPoint3": CIVector(x: CGFloat(threshold + 0.0015), y: 0.85),
                    "inputPoint4": CIVector(x: 1, y: 1),
                ])
                .cropped(to: ext)
            out = specks.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: ext)
        }
        return out.clampedToExtent().applyingGaussianBlur(sigma: max(0.6, long / 3000)).cropped(to: ext)
    }

    /// A warm, slightly mottled fibre texture for soft light or multiply.
    static func paper(ext: CGRect, seed: Int) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return black(ext) }
        let long = max(ext.width, ext.height)
        let shifted = noise.transformed(by: CGAffineTransform(translationX: CGFloat(seed * 293 % 4096), y: CGFloat(seed * 157 % 4096)))
        let mottle = shifted
            .transformed(by: CGAffineTransform(scaleX: max(1, long / 300), y: max(1, long / 300)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.22, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.2, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.17, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.42, y: 0.4, z: 0.36, w: 0),
            ])
            .cropped(to: ext)
            .clampedToExtent().applyingGaussianBlur(sigma: long / 600).cropped(to: ext)
        let fibre = shifted
            .transformed(by: CGAffineTransform(scaleX: max(1, long / 2400), y: max(1, long / 2400)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.44, y: 0.44, z: 0.44, w: 0),
            ])
            .cropped(to: ext)
        return fibre.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: mottle]).cropped(to: ext)
    }

    /// A red-orange glow around the brightest parts of the photo, like halation on film.
    static func halation(_ photo: CIImage, ext: CGRect) -> CIImage {
        let long = max(ext.width, ext.height)
        let bright = photo
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
                "inputGVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
                "inputBVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
            ])
            .applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.55, y: 0),
                "inputPoint2": CIVector(x: 0.75, y: 0.15),
                "inputPoint3": CIVector(x: 0.9, y: 0.6),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.35, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
            ])
        return bright.clampedToExtent().applyingGaussianBlur(sigma: long * 0.012).cropped(to: ext)
    }
}
