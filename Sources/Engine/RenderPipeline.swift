import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import Foundation

/// What the renderer needs besides the recipe: imported LUTs, computed masks and detected faces of this photo.
struct RenderResources {
    var lut: (String) -> CubeLUT? = { _ in nil }
    var autoMask: (String) -> CGImage? = { _ in nil }
    /// Face rectangles in normalised source coordinates (top-left origin), for skin smoothing.
    var faces: [NormRect] = []

    static let none = RenderResources()
}

struct RenderOptions {
    /// Leave out crop, rotation and straightening (the crop tool shows the whole frame).
    var skipGeometry = false
    /// Keep rotation and straightening but show the whole frame (no crop).
    var skipCropOnly = false
    /// Paint clipped highlights red and clipped shadows blue.
    var clipping = false
    /// Tint this mask's area so the person can see what it covers.
    var showMask: UUID? = nil
}

/// Builds the Core Image graph for a recipe. Every spatial amount (blur radii, grain size, brush width) is relative to
/// the photo's long side, so a small preview and the full-resolution export look the same.
///
/// Order: lens corrections, retouch, exposure, highlights/shadows, color cube (white balance, tone, curves, mixer,
/// grading, saturation), texture and clarity, skin, noise reduction and sharpening, local masks, LUT, vignette, grain,
/// texture overlay, geometry.
final class RenderPipeline {
    static let shared = RenderPipeline()

    private let lock = NSLock()
    private var cubeCache: [CubeSettings: Data] = [:]
    private var cubeOrder: [CubeSettings] = []
    private var strokeCache: [String: CGImage] = [:]
    private var strokeOrder: [String] = []
    private let skinCube: Data = ColorMath.skinCubeData()

    static let cubeDimension = 33

    func cube(for settings: CubeSettings) -> Data {
        lock.lock()
        if let cached = cubeCache[settings] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let data = ColorMath.cubeData(settings, dimension: Self.cubeDimension)
        lock.lock()
        cubeCache[settings] = data
        cubeOrder.append(settings)
        if cubeOrder.count > 12 {
            cubeCache[cubeOrder.removeFirst()] = nil
        }
        lock.unlock()
        return data
    }

    // MARK: Render

    func render(source input: CIImage, recipe r: EditRecipe, isRAW: Bool,
                resources: RenderResources = .none, options: RenderOptions = RenderOptions()) -> CIImage {
        // Work in a frame whose origin is (0, 0).
        var img = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
        let ext = img.extent
        let W = ext.width, H = ext.height
        let long = max(W, H)
        guard W >= 1, H >= 1 else { return img }
        let space = Space(width: W, height: H)

        // 1. Lens corrections.
        if r.lens.distortion != 0 { img = distort(img, amount: r.lens.distortion, ext: ext) }
        if r.lens.chromaticAberration != 0 { img = alignChannels(img, amount: r.lens.chromaticAberration, ext: ext) }
        if r.lens.vignetteCorrection > 0 {
            img = vignette(img, amount: r.lens.vignetteCorrection / 100 * 0.55, midpoint: 0.25, feather: 0.9, ext: ext)
        }

        // 2. Retouch.
        for spot in r.retouch.spots {
            img = applySpot(spot, to: img, space: space)
        }

        // 3. Exposure (RAW exposure is applied by the decoder).
        if !isRAW && r.light.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: r.light.exposure])
        }

        // 4. Local tone: highlight recovery and shadow lift.
        if r.light.highlights < 0 || r.light.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img
            f.highlightAmount = Float(1 + min(0, r.light.highlights) / 100 * 0.85)
            f.shadowAmount = Float(r.light.shadows / 100)
            f.radius = Float(min(10, max(1, long / 300)))
            img = (f.outputImage ?? img).cropped(to: ext)
        }

        // 5. Color cube.
        let cubeSettings = CubeSettings(recipe: r, isRAW: isRAW)
        if !cubeSettings.isIdentity {
            img = applyCube(cube(for: cubeSettings), dimension: Self.cubeDimension, to: img)
        }

        // 6. Texture and clarity.
        img = presence(img, texture: r.light.texture, clarity: r.light.clarity, ext: ext, long: long)

        // 7. Skin smoothing inside detected faces.
        if r.retouch.skinSmoothing > 0 && !resources.faces.isEmpty {
            img = smoothSkin(img, amount: r.retouch.skinSmoothing / 100, faces: resources.faces, space: space)
        }

        // 8. Noise reduction (RAW noise reduction runs in the decoder) and sharpening.
        if !isRAW && r.detail.noiseLuminance > 0 {
            let f = CIFilter.noiseReduction()
            f.inputImage = img
            f.noiseLevel = Float(r.detail.noiseLuminance / 100 * 0.06)
            f.sharpness = 0.3
            img = (f.outputImage ?? img).cropped(to: ext)
        }
        if !isRAW && r.detail.noiseColor > 0 {
            let sigma = long * 0.0035 * (0.3 + r.detail.noiseColor / 100)
            let blurred = img.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: ext)
            // Hue and saturation from the blurred copy, luminance from the sharp one.
            img = blurred.applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        }
        if r.detail.sharpenAmount > 0 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = img
            f.sharpness = Float(r.detail.sharpenAmount / 100 * 0.9)
            f.radius = Float(max(0.5, r.detail.sharpenRadius * long / 1600))
            img = (f.outputImage ?? img).cropped(to: ext)
        }

        // 9. Local adjustments.
        for layer in r.masks where layer.visible && !layer.adjust.isNeutral {
            guard let mask = maskImage(layer, space: space, resources: resources) else { continue }
            let adjusted = applyLocal(layer.adjust, to: img, ext: ext, long: long)
            img = adjusted.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask,
            ]).cropped(to: ext)
        }

        // 10. LUT.
        if let id = r.look.lutID, r.look.lutIntensity > 0, let lut = resources.lut(id) {
            let looked = applyCube(lut.data, dimension: lut.dimension, to: img)
            img = r.look.lutIntensity >= 100 ? looked : mix(img, looked, amount: r.look.lutIntensity / 100, ext: ext)
        }

        // 11. Effects.
        if r.effects.vignetteAmount != 0 {
            img = vignette(img, amount: r.effects.vignetteAmount / 100, midpoint: r.effects.vignetteMidpoint / 100,
                           feather: r.effects.vignetteFeather / 100, ext: ext)
        }
        if r.effects.grainAmount > 0 {
            img = grain(img, amount: r.effects.grainAmount / 100, size: r.effects.grainSize / 100, ext: ext, long: long)
        }
        if let kind = r.overlay.texture, r.overlay.opacity > 0 {
            let texture = Textures.image(kind, for: img, seed: r.overlay.seed, flipped: r.overlay.flipped, ext: ext)
            img = blend(texture, over: img, mode: r.overlay.blend, opacity: r.overlay.opacity / 100, ext: ext)
        }

        if let id = options.showMask, let layer = r.masks.first(where: { $0.id == id }),
           let mask = maskImage(layer, space: space, resources: resources, forDisplay: true) {
            let tint = CIImage(color: CIColor(red: 0.95, green: 0.25, blue: 0.2)).cropped(to: ext)
            let half = mask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.55, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.55, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.55, y: 0, z: 0, w: 0),
            ])
            img = tint.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: half])
                .cropped(to: ext)
        }

        if options.clipping, let k = Kernels.clipping {
            img = k.apply(extent: ext, arguments: [img]) ?? img
        }

        img = img.cropped(to: ext)

        // 12. Geometry.
        if !options.skipGeometry {
            img = applyGeometry(img, settings: r.geometry, size: ext.size, cropped: !options.skipCropOnly)
        }
        return img
    }

    // MARK: Geometry

    func applyGeometry(_ img: CIImage, settings: GeometrySettings, size: CGSize, cropped: Bool) -> CIImage {
        guard !settings.isIdentity else { return img }
        let math = GeometryMath(sourceSize: size, settings: settings)
        let frame = math.frameSize
        // Top-left based transform, conjugated into Core Image's bottom-left space.
        let toTopLeft = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        let toBottomLeft = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: frame.height)
        let t = toTopLeft.concatenating(math.sourceToFrame).concatenating(toBottomLeft)
        let frameRect = CGRect(origin: .zero, size: frame)
        var out = img.clampedToExtent().transformed(by: t).cropped(to: frameRect)
        if cropped {
            let c = math.cropRect
            let ciRect = CGRect(x: c.minX, y: frame.height - c.maxY, width: c.width, height: c.height).integral
                .intersection(frameRect)
            out = out.cropped(to: ciRect).transformed(by: CGAffineTransform(translationX: -ciRect.minX, y: -ciRect.minY))
        }
        return out
    }

    // MARK: Color

    func applyCube(_ data: Data, dimension: Int, to img: CIImage) -> CIImage {
        let f = CIFilter.colorCubeWithColorSpace()
        f.inputImage = img
        f.cubeDimension = Float(dimension)
        f.cubeData = data
        f.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return f.outputImage?.cropped(to: img.extent) ?? img
    }

    func mix(_ a: CIImage, _ b: CIImage, amount: Double, ext: CGRect) -> CIImage {
        let f = CIFilter.dissolveTransition()
        f.inputImage = a
        f.targetImage = b
        f.time = Float(min(max(amount, 0), 1))
        return f.outputImage?.cropped(to: ext) ?? b
    }

    // MARK: Presence

    func presence(_ input: CIImage, texture: Double, clarity: Double, ext: CGRect, long: CGFloat) -> CIImage {
        var img = input
        if clarity > 0 {
            img = img.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: long * 0.02, kCIInputIntensityKey: clarity / 100 * 0.7,
            ]).cropped(to: ext)
        } else if clarity < 0 {
            let soft = img.clampedToExtent().applyingGaussianBlur(sigma: long * 0.008).cropped(to: ext)
            img = mix(img, soft, amount: -clarity / 100 * 0.6, ext: ext)
        }
        if texture > 0 {
            img = img.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: max(1, long * 0.0025), kCIInputIntensityKey: texture / 100 * 1.1,
            ]).cropped(to: ext)
        } else if texture < 0 {
            let soft = img.clampedToExtent().applyingGaussianBlur(sigma: max(0.6, long * 0.0012)).cropped(to: ext)
            img = mix(img, soft, amount: -texture / 100 * 0.8, ext: ext)
        }
        return img
    }

    // MARK: Local adjustments

    func applyLocal(_ a: LocalAdjustment, to input: CIImage, ext: CGRect, long: CGFloat) -> CIImage {
        var img = input
        if a.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure])
        }
        if a.shadows != 0 || a.highlights < 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img
            f.highlightAmount = Float(1 + min(0, a.highlights) / 100 * 0.85)
            f.shadowAmount = Float(a.shadows / 100)
            img = (f.outputImage ?? img).cropped(to: ext)
        }
        let cube = CubeSettings(local: a)
        if !cube.isIdentity { img = applyCube(self.cube(for: cube), dimension: Self.cubeDimension, to: img) }
        if a.clarity != 0 { img = presence(img, texture: 0, clarity: a.clarity, ext: ext, long: long) }
        if a.sharpness > 0 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness / 100 * 0.9])
                .cropped(to: ext)
        } else if a.sharpness < 0 {
            let soft = img.clampedToExtent().applyingGaussianBlur(sigma: long * 0.004 * (-a.sharpness / 100)).cropped(to: ext)
            img = soft
        }
        return img.cropped(to: ext)
    }

    /// Coordinates helper: normalised top-left points to Core Image pixels.
    struct Space {
        let width: CGFloat
        let height: CGFloat
        var long: CGFloat { max(width, height) }
        var extent: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
        func point(_ p: NormPoint) -> CGPoint { CGPoint(x: CGFloat(p.x) * width, y: CGFloat(1 - p.y) * height) }
    }

    /// The mask of a layer as a grey image over the whole photo (white = full effect), or nil when it is empty.
    func maskImage(_ layer: MaskLayer, space: Space, resources: RenderResources, forDisplay: Bool = false) -> CIImage? {
        let ext = space.extent
        let black = CIImage(color: .black).cropped(to: ext)
        var base: CIImage
        switch layer.kind {
        case .linear:
            let f = CIFilter.smoothLinearGradient()
            f.point0 = space.point(layer.start)
            f.point1 = space.point(layer.end)
            f.color0 = .white
            f.color1 = .black
            base = (f.outputImage ?? black).cropped(to: ext)
        case .radial:
            let f = CIFilter.radialGradient()
            f.center = .zero
            f.radius0 = Float(max(0, 1 - max(0.02, layer.feather)))
            f.radius1 = 1
            f.color0 = .white
            f.color1 = .black
            let rx = max(1, CGFloat(layer.radiusX) * space.long)
            let ry = max(1, CGFloat(layer.radiusY) * space.long)
            let c = space.point(layer.center)
            let t = CGAffineTransform(scaleX: rx, y: ry)
                .concatenating(CGAffineTransform(rotationAngle: -CGFloat(layer.rotation * .pi / 180)))
                .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
            base = (f.outputImage ?? black).transformed(by: t).cropped(to: ext)
        case .brush:
            base = black
        case .subject, .sky, .background:
            if let file = layer.autoMaskFile, let cg = resources.autoMask(file) {
                let m = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
                let sx = space.width / m.extent.width, sy = space.height / m.extent.height
                base = m.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: ext)
                if layer.kind == .background {
                    base = base.applyingFilter("CIColorInvert").cropped(to: ext)
                }
            } else {
                base = black
            }
        }
        if !layer.strokes.isEmpty, let (add, erase) = strokeImages(layer, space: space) {
            if let k = Kernels.maskCombine {
                base = k.apply(extent: ext, arguments: [base, add, erase]) ?? base
            } else {
                base = add.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: base]).cropped(to: ext)
            }
        }
        let opacity = forDisplay ? 1 : layer.opacity
        if layer.inverted || opacity < 1 {
            if let k = Kernels.maskOpacity {
                base = k.apply(extent: ext, arguments: [base, opacity, layer.inverted ? 1.0 : 0.0]) ?? base
            } else if layer.inverted {
                base = base.applyingFilter("CIColorInvert")
            }
        }
        return base.cropped(to: ext)
    }

    /// Brush strokes rasterised once per stroke set and size (cached), then softened by their feather.
    func strokeImages(_ layer: MaskLayer, space: Space) -> (CIImage, CIImage)? {
        let maxSide: CGFloat = 2048
        let scale = min(1, maxSide / space.long)
        let w = max(1, Int((space.width * scale).rounded())), h = max(1, Int((space.height * scale).rounded()))
        var hasher = Hasher()
        hasher.combine(layer.strokes.count)
        for s in layer.strokes {
            hasher.combine(s.erase)
            hasher.combine(s.radius)
            hasher.combine(s.points.count)
            if let first = s.points.first { hasher.combine(first) }
            if let last = s.points.last { hasher.combine(last) }
        }
        let key = "\(layer.id.uuidString)-\(w)x\(h)-\(hasher.finalize())"
        let addKey = key + "-a", eraseKey = key + "-e"
        lock.lock()
        let cachedAdd = strokeCache[addKey], cachedErase = strokeCache[eraseKey]
        lock.unlock()
        var addCG = cachedAdd, eraseCG = cachedErase
        if addCG == nil || eraseCG == nil {
            addCG = rasterize(layer.strokes, width: w, height: h, erasePass: false)
            eraseCG = rasterize(layer.strokes, width: w, height: h, erasePass: true)
            lock.lock()
            if let a = addCG, let e = eraseCG {
                strokeCache[addKey] = a
                strokeCache[eraseKey] = e
                strokeOrder.append(contentsOf: [addKey, eraseKey])
                while strokeOrder.count > 16 { strokeCache[strokeOrder.removeFirst()] = nil }
            }
            lock.unlock()
        }
        guard let a = addCG, let e = eraseCG else { return nil }
        let ext = space.extent
        let up = CGAffineTransform(scaleX: space.width / CGFloat(w), y: space.height / CGFloat(h))
        let feather = layer.strokes.map(\.feather).reduce(0, +) / Double(max(1, layer.strokes.count))
        let radius = layer.strokes.map(\.radius).reduce(0, +) / Double(max(1, layer.strokes.count))
        let sigma = max(0.5, CGFloat(radius * feather) * space.long * 0.6)
        func soft(_ cg: CGImage) -> CIImage {
            CIImage(cgImage: cg, options: [.colorSpace: NSNull()]).transformed(by: up)
                .clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: ext)
        }
        return (soft(a), soft(e))
    }

    /// Draws strokes in order into a grey bitmap. The add pass paints added strokes white and clears erased ones;
    /// the erase pass does the opposite. Their combination follows the order of painting closely.
    func rasterize(_ strokes: [BrushStroke], width: Int, height: Int, erasePass: Bool) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Top-left coordinates.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let long = CGFloat(max(width, height))
        for stroke in strokes {
            let paintWhite = stroke.erase == erasePass
            ctx.setStrokeColor(gray: paintWhite ? 1 : 0, alpha: 1)
            ctx.setFillColor(gray: paintWhite ? 1 : 0, alpha: 1)
            let lineWidth = max(1, CGFloat(stroke.radius) * long * 2)
            ctx.setLineWidth(lineWidth)
            let pts = stroke.points.map { CGPoint(x: CGFloat($0.x) * CGFloat(width), y: CGFloat($0.y) * CGFloat(height)) }
            if pts.count == 1, let p = pts.first {
                ctx.fillEllipse(in: CGRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2, width: lineWidth, height: lineWidth))
            } else if pts.count > 1 {
                ctx.beginPath()
                ctx.addLines(between: pts)
                ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    // MARK: Retouch

    func applySpot(_ spot: RetouchSpot, to img: CIImage, space: Space) -> CIImage {
        let ext = space.extent
        let c = space.point(spot.center)
        let s = space.point(spot.source)
        let r = max(1, CGFloat(spot.radius) * space.long)
        // Move the source patch onto the spot.
        let shifted = img.transformed(by: CGAffineTransform(translationX: c.x - s.x, y: c.y - s.y))
        var patch = shifted
        let region = CGRect(x: c.x - r * 4, y: c.y - r * 4, width: r * 8, height: r * 8).intersection(ext)
        if spot.mode != .clone, let kernel = Kernels.heal, !region.isEmpty {
            // Hard hole mask (white outside the spot), blurred: averages of the surroundings only.
            let hole = CIFilter.radialGradient()
            hole.center = c
            hole.radius0 = Float(r)
            hole.radius1 = Float(r + 1)
            hole.color0 = .black
            hole.color1 = .white
            let outside = (hole.outputImage ?? CIImage(color: .white)).cropped(to: region)
            let sigma = r * 0.85
            func blurred(_ i: CIImage) -> CIImage {
                i.cropped(to: region).clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: region)
            }
            let maskedTarget = img.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: outside])
            let maskedSource = shifted.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: outside])
            if let healed = kernel.apply(extent: region, arguments: [shifted.cropped(to: region), blurred(maskedSource),
                                                                       blurred(maskedTarget), blurred(outside)]) {
                patch = healed
            }
        }
        let soft = CIFilter.radialGradient()
        soft.center = c
        soft.radius0 = Float(r * CGFloat(1 - min(0.95, spot.feather * 0.8)))
        soft.radius1 = Float(r)
        let o = CGFloat(min(max(spot.opacity, 0), 1))
        soft.color0 = CIColor(red: o, green: o, blue: o)
        soft.color1 = .black
        let mask = (soft.outputImage ?? CIImage(color: .black)).cropped(to: ext)
        return patch.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask,
        ]).cropped(to: ext)
    }

    // MARK: Skin

    func smoothSkin(_ img: CIImage, amount: Double, faces: [NormRect], space: Space) -> CIImage {
        let ext = space.extent
        var region = CIImage(color: .black).cropped(to: ext)
        var faceSize: CGFloat = 0
        for face in faces {
            let c = space.point(NormPoint(face.x + face.width / 2, face.y + face.height / 2))
            let rw = CGFloat(face.width) * space.width, rh = CGFloat(face.height) * space.height
            faceSize = max(faceSize, max(rw, rh))
            let g = CIFilter.radialGradient()
            g.center = .zero
            g.radius0 = 0.75
            g.radius1 = 1
            g.color0 = .white
            g.color1 = .black
            // Faces plus some neck and forehead.
            let t = CGAffineTransform(scaleX: rw * 0.85, y: rh * 1.05).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
            let blob = (g.outputImage ?? region).transformed(by: t).cropped(to: ext)
            region = blob.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: region]).cropped(to: ext)
        }
        let skin = applyCube(skinCube, dimension: 24, to: img)
        let mask = skin.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: region])
            .clampedToExtent().applyingGaussianBlur(sigma: max(1, faceSize * 0.01)).cropped(to: ext)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(amount), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: CGFloat(amount), y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: CGFloat(amount), y: 0, z: 0, w: 0),
            ])
        // Smooth the broad tones but keep a little of the fine texture so skin does not look plastic.
        let sigma = max(1, faceSize * 0.012)
        let smooth = img.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: ext)
        let keep = mix(smooth, img, amount: 0.25, ext: ext)
        return keep.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask,
        ]).cropped(to: ext)
    }

    // MARK: Lens

    func distort(_ img: CIImage, amount: Double, ext: CGRect) -> CIImage {
        guard let kernel = Kernels.lens else { return img }
        let k = CGFloat(amount / 100 * 0.18)
        let norm = hypot(ext.width, ext.height) / 2
        let zoom: CGFloat = k > 0 ? 1 / (1 + k) : 1
        let c = CIVector(x: ext.midX, y: ext.midY)
        let src = img.clampedToExtent()
        let centre = CGPoint(x: ext.midX, y: ext.midY)
        return kernel.apply(extent: ext, roiCallback: { _, rect in
            RenderPipeline.lensROI(for: rect, centre: centre, k: k, norm: norm, zoom: zoom)
        }, image: src, arguments: [c, k, norm, zoom])?.cropped(to: ext) ?? img
    }

    /// The source area a tile of the lens warp reads: the tile's outline mapped through the same formula as the kernel,
    /// plus a margin. Asking for the whole picture here (as before) made Core Image unable to tile the warp, so a
    /// full-size export of a large photo ran out of memory and came out blank.
    static func lensROI(for rect: CGRect, centre: CGPoint, k: CGFloat, norm: CGFloat, zoom: CGFloat) -> CGRect {
        guard !rect.isInfinite, !rect.isNull, rect.width > 0, rect.height > 0, norm > 0 else { return rect }
        func map(_ p: CGPoint) -> CGPoint {
            let dx = (p.x - centre.x) / norm, dy = (p.y - centre.y) / norm
            let s = (1 + k * (dx * dx + dy * dy)) * zoom * norm
            return CGPoint(x: centre.x + dx * s, y: centre.y + dy * s)
        }
        let steps = 16
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        func add(_ p: CGPoint) {
            let q = map(p)
            minX = min(minX, q.x); maxX = max(maxX, q.x); minY = min(minY, q.y); maxY = max(maxY, q.y)
        }
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            add(CGPoint(x: rect.minX + t * rect.width, y: rect.minY))
            add(CGPoint(x: rect.minX + t * rect.width, y: rect.maxY))
            add(CGPoint(x: rect.minX, y: rect.minY + t * rect.height))
            add(CGPoint(x: rect.maxX, y: rect.minY + t * rect.height))
        }
        if rect.contains(centre) { add(centre) }
        let pad = 4 + 0.02 * max(rect.width, rect.height)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -pad, dy: -pad).integral
    }

    func alignChannels(_ img: CIImage, amount: Double, ext: CGRect) -> CIImage {
        let k = CGFloat(amount / 100 * 0.004)
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat, scale: CGFloat) -> CIImage {
            let only = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
            ])
            let t = CGAffineTransform(translationX: -ext.midX, y: -ext.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: ext.midX, y: ext.midY))
            return only.clampedToExtent().transformed(by: t).cropped(to: ext)
        }
        let red = channel(1, 0, 0, alpha: 0, scale: 1 + k)
        let green = channel(0, 1, 0, alpha: 1, scale: 1)
        let blue = channel(0, 0, 1, alpha: 0, scale: 1 - k)
        return red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: green])
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: blue])
            .cropped(to: ext)
    }

    // MARK: Effects

    /// Negative amounts darken the edges, positive amounts lighten them.
    func vignette(_ img: CIImage, amount: Double, midpoint: Double, feather: Double, ext: CGRect) -> CIImage {
        let f = CIFilter.radialGradient()
        f.center = .zero
        let outer = 0.75 + midpoint * 0.75
        let inner = outer * (1 - (0.2 + feather * 0.75))
        f.radius0 = Float(inner)
        f.radius1 = Float(outer)
        f.color0 = .black
        f.color1 = .white
        let t = CGAffineTransform(scaleX: ext.width / 2, y: ext.height / 2)
            .concatenating(CGAffineTransform(translationX: ext.midX, y: ext.midY))
        let mask = (f.outputImage ?? CIImage(color: .black)).transformed(by: t).cropped(to: ext)
        let ev = amount < 0 ? amount * 2.2 : amount * 1.4
        let target = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
        return target.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask,
        ]).cropped(to: ext)
    }

    func grain(_ img: CIImage, amount: Double, size: Double, ext: CGRect, long: CGFloat) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return img }
        let scale = max(1, long / 2400 * CGFloat(0.8 + size * 2.6))
        let k = CGFloat(amount * 0.55)
        let mono = noise
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.5 - k / 2, y: 0.5 - k / 2, z: 0.5 - k / 2, w: 0),
            ])
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: ext)
        return mono.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
    }

    func blend(_ top: CIImage, over img: CIImage, mode: BlendMode, opacity: Double, ext: CGRect) -> CIImage {
        let name: String
        switch mode {
        case .screen: name = "CIScreenBlendMode"
        case .overlay: name = "CIOverlayBlendMode"
        case .softLight: name = "CISoftLightBlendMode"
        case .multiply: name = "CIMultiplyBlendMode"
        case .lighten: name = "CILightenBlendMode"
        }
        let blended = top.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        return opacity >= 1 ? blended : mix(img, blended, amount: opacity, ext: ext)
    }
}
