import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import Kelvara

/// Renders real Core Image graphs and reads the pixels back.
final class RenderTests: XCTestCase {
    let context = Renderer.shared.context
    let pipeline = RenderPipeline.shared

    private func flat(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGSize = CGSize(width: 200, height: 150)) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// sRGB 8-bit pixel at a top-left point.
    private func pixel(_ image: CIImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        let ext = image.extent
        let ciY = Int(ext.height) - 1 - y
        var px = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: ext.minX + CGFloat(x), y: ext.minY + CGFloat(ciY), width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Int(px[0]), Int(px[1]), Int(px[2]))
    }

    func testUneditedRecipeChangesNothing() {
        let src = flat(0.4, 0.5, 0.6)
        let out = pipeline.render(source: src, recipe: EditRecipe(), isRAW: false)
        XCTAssertEqual(out.extent.size, src.extent.size)
        let p = pixel(out, 50, 50), q = pixel(src, 50, 50)
        XCTAssertEqual(p.0, q.0, accuracy: 1)
        XCTAssertEqual(p.1, q.1, accuracy: 1)
        XCTAssertEqual(p.2, q.2, accuracy: 1)
    }

    func testExposureBrightens() {
        var r = EditRecipe()
        r.light.exposure = 1
        let out = pipeline.render(source: flat(0.3, 0.3, 0.3), recipe: r, isRAW: false)
        XCTAssertGreaterThan(pixel(out, 10, 10).0, pixel(flat(0.3, 0.3, 0.3), 10, 10).0 + 20)
    }

    func testSaturationMinus100IsGrey() {
        var r = EditRecipe()
        r.color.saturation = -100
        let p = pixel(pipeline.render(source: flat(0.8, 0.3, 0.1), recipe: r, isRAW: false), 20, 20)
        XCTAssertEqual(p.0, p.1, accuracy: 2)
        XCTAssertEqual(p.1, p.2, accuracy: 2)
    }

    func testCropAndQuarterTurnChangeTheSize() {
        var r = EditRecipe()
        r.geometry.quarterTurns = 1
        r.geometry.crop = NormRect(x: 0, y: 0, width: 0.5, height: 1)
        let out = pipeline.render(source: flat(0.5, 0.5, 0.5, size: CGSize(width: 400, height: 300)), recipe: r, isRAW: false)
        XCTAssertEqual(out.extent.width, 150, accuracy: 1)
        XCTAssertEqual(out.extent.height, 400, accuracy: 1)
        XCTAssertEqual(out.extent.minX, 0)
    }

    func testStraightenFillsTheFrame() {
        var r = EditRecipe()
        r.geometry.straighten = 12
        let out = pipeline.render(source: flat(0.5, 0.5, 0.5), recipe: r, isRAW: false)
        XCTAssertEqual(out.extent.size, CGSize(width: 200, height: 150))
        let corner = pixel(out, 0, 0)
        XCTAssertEqual(corner.0, pixel(flat(0.5, 0.5, 0.5), 0, 0).0, accuracy: 2, "no empty corners")
    }

    func testLinearMaskAffectsTheTopOnly() {
        var r = EditRecipe()
        var m = MaskLayer(name: "Top", kind: .linear)
        m.start = NormPoint(0.5, 0)
        m.end = NormPoint(0.5, 0.3)
        m.adjust.exposure = -2
        r.masks = [m]
        let out = pipeline.render(source: flat(0.6, 0.6, 0.6), recipe: r, isRAW: false)
        XCTAssertLessThan(pixel(out, 100, 2).0, pixel(out, 100, 140).0 - 40)
        XCTAssertEqual(pixel(out, 100, 140).0, pixel(flat(0.6, 0.6, 0.6), 0, 0).0, accuracy: 1)
    }

    func testInvertedRadialMaskAffectsTheOutside() {
        var r = EditRecipe()
        var m = MaskLayer(name: "R", kind: .radial)
        m.radiusX = 0.2; m.radiusY = 0.2; m.feather = 0.1; m.inverted = true
        m.adjust.exposure = 2
        r.masks = [m]
        let out = pipeline.render(source: flat(0.3, 0.3, 0.3), recipe: r, isRAW: false)
        XCTAssertGreaterThan(pixel(out, 2, 2).0, pixel(out, 100, 75).0 + 30)
    }

    func testBrushStrokeIsPainted() {
        var r = EditRecipe()
        var m = MaskLayer(name: "B", kind: .brush)
        m.strokes = [BrushStroke(points: [NormPoint(0.1, 0.5), NormPoint(0.4, 0.5)], radius: 0.04, feather: 0.2)]
        m.adjust.exposure = 2
        r.masks = [m]
        let out = pipeline.render(source: flat(0.3, 0.3, 0.3), recipe: r, isRAW: false)
        XCTAssertGreaterThan(pixel(out, 50, 75).0, pixel(out, 160, 75).0 + 30, "painted area is brighter")
        // Erasing the same stroke removes it.
        r.masks[0].strokes.append(BrushStroke(points: [NormPoint(0.05, 0.5), NormPoint(0.45, 0.5)], radius: 0.08, feather: 0.2, erase: true))
        let erased = pipeline.render(source: flat(0.3, 0.3, 0.3), recipe: r, isRAW: false)
        XCTAssertEqual(pixel(erased, 50, 75).0, pixel(erased, 160, 75).0, accuracy: 3)
    }

    /// A dark blemish on flat grey disappears with Heal and Remove.
    func testHealRemovesABlemish() {
        let base = flat(0.55, 0.55, 0.55)
        let dot = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.05)).cropped(to: CGRect(x: 95, y: 70, width: 10, height: 10))
        let src = dot.composited(over: base)
        XCTAssertLessThan(pixel(src, 100, 75).0, 60)
        for mode in [RetouchMode.heal, .remove, .clone] {
            var r = EditRecipe()
            r.retouch.spots = [RetouchSpot(mode: mode, center: NormPoint(0.5, 0.5), source: NormPoint(0.2, 0.5), radius: 0.06, feather: 0.3)]
            let out = pipeline.render(source: src, recipe: r, isRAW: false)
            XCTAssertEqual(pixel(out, 100, 75).0, pixel(base, 0, 0).0, accuracy: 8, "\(mode) left the blemish")
        }
    }

    func testHealKernelCompiles() {
        XCTAssertNotNil(Kernels.heal)
        XCTAssertNotNil(Kernels.lens)
        XCTAssertNotNil(Kernels.clipping)
        XCTAssertNotNil(Kernels.maskCombine)
        XCTAssertNotNil(Kernels.maskOpacity)
    }

    func testClippingOverlayMarksWhites() {
        var opts = RenderOptions()
        opts.clipping = true
        let out = pipeline.render(source: flat(1, 1, 1), recipe: EditRecipe(), isRAW: false, options: opts)
        let p = pixel(out, 5, 5)
        XCTAssertGreaterThan(p.0, 200)
        XCTAssertLessThan(p.1, 140)
    }

    func testEffectsAndOverlaysRenderEverywhere() {
        var r = EditRecipe()
        r.effects.grainAmount = 60
        r.effects.vignetteAmount = -60
        r.lens.distortion = 30
        r.lens.chromaticAberration = 40
        r.lens.vignetteCorrection = 50
        r.light.clarity = 40
        r.light.texture = -30
        r.light.dehaze = 30
        r.detail.sharpenAmount = 80
        r.detail.noiseLuminance = 40
        r.detail.noiseColor = 40
        let src = flat(0.5, 0.45, 0.4)
        for kind in TextureKind.allCases {
            r.overlay.texture = kind
            for mode in BlendMode.allCases {
                r.overlay.blend = mode
                let out = pipeline.render(source: src, recipe: r, isRAW: false)
                XCTAssertEqual(out.extent.size, src.extent.size)
                _ = pixel(out, 100, 75)
            }
        }
        // The vignette darkens the corners against the centre.
        var v = EditRecipe()
        v.effects.vignetteAmount = -80
        let vo = pipeline.render(source: src, recipe: v, isRAW: false)
        XCTAssertLessThan(pixel(vo, 1, 1).0, pixel(vo, 100, 75).0 - 20)
    }

    func testLUTIsAppliedWithIntensity() throws {
        // A LUT that maps everything to pure red.
        var t = "LUT_3D_SIZE 2\n"
        for _ in 0..<8 { t += "1 0 0\n" }
        let lut = try CubeLUT.parse(text: t, fallbackTitle: "Red")
        var res = RenderResources()
        res.lut = { _ in lut }
        var r = EditRecipe()
        r.look.lutID = "red"
        let full = pixel(pipeline.render(source: flat(0.2, 0.6, 0.6), recipe: r, isRAW: false, resources: res), 10, 10)
        XCTAssertGreaterThan(full.0, 240)
        XCTAssertLessThan(full.1, 10)
        r.look.lutIntensity = 50
        let half = pixel(pipeline.render(source: flat(0.2, 0.6, 0.6), recipe: r, isRAW: false, resources: res), 10, 10)
        XCTAssertGreaterThan(half.1, 40, "half intensity keeps some of the original")
    }

    func testEveryPresetRenders() {
        let src = flat(0.6, 0.45, 0.35)
        for preset in BuiltInPresets.all {
            let out = pipeline.render(source: src, recipe: preset.apply(to: EditRecipe()), isRAW: false)
            XCTAssertEqual(out.extent.size, src.extent.size, preset.name)
            _ = pixel(out, 10, 10)
        }
        let noir = BuiltInPresets.all.first { $0.id == "kv.noir" }!
        let p = pixel(pipeline.render(source: src, recipe: noir.apply(to: EditRecipe()), isRAW: false), 100, 75)
        XCTAssertEqual(p.0, p.2, accuracy: 3, "black and white")
    }

    func testSkinSmoothingNeedsFaces() {
        var r = EditRecipe()
        r.retouch.skinSmoothing = 80
        let src = flat(0.8, 0.6, 0.5)
        let out = pipeline.render(source: src, recipe: r, isRAW: false)
        XCTAssertEqual(pixel(out, 10, 10).0, pixel(src, 10, 10).0, accuracy: 1)
        var res = RenderResources()
        res.faces = [NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)]
        let smoothed = pipeline.render(source: src, recipe: r, isRAW: false, resources: res)
        XCTAssertEqual(smoothed.extent.size, src.extent.size)
    }
}
