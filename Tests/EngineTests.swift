import XCTest
import CoreImage
@testable import Kelvara

final class ColorMathTests: XCTestCase {
    func testIdentityCubeIsIdentity() {
        let s = CubeSettings()
        XCTAssertTrue(s.isIdentity)
        let p = ColorMath.Prepared(s)
        for c in [(0.0, 0.0, 0.0), (1.0, 1.0, 1.0), (0.2, 0.5, 0.8), (0.9, 0.1, 0.4)] {
            let out = ColorMath.transform(c, p)
            XCTAssertEqual(out.0, c.0, accuracy: 1e-9)
            XCTAssertEqual(out.1, c.1, accuracy: 1e-9)
            XCTAssertEqual(out.2, c.2, accuracy: 1e-9)
        }
    }

    func testContrastFixesEndsAndMidAndIsMonotonic() {
        for amount in [-100.0, -40, 30, 100] {
            XCTAssertEqual(ColorMath.contrast(0, amount: amount), 0, accuracy: 1e-9)
            XCTAssertEqual(ColorMath.contrast(0.5, amount: amount), 0.5, accuracy: 1e-9)
            XCTAssertEqual(ColorMath.contrast(1, amount: amount), 1, accuracy: 1e-9)
            var last = -1.0
            for i in 0...100 {
                let v = ColorMath.contrast(Double(i) / 100, amount: amount)
                XCTAssertGreaterThanOrEqual(v, last)
                last = v
            }
        }
        XCTAssertLessThan(ColorMath.contrast(0.25, amount: 60), 0.25, "positive contrast darkens the lower quarter")
        XCTAssertGreaterThan(ColorMath.contrast(0.25, amount: -60), 0.25)
    }

    func testCurvePassesThroughPointsAndStaysMonotonic() {
        let pts = [CurvePoint(0, 0.05), CurvePoint(0.3, 0.2), CurvePoint(0.7, 0.85), CurvePoint(1, 0.95)]
        for p in pts { XCTAssertEqual(ColorMath.evaluateCurve(pts, at: p.x), p.y, accuracy: 1e-9) }
        let table = ColorMath.curveTable(pts)
        for i in 1..<table.count { XCTAssertGreaterThanOrEqual(table[i], table[i - 1] - 1e-9) }
        XCTAssertEqual(ColorMath.curveTable(ToneCurves.identity, size: 5), [0, 0.25, 0.5, 0.75, 1])
    }

    func testSanitizedSortsAndDropsDuplicates() {
        let s = ColorMath.sanitized([CurvePoint(1, 1), CurvePoint(0, 0), CurvePoint(0.5, 0.4), CurvePoint(0.50001, 0.6), CurvePoint(-1, 2)])
        XCTAssertEqual(s.first?.x, 0)
        XCTAssertEqual(s.count, 3)
        XCTAssertTrue(s.allSatisfy { (0...1).contains($0.y) })
    }

    func testHSLRoundTrip() {
        for c in [(0.8, 0.2, 0.1), (0.1, 0.6, 0.9), (0.5, 0.5, 0.5), (0.95, 0.9, 0.2)] {
            let (h, s, l) = ColorMath.rgbToHSL(c.0, c.1, c.2)
            let (r, g, b) = ColorMath.hslToRGB(h, s, l)
            XCTAssertEqual(r, c.0, accuracy: 1e-6)
            XCTAssertEqual(g, c.1, accuracy: 1e-6)
            XCTAssertEqual(b, c.2, accuracy: 1e-6)
        }
    }

    func testBandWeightsSumToOneAndPeakAtCentre() {
        for hue in stride(from: 0.0, to: 360, by: 7) {
            let w = ColorMath.bandWeights(hue: hue)
            XCTAssertEqual(w.reduce(0, +), 1, accuracy: 1e-9, "hue \(hue)")
        }
        for band in HSLBandKind.allCases {
            XCTAssertEqual(ColorMath.bandWeights(hue: band.hue)[band.rawValue], 1, accuracy: 1e-9)
        }
    }

    func testMixerOnlyMovesTheChosenColorAndLeavesGreys() {
        var hsl = HSLSettings()
        hsl[.blue] = HSLBand(hue: 0, saturation: -100, luminance: 0)
        let blue = ColorMath.applyHSL((0.1, 0.25, 0.8), hsl)
        let (_, sBlue, _) = ColorMath.rgbToHSL(blue.0, blue.1, blue.2)
        XCTAssertLessThan(sBlue, 0.05, "blue is desaturated")
        let red = ColorMath.applyHSL((0.8, 0.1, 0.1), hsl)
        XCTAssertEqual(red.0, 0.8, accuracy: 1e-6, "red is untouched")
        let grey = ColorMath.applyHSL((0.4, 0.4, 0.4), hsl)
        XCTAssertEqual(grey.0, 0.4, accuracy: 1e-9)
    }

    func testSaturationMinus100MakesGrey() {
        let out = ColorMath.applySaturation((0.8, 0.3, 0.1), vibrance: 0, saturation: -100)
        XCTAssertEqual(out.0, out.1, accuracy: 1e-9)
        XCTAssertEqual(out.1, out.2, accuracy: 1e-9)
    }

    func testWarmerWhiteBalanceRaisesRedOverBlue() {
        var s = CubeSettings()
        s.temperature = 60
        let out = ColorMath.transform((0.5, 0.5, 0.5), ColorMath.Prepared(s))
        XCTAssertGreaterThan(out.0, out.2)
        var raw = s
        raw.applyWhiteBalance = false
        XCTAssertTrue(raw.isIdentity, "RAW white balance is left to the decoder")
    }

    func testGradeWeightsSumToOne() {
        for y in stride(from: 0.0, through: 1, by: 0.05) {
            let (a, b, c) = ColorMath.gradeWeights(luma: y, blending: 50, balance: 0)
            XCTAssertEqual(a + b + c, 1, accuracy: 1e-9)
        }
        XCTAssertGreaterThan(ColorMath.gradeWeights(luma: 0.05, blending: 50, balance: 0).0, 0.7)
        XCTAssertGreaterThan(ColorMath.gradeWeights(luma: 0.95, blending: 50, balance: 0).2, 0.7)
    }

    func testCubeDataSize() {
        var s = CubeSettings()
        s.contrast = 20
        XCTAssertEqual(ColorMath.cubeData(s, dimension: 9).count, 9 * 9 * 9 * 4 * MemoryLayout<Float>.size)
    }

    func testRawTemperatureMovesInMireds() {
        XCTAssertEqual(PhotoSource.rawTemperature(asShot: 5000, adjust: 0), 5000, accuracy: 0.5)
        XCTAssertGreaterThan(PhotoSource.rawTemperature(asShot: 5000, adjust: 50), 5000)
        XCTAssertLessThan(PhotoSource.rawTemperature(asShot: 5000, adjust: -50), 5000)
        XCTAssertLessThanOrEqual(PhotoSource.rawTemperature(asShot: 5000, adjust: 100), 50_000)
    }
}

final class CubeLUTTests: XCTestCase {
    private func identityText(_ n: Int, title: String = "Test") -> String {
        var t = "# comment\nTITLE \"\(title)\"\nLUT_3D_SIZE \(n)\n"
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            t += "\(Double(r) / Double(n - 1)) \(Double(g) / Double(n - 1)) \(Double(b) / Double(n - 1))\n"
        } } }
        return t
    }

    func testParsesA3DLUT() throws {
        let lut = try CubeLUT.parse(text: identityText(3), fallbackTitle: "x")
        XCTAssertEqual(lut.dimension, 3)
        XCTAssertEqual(lut.title, "Test")
        XCTAssertEqual(lut.data.count, 27 * 4 * 4)
        lut.data.withUnsafeBytes { raw in
            let f = raw.bindMemory(to: Float.self)
            XCTAssertEqual(f[4], 0.5, accuracy: 1e-6, "second entry: red moves fastest")
            XCTAssertEqual(f[3], 1)
        }
    }

    func testRejectsBadFiles() {
        XCTAssertThrowsError(try CubeLUT.parse(text: "LUT_1D_SIZE 4\n0 0 0\n", fallbackTitle: "x")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .oneDimensional)
        }
        XCTAssertThrowsError(try CubeLUT.parse(text: "0 0 0\n1 1 1\n", fallbackTitle: "x")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .missingSize)
        }
        XCTAssertThrowsError(try CubeLUT.parse(text: "LUT_3D_SIZE 2\n0 0 0\n", fallbackTitle: "x")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .wrongCount(expected: 8, found: 1))
        }
        XCTAssertThrowsError(try CubeLUT.parse(text: "LUT_3D_SIZE 99\n", fallbackTitle: "x"))
    }

    func testDomainIsRescaled() throws {
        var t = "LUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n"
        for _ in 0..<8 { t += "2 1 0\n" }
        let lut = try CubeLUT.parse(text: t, fallbackTitle: "x")
        lut.data.withUnsafeBytes { raw in
            let f = raw.bindMemory(to: Float.self)
            XCTAssertEqual(f[0], 1, accuracy: 1e-6)
            XCTAssertEqual(f[1], 0.5, accuracy: 1e-6)
        }
    }

    func testSerializeRoundTrip() throws {
        let lut = try CubeLUT.parse(text: identityText(4), fallbackTitle: "x")
        let text = CubeLUT.serialize(title: "Back", dimension: 4, data: lut.data)
        let again = try CubeLUT.parse(text: text, fallbackTitle: "x")
        XCTAssertEqual(again.title, "Back")
        XCTAssertEqual(again.dimension, 4)
        XCTAssertEqual(again.data.count, lut.data.count)
    }
}

final class GeometryTests: XCTestCase {
    func testRoundTripForEveryTransform() {
        let size = CGSize(width: 4000, height: 3000)
        for turns in 0..<4 {
            for flip in [false, true] {
                for angle in [0.0, 7.5, -30] {
                    var g = GeometrySettings()
                    g.quarterTurns = turns
                    g.flipHorizontal = flip
                    g.straighten = angle
                    g.crop = NormRect(x: 0.1, y: 0.2, width: 0.6, height: 0.5)
                    let m = GeometryMath(sourceSize: size, settings: g)
                    for p in [NormPoint(0.3, 0.4), NormPoint(0.5, 0.5), NormPoint(0.7, 0.35)] {
                        let back = m.inverse(m.forward(p))
                        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
                        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
                        let back2 = m.inverseUncropped(m.forwardUncropped(p))
                        XCTAssertEqual(back2.x, p.x, accuracy: 1e-9)
                    }
                }
            }
        }
    }

    func testQuarterTurnMovesTopLeftToTopRight() {
        var g = GeometrySettings()
        g.quarterTurns = 1
        let m = GeometryMath(sourceSize: CGSize(width: 400, height: 300), settings: g)
        XCTAssertEqual(m.frameSize, CGSize(width: 300, height: 400))
        let p = m.forward(NormPoint(0, 0))
        XCTAssertEqual(p.x, 1, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0, accuracy: 1e-9)
    }

    func testCoverScale() {
        XCTAssertEqual(GeometryMath.coverScale(size: CGSize(width: 100, height: 100), angle: 0), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(GeometryMath.coverScale(size: CGSize(width: 300, height: 200), angle: 0.2), 1.2)
    }

    func testCenteredCropKeepsTheRatio() {
        let frame = CGSize(width: 4000, height: 3000)
        let c = GeometryMath.centeredCrop(aspect: 1, frame: frame)
        XCTAssertEqual(c.width * 4000, c.height * 3000, accuracy: 1e-6)
        let fit = GeometryMath.fit(NormRect.full, aspect: 16.0 / 9, frame: frame)
        XCTAssertEqual(fit.width * 4000 / (fit.height * 3000), 16.0 / 9, accuracy: 1e-6)
        XCTAssertEqual(GeometryMath(sourceSize: frame, settings: GeometrySettings()).outputSize, frame)
    }
}

final class RecipeTests: XCTestCase {
    func testCodableRoundTripAndOldFiles() throws {
        var r = EditRecipe()
        r.light.exposure = 1.25
        r.hsl[.green] = HSLBand(hue: 10, saturation: -20, luminance: 5)
        r.masks = [MaskLayer(name: "Sky", kind: .linear)]
        r.retouch.spots = [RetouchSpot(mode: .heal, center: .center, source: NormPoint(0.6, 0.5), radius: 0.03)]
        let data = try JSONEncoder().encode(r)
        XCTAssertEqual(try JSONDecoder().decode(EditRecipe.self, from: data), r)
        // A file written before most groups existed still opens.
        let old = try JSONDecoder().decode(EditRecipe.self, from: Data(#"{"version":1,"light":{"exposure":0.5,"contrast":0,"highlights":0,"shadows":0,"whites":0,"blacks":0,"texture":0,"clarity":0,"dehaze":0}}"#.utf8))
        XCTAssertEqual(old.light.exposure, 0.5)
        XCTAssertEqual(old.hsl.bands.count, 8)
        XCTAssertTrue(old.masks.isEmpty)
    }

    func testPasteCopiesOnlyChosenGroups() {
        var a = EditRecipe()
        a.light.contrast = 30
        a.color.saturation = -20
        a.geometry.quarterTurns = 1
        a.masks = [MaskLayer(name: "M", kind: .subject, autoMaskFile: "x.png")]
        var b = EditRecipe()
        b.paste(a, groups: [.light])
        XCTAssertEqual(b.light.contrast, 30)
        XCTAssertEqual(b.color.saturation, 0)
        b.paste(a, groups: [.masks])
        XCTAssertEqual(b.masks.count, 1)
        XCTAssertNil(b.masks[0].autoMaskFile, "computed masks are made again for the target photo")
        XCTAssertNotEqual(b.masks[0].id, a.masks[0].id)
        XCTAssertEqual(a.editedGroups, [.light, .color, .geometry, .masks])
        XCTAssertFalse(EditGroup.defaultSelection.contains(.geometry))
    }

    func testPresetKeepsExposureAndAddsWhiteBalance() throws {
        var base = EditRecipe()
        base.light.exposure = 0.7
        base.light.shadows = 25
        base.color.temperature = 10
        let honey = try XCTUnwrap(BuiltInPresets.all.first { $0.id == "kv.honey" })
        let out = honey.apply(to: base)
        XCTAssertEqual(out.light.exposure, 0.7)
        XCTAssertEqual(out.light.shadows, 25)
        XCTAssertEqual(out.color.temperature, 10 + honey.recipe.color.temperature)
        XCTAssertEqual(out.look.presetName, "Honey")
        XCTAssertEqual(Set(BuiltInPresets.all.map(\.id)).count, BuiltInPresets.all.count, "ids are unique")
        XCTAssertGreaterThanOrEqual(BuiltInPresets.all.count, 20)
    }

    func testSwitchingLooksDoesNotStackWhiteBalance() throws {
        var base = EditRecipe()
        base.color.temperature = 5
        let honey = try XCTUnwrap(BuiltInPresets.all.first { $0.id == "kv.honey" })
        let ember = try XCTUnwrap(BuiltInPresets.all.first { $0.id == "kv.ember" })
        let once = ember.apply(to: base)
        let twice = ember.apply(to: honey.apply(to: base))
        XCTAssertEqual(twice.color.temperature, once.color.temperature, accuracy: 1e-9)
        XCTAssertEqual(twice.color.temperature, 5 + ember.recipe.color.temperature, accuracy: 1e-9)
        let again = ember.apply(to: twice)
        XCTAssertEqual(again.color.temperature, once.color.temperature, accuracy: 1e-9)
    }

    func testHistoryUndoRedoAndBranching() {
        var p = Project(originalFileName: "original.jpg", displayName: "x", pixelWidth: 10, pixelHeight: 10, isRAW: false, cameraSummary: nil)
        var r = EditRecipe()
        r.light.exposure = 1
        p.commit(r, label: "Exposure")
        r.light.contrast = 20
        p.commit(r, label: "Contrast")
        XCTAssertEqual(p.history.count, 3)
        p.undo()
        XCTAssertEqual(p.recipe.light.contrast, 0)
        XCTAssertTrue(p.canRedo)
        r = p.recipe
        r.light.whites = 5
        p.commit(r, label: "Whites")
        XCTAssertFalse(p.canRedo, "a new change drops the undone branch")
        XCTAssertEqual(p.history.map(\.label), ["Original", "Exposure", "Whites"])
        p.commit(p.recipe, label: "No change")
        XCTAssertEqual(p.history.count, 3, "unchanged commits add nothing")
        for i in 0..<(Project.historyLimit + 10) {
            r.light.blacks = Double(i % 50)
            r.light.texture = Double(i)
            p.commit(r, label: "Step \(i)")
        }
        XCTAssertEqual(p.history.count, Project.historyLimit)
        XCTAssertEqual(p.history.first?.label, "Original")
    }

    func testRepairFixesABrokenIndex() {
        var p = Project(originalFileName: "o.jpg", displayName: "x", pixelWidth: 1, pixelHeight: 1, isRAW: false, cameraSummary: nil)
        p.historyIndex = 40
        p.recipe.light.exposure = 2
        p.repair()
        XCTAssertEqual(p.recipe, p.history[p.historyIndex].recipe)
    }
}

final class AnalysisTests: XCTestCase {
    private func pixels(_ w: Int, _ h: Int, _ color: (Int, Int, Int, Int, Int) -> (UInt8, UInt8, UInt8)) -> RGBAPixels {
        var d = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let (r, g, b) = color(x, y, w, h, 0)
            let i = (y * w + x) * 4
            d[i] = r; d[i + 1] = g; d[i + 2] = b
        } }
        return RGBAPixels(width: w, height: h, data: d)
    }

    func testHistogramCountsAndClipping() {
        let px = pixels(10, 10) { x, _, _, _, _ in x < 5 ? (255, 255, 255) : (0, 0, 0) }
        let h = Histogram(px)
        XCTAssertEqual(h.total, 100)
        XCTAssertEqual(h.clippedHighlights, 0.5, accuracy: 1e-9)
        XCTAssertEqual(h.clippedShadows, 0.5, accuracy: 1e-9)
        XCTAssertEqual(h.red[255], 50)
    }

    func testSkyIsFoundAtTheTopOnly() throws {
        // Blue sky over a dark green field.
        let px = pixels(64, 64) { _, y, _, _, _ in y < 28 ? (110, 160, 230) : (30, 70, 25) }
        let result = try XCTUnwrap(SkyDetector.mask(px))
        XCTAssertEqual(result.coverage, 28.0 / 64, accuracy: 0.03)
        XCTAssertGreaterThan(result.mask[5 * 64 + 10], 200)
        XCTAssertLessThan(result.mask[60 * 64 + 10], 30)
        XCTAssertNil(SkyDetector.mask(pixels(64, 64) { _, _, _, _, _ in (30, 70, 25) }), "no sky in a field")
    }

    func testRemoveSourceAvoidsTheEdgeAndFindsMatchingSurroundings() {
        // Left half grey, right half red; a spot in the grey half must take its source from grey.
        let px = pixels(200, 100) { x, _, _, _, _ in x < 100 ? (128, 128, 128) : (200, 30, 30) }
        let src = RetouchSearch.bestSource(in: px, center: NormPoint(0.3, 0.5), radius: 0.03)
        XCTAssertLessThan(src.x, 0.5)
        XCTAssertTrue((0...1).contains(src.y))
    }
}
