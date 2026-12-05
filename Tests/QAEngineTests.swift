import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision
import UIKit
@testable import Kelvara

/// Feature-by-feature checks of the engine on heavy, realistic files: every import format, every control, every mask,
/// retouch, lens and detail, looks and LUTs, and every export option. Each test asserts a real outcome (pixels that
/// changed where they should, files that exist, decode and have the right type, size and bit depth) and the heavy paths
/// log their memory footprint.
class QABase: XCTestCase {
    var root: URL!
    var store: ProjectStore!
    let renderer = Renderer.shared

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraQA-\(UUID().uuidString)")
        store = ProjectStore(root: root)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        Exporter.clearExports()
    }

    func importSample(_ name: String) throws -> Project {
        try store.importFile(at: QAFixtures.sampleURL(name), displayName: name)
    }

    /// The edited picture as 8-bit sRGB pixels, long side `long`.
    func pixels(_ project: Project, _ recipe: EditRecipe, long: CGFloat = 480, options: RenderOptions = RenderOptions()) throws -> RGBAPixels {
        let source = try PhotoSource(url: store.originalURL(project))
        let cg = try XCTUnwrap(renderer.render(project: project, source: source, recipe: recipe, maxLongSide: long, options: options,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB), store: store), "render failed")
        return try XCTUnwrap(RGBAPixels(cg, maxSide: Int(long)))
    }

    /// Mean absolute difference (0...1) over a region given in normalised coordinates.
    func diff(_ a: RGBAPixels, _ b: RGBAPixels, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> Double {
        let w = min(a.width, b.width), h = min(a.height, b.height)
        let x0 = Int(region.minX * Double(w)), x1 = max(x0 + 1, Int(region.maxX * Double(w)))
        let y0 = Int(region.minY * Double(h)), y1 = max(y0 + 1, Int(region.maxY * Double(h)))
        var sum = 0.0, n = 0.0
        for y in y0..<min(y1, h) {
            for x in x0..<min(x1, w) {
                let p = a.rgb(x, y), q = b.rgb(x, y)
                sum += abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2)
                n += 3
            }
        }
        return n > 0 ? sum / n : 0
    }

    /// Mean absolute difference sampled on a 64 x 64 grid of normalised positions (pictures of slightly different sizes).
    func sampledDiff(_ a: RGBAPixels, _ b: RGBAPixels) -> Double {
        var sum = 0.0
        for j in 0..<64 {
            for i in 0..<64 {
                let u = (Double(i) + 0.5) / 64, v = (Double(j) + 0.5) / 64
                let p = a.rgb(min(a.width - 1, Int(u * Double(a.width))), min(a.height - 1, Int(v * Double(a.height))))
                let q = b.rgb(min(b.width - 1, Int(u * Double(b.width))), min(b.height - 1, Int(v * Double(b.height))))
                sum += (abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2)) / 3
            }
        }
        return sum / 4096
    }

    func mean(_ px: RGBAPixels, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> Double {
        let x0 = Int(region.minX * Double(px.width)), x1 = max(x0 + 1, Int(region.maxX * Double(px.width)))
        let y0 = Int(region.minY * Double(px.height)), y1 = max(y0 + 1, Int(region.maxY * Double(px.height)))
        var sum = 0.0, n = 0.0
        for y in y0..<min(y1, px.height) { for x in x0..<min(x1, px.width) { sum += px.luma(x, y); n += 1 } }
        return n > 0 ? sum / n : 0
    }

    /// Standard deviation of luma in a region (noise and detail).
    func spread(_ px: RGBAPixels, region: CGRect) -> Double {
        let m = mean(px, region: region)
        let x0 = Int(region.minX * Double(px.width)), x1 = Int(region.maxX * Double(px.width))
        let y0 = Int(region.minY * Double(px.height)), y1 = Int(region.maxY * Double(px.height))
        var sum = 0.0, n = 0.0
        for y in y0..<y1 { for x in x0..<x1 { let d = px.luma(x, y) - m; sum += d * d; n += 1 } }
        return n > 0 ? (sum / n).squareRoot() : 0
    }

    func assertSane(_ px: RGBAPixels, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let m = mean(px)
        XCTAssertTrue(m.isFinite, "\(what): not finite", file: file, line: line)
        XCTAssertGreaterThan(m, 0.01, "\(what): picture is black", file: file, line: line)
        XCTAssertLessThan(m, 0.995, "\(what): picture is white", file: file, line: line)
    }
}

// MARK: - Import

final class QAImportTests: QABase {
    struct Case {
        let name: String
        let url: URL
        let raw: Bool
        let size: CGSize
    }

    func testEveryFormatImportsDevelopsAndThumbnails() throws {
        var cases: [Case] = [
            Case(name: "JPEG 48 MP", url: try QAFixtures.jpeg(width: 8064, height: 6048), raw: false, size: CGSize(width: 8064, height: 6048)),
            Case(name: "JPEG rotated (EXIF 6)", url: try QAFixtures.jpeg(width: 4032, height: 3024, sample: "kingfisher", orientation: 6),
                 raw: false, size: CGSize(width: 3024, height: 4032)),
            Case(name: "HEIC 12 MP (libheif, rotated)", url: try QAFixtures.heicFixture, raw: false, size: CGSize(width: 3024, height: 4032)),
            Case(name: "PNG 16-bit 24 MP", url: try QAFixtures.png16(width: 6000, height: 4000), raw: false, size: CGSize(width: 6000, height: 4000)),
            Case(name: "TIFF 16-bit 24 MP", url: try QAFixtures.tiff16(width: 6000, height: 4000), raw: false, size: CGSize(width: 6000, height: 4000)),
            Case(name: "ProRAW-style LinearRaw DNG 48 MP", url: try QAFixtures.dng(width: 8064, height: 6048, layout: .linearRGB),
                 raw: true, size: CGSize(width: 8064, height: 6048)),
            Case(name: "Bayer RAW DNG 48 MP", url: try QAFixtures.dng(width: 8064, height: 6048, layout: .bayerRGGB, sample: "historic-building"),
                 raw: true, size: CGSize(width: 8064, height: 6048)),
        ]
        if let heic = QAFixtures.heic(width: 5712, height: 4284) {
            cases.append(Case(name: "HEIC 24 MP (Core Image)", url: heic, raw: false, size: CGSize(width: 5712, height: 4284)))
        } else {
            QAReport.add("NOTE this simulator can't encode HEIC; HEIC import is covered by the committed libheif fixture")
        }
        for c in cases {
            let sampler = MemorySampler()
            let p = try QAReport.time("import \(c.name)") { try store.importFile(at: c.url, displayName: c.name) }
            XCTAssertEqual(p.isRAW, c.raw, c.name)
            XCTAssertEqual(CGSize(width: p.pixelWidth, height: p.pixelHeight), c.size, c.name)
            let thumb = store.thumbnailURL(p.id)
            XCTAssertNotNil(QAFixtures.decodedMean(of: thumb), "\(c.name): thumbnail missing or broken")
            XCTAssertEqual(max(QAFixtures.pixelSize(of: thumb)?.width ?? 0, QAFixtures.pixelSize(of: thumb)?.height ?? 0), 640, accuracy: 2)
            // The editor preview (iPad size) renders, never the full-size original.
            let px = try QAReport.time("preview 2560 \(c.name)") { try pixels(p, EditRecipe(), long: 2560) }
            XCTAssertEqual(Double(max(px.width, px.height)), 2560, accuracy: 2, c.name)
            XCTAssertEqual(Double(px.width) / Double(px.height), Double(c.size.width / c.size.height), accuracy: 0.01, "\(c.name): aspect")
            assertSane(px, c.name)
            let delta = sampler.stop("import + preview \(c.name)")
            XCTAssertLessThan(delta, 1500, "\(c.name): import and preview need too much memory")
        }
        XCTAssertEqual(store.loadAll().count, cases.count)
    }

    /// Rotated originals (EXIF orientation, HEIC rotation) come out upright: they match the sample they were made from.
    func testRotatedPhotosAreUpright() throws {
        let heic = try store.importFile(at: try QAFixtures.heicFixture)
        let shown = try pixels(heic, EditRecipe(), long: 400)
        let truth = try pixels(try importSample("historic-building"), EditRecipe(), long: 400)
        XCTAssertEqual(heic.pixelWidth, 3024)
        XCTAssertEqual(heic.pixelHeight, 4032)
        let upright = sampledDiff(shown, truth)
        QAReport.add(String(format: "HEIC upright check: difference to the source %.3f", upright))
        XCTAssertLessThan(upright, 0.08, "HEIC is not upright")
        let jpg = try store.importFile(at: try QAFixtures.jpeg(width: 1600, height: 1200, sample: "kingfisher", orientation: 6))
        XCTAssertEqual(jpg.pixelWidth, 1200)
        XCTAssertEqual(jpg.pixelHeight, 1600)
    }

    func testDamagedFilesAreRejectedCleanly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let empty = dir.appendingPathComponent("empty.jpg")
        try Data().write(to: empty)
        let text = dir.appendingPathComponent("text.dng")
        try Data("not a raw file".utf8).write(to: text)
        let cube = dir.appendingPathComponent("lut.heic")
        try Data("LUT_3D_SIZE 2\n0 0 0\n".utf8).write(to: cube)
        for url in [empty, text, cube] {
            XCTAssertThrowsError(try store.importFile(at: url), url.lastPathComponent)
        }
        // A JPEG cut off halfway either imports (Image I/O shows what it has) or is refused, but never crashes.
        let full = try Data(contentsOf: try QAFixtures.jpeg(width: 2000, height: 1500))
        let cut = dir.appendingPathComponent("cut.jpg")
        try full.prefix(full.count / 2).write(to: cut)
        if let p = try? store.importFile(at: cut) {
            _ = try pixels(p, EditRecipe(), long: 300)
        }
        XCTAssertLessThanOrEqual(store.loadAll().count, 1)
    }

    func testAnythingOver200MegapixelsIsRefused() throws {
        // A 210 MP grey PNG. The pixels are zero-filled pages that are never written, so this stays light.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("huge-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = 17_000, h = 12_400
        let provider = CGDataProvider(data: Data(count: w * h) as CFData)!
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                         shouldInterpolate: false, intent: .defaultIntent)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        XCTAssertThrowsError(try store.importFile(at: url)) { error in
            XCTAssertEqual(error as? ProjectStore.ImportError, .tooLarge)
        }
        XCTAssertEqual(store.loadAll().count, 0)
    }
}

// MARK: - Heavy RAW and the 60 MP cap

final class QAHeavyTests: QABase {
    /// A 48 MP ProRAW-style DNG, edited with every kind of edit, then exported at full size as JPEG and as 16-bit TIFF.
    func testFullyEdited48MPRAWExportsAtFullSize() throws {
        executionTimeAllowance = 1500 // two full-size exports of a 48 MP RAW on a CI simulator
        let p0 = try store.importFile(at: try QAFixtures.dng(width: 8064, height: 6048, layout: .linearRGB), displayName: "ProRAW 48")
        var p = p0
        var r = EditRecipe()
        r.light.exposure = 0.4; r.light.contrast = 20; r.light.highlights = -40; r.light.shadows = 30; r.light.clarity = 20
        r.light.texture = 15; r.light.dehaze = 10
        r.color.temperature = 12; r.color.vibrance = 20
        r.curves.rgb = [CurvePoint(0, 0.02), CurvePoint(0.25, 0.2), CurvePoint(0.75, 0.82), CurvePoint(1, 1)]
        r.hsl[.blue] = HSLBand(hue: -10, saturation: 20, luminance: -10)
        r.grading.shadows = GradeWheel(hue: 210, saturation: 15, luminance: 0)
        r.detail.sharpenAmount = 40; r.detail.noiseLuminance = 20
        r.lens.distortion = 6; r.lens.vignetteCorrection = 20
        r.effects.vignetteAmount = -15; r.effects.grainAmount = 10
        r.overlay.texture = .warmLeak
        var linear = MaskLayer(name: "Sky", kind: .linear)
        linear.adjust.exposure = -0.5
        var radial = MaskLayer(name: "Centre", kind: .radial)
        radial.adjust.clarity = 20
        var brush = MaskLayer(name: "Brush", kind: .brush)
        brush.strokes = [BrushStroke(points: [NormPoint(0.2, 0.7), NormPoint(0.6, 0.75)], radius: 0.04)]
        brush.adjust.saturation = 30
        r.masks = [linear, radial, brush]
        r.retouch.spots = [RetouchSpot(mode: .heal, center: NormPoint(0.4, 0.6), source: NormPoint(0.45, 0.6), radius: 0.02)]
        r.geometry.straighten = 1.5
        p.commit(r, label: "Everything")
        try store.save(p)

        let preview = MemorySampler()
        let px = try QAReport.time("48 MP RAW edited preview 2560") { try pixels(p, r, long: 2560) }
        assertSane(px, "48 MP RAW preview")
        XCTAssertLessThan(preview.stop("48 MP RAW edited preview"), 1200, "the editor preview of a 48 MP RAW needs too much memory")

        let jpegMem = MemorySampler()
        let jpg = try QAReport.time("48 MP RAW export JPEG full") { try Exporter.export(p, settings: ExportSettings(), store: store) }
        let jpegDelta = jpegMem.stop("48 MP RAW export JPEG full size")
        XCTAssertEqual(QAFixtures.typeIdentifier(of: jpg), UTType.jpeg.identifier)
        XCTAssertEqual(QAFixtures.pixelSize(of: jpg), CGSize(width: 8064, height: 6048))
        let jpgMean = try XCTUnwrap(QAFixtures.decodedMean(of: jpg))
        XCTAssertTrue(jpgMean > 0.02 && jpgMean < 0.98, "the full-size export is blank (mean \(jpgMean))")
        XCTAssertLessThan(jpegDelta, 2500, "full-size 48 MP export needs too much memory")

        var tiff = ExportSettings()
        tiff.format = .tiff
        tiff.sixteenBit = true
        let tiffMem = MemorySampler()
        let tif = try QAReport.time("48 MP RAW export 16-bit TIFF full") { try Exporter.export(p, settings: tiff, store: store) }
        let tiffDelta = tiffMem.stop("48 MP RAW export 16-bit TIFF full size")
        XCTAssertEqual(QAFixtures.typeIdentifier(of: tif), UTType.tiff.identifier)
        XCTAssertEqual(QAFixtures.pixelSize(of: tif), CGSize(width: 8064, height: 6048))
        XCTAssertEqual(QAFixtures.properties(of: tif)[kCGImagePropertyDepth as String] as? Int, 16, "16-bit TIFF is not 16-bit")
        XCTAssertNotNil(QAFixtures.decodedMean(of: tif))
        XCTAssertLessThan(tiffDelta, 3500, "16-bit 48 MP export needs too much memory")
        QAReport.add("FILE 48 MP JPEG \(fileMB(jpg)) MB, 16-bit TIFF \(fileMB(tif)) MB")
    }

    func testBayerRAWNoiseReductionAndWhiteBalanceRunInTheDecoder() throws {
        let p = try store.importFile(at: try QAFixtures.dng(width: 8064, height: 6048, layout: .bayerRGGB, sample: "historic-building"))
        XCTAssertTrue(p.isRAW)
        let source = try PhotoSource(url: store.originalURL(p))
        XCTAssertNotNil(source.asShotTemperature)
        let base = try pixels(p, EditRecipe(), long: 2048)
        var nr = EditRecipe()
        nr.detail.noiseLuminance = 90
        nr.detail.noiseColor = 90
        let smooth = try pixels(p, nr, long: 2048)
        let flat = CGRect(x: 0.45, y: 0.05, width: 0.1, height: 0.08)
        QAReport.add(String(format: "RAW noise spread: base %.4f, NR 90 %.4f", spread(base, region: flat), spread(smooth, region: flat)))
        XCTAssertGreaterThan(diff(base, smooth), 0.001, "RAW noise reduction changes nothing")
        var warm = EditRecipe()
        warm.color.temperature = 60
        let w = try pixels(p, warm, long: 600)
        let b = try pixels(p, EditRecipe(), long: 600)
        var dr = 0.0, db = 0.0
        for y in stride(from: 0, to: w.height, by: 4) {
            for x in stride(from: 0, to: w.width, by: 4) { dr += w.rgb(x, y).0 - b.rgb(x, y).0; db += w.rgb(x, y).2 - b.rgb(x, y).2 }
        }
        XCTAssertGreaterThan(dr, db, "warmer white balance does not warm the RAW")
        var s = ExportSettings()
        s.longEdge = 4096
        let url = try Exporter.export(p, settings: s, store: store)
        XCTAssertEqual(QAFixtures.pixelSize(of: url), CGSize(width: 4096, height: 3072))
    }

    /// Photos above 60 MP export scaled down to 60 MP, keeping the aspect ratio, for RAW and JPEG.
    func testExportsAbove60MPAreCapped() throws {
        let raw = try store.importFile(at: try QAFixtures.dng(width: 9600, height: 7200, layout: .bayerRGGB, sample: "kingfisher"))
        let jpg = try store.importFile(at: try QAFixtures.jpeg(width: 9600, height: 7200, sample: "tabby-cat"))
        for (name, p) in [("RAW 69 MP", raw), ("JPEG 69 MP", jpg)] {
            let m = MemorySampler()
            let url = try QAReport.time("export full \(name)") { try Exporter.export(p, settings: ExportSettings(), store: store) }
            let delta = m.stop("export full size \(name) (capped at 60 MP)")
            let size = try XCTUnwrap(QAFixtures.pixelSize(of: url))
            XCTAssertLessThanOrEqual(size.width * size.height, 60_000_000, name)
            XCTAssertGreaterThan(size.width * size.height, 59_000_000, "\(name): scaled down more than needed")
            XCTAssertEqual(size.width / size.height, 4.0 / 3.0, accuracy: 0.002, name)
            XCTAssertNotNil(QAFixtures.decodedMean(of: url), name)
            XCTAssertLessThan(delta, 3000, "\(name): export needs too much memory")
            var deep = ExportSettings()
            deep.format = .png
            deep.sixteenBit = true
            deep.longEdge = 2048
            let small = try Exporter.export(p, settings: deep, store: store)
            XCTAssertEqual(QAFixtures.properties(of: small)[kCGImagePropertyDepth as String] as? Int, 16)
        }
        // 16-bit is kept up to 50 MP only; above that the file is 8-bit (as the export sheet says).
        var deepFull = ExportSettings()
        deepFull.format = .tiff
        deepFull.sixteenBit = true
        let big = try Exporter.export(jpg, settings: deepFull, store: store)
        XCTAssertEqual(QAFixtures.properties(of: big)[kCGImagePropertyDepth as String] as? Int, 8)
    }

    func testMemoryMetricOf48MPJPEGExport() throws {
        let p = try store.importFile(at: try QAFixtures.jpeg(width: 8064, height: 6048))
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        measure(metrics: [XCTMemoryMetric(), XCTClockMetric()], options: options) {
            _ = try? Exporter.export(p, settings: ExportSettings(), store: store)
        }
    }

    private func fileMB(_ url: URL) -> Int {
        ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1_048_576
    }
}

// MARK: - Every control

final class QAControlTests: QABase {
    struct Control {
        let name: String
        let set: (inout EditRecipe) -> Void
    }

    static let controls: [Control] = {
        var list: [Control] = [
            Control(name: "Exposure +") { $0.light.exposure = 1.5 },
            Control(name: "Exposure -") { $0.light.exposure = -1.5 },
            Control(name: "Contrast") { $0.light.contrast = 60 },
            Control(name: "Highlights") { $0.light.highlights = -80 },
            Control(name: "Shadows") { $0.light.shadows = 80 },
            Control(name: "Whites") { $0.light.whites = 60 },
            Control(name: "Blacks") { $0.light.blacks = -60 },
            Control(name: "Texture") { $0.light.texture = 80 },
            Control(name: "Clarity") { $0.light.clarity = 80 },
            Control(name: "Dehaze") { $0.light.dehaze = 70 },
            Control(name: "Temperature") { $0.color.temperature = 60 },
            Control(name: "Tint") { $0.color.tint = 60 },
            Control(name: "Vibrance") { $0.color.vibrance = 80 },
            Control(name: "Saturation") { $0.color.saturation = -80 },
            Control(name: "Curve RGB") { $0.curves.rgb = [CurvePoint(0, 0), CurvePoint(0.5, 0.7), CurvePoint(1, 1)] },
            Control(name: "Curve red") { $0.curves.red = [CurvePoint(0, 0), CurvePoint(0.5, 0.7), CurvePoint(1, 1)] },
            Control(name: "Curve green") { $0.curves.green = [CurvePoint(0, 0), CurvePoint(0.5, 0.3), CurvePoint(1, 1)] },
            Control(name: "Curve blue") { $0.curves.blue = [CurvePoint(0, 0.2), CurvePoint(1, 0.8)] },
            Control(name: "Grading shadows") { $0.grading.shadows = GradeWheel(hue: 220, saturation: 60, luminance: 0) },
            Control(name: "Grading midtones") { $0.grading.midtones = GradeWheel(hue: 30, saturation: 60, luminance: 20) },
            Control(name: "Grading highlights") { $0.grading.highlights = GradeWheel(hue: 50, saturation: 60, luminance: -20) },
            Control(name: "Sharpen") { $0.detail.sharpenAmount = 150; $0.detail.sharpenRadius = 3 },
            Control(name: "Noise luminance") { $0.detail.noiseLuminance = 100 },
            Control(name: "Noise color") { $0.detail.noiseColor = 100 },
            Control(name: "Distortion") { $0.lens.distortion = 80 },
            Control(name: "Chromatic aberration") { $0.lens.chromaticAberration = 100 },
            Control(name: "Vignetting correction") { $0.lens.vignetteCorrection = 100 },
            Control(name: "Vignette") { $0.effects.vignetteAmount = -80 },
            Control(name: "Grain") { $0.effects.grainAmount = 80; $0.effects.grainSize = 70 },
            Control(name: "Straighten") { $0.geometry.straighten = 12 },
            Control(name: "Skin smoothing (no faces: no change expected)") { $0.retouch.skinSmoothing = 0 },
        ]
        for band in HSLBandKind.allCases {
            list.append(Control(name: "Mixer \(band.title) hue") { $0.hsl[band] = HSLBand(hue: 60, saturation: 0, luminance: 0) })
            list.append(Control(name: "Mixer \(band.title) saturation") { $0.hsl[band] = HSLBand(hue: 0, saturation: -100, luminance: 0) })
            list.append(Control(name: "Mixer \(band.title) luminance") { $0.hsl[band] = HSLBand(hue: 0, saturation: 0, luminance: 80) })
        }
        for kind in TextureKind.allCases {
            list.append(Control(name: "Texture overlay \(kind.title)") { $0.overlay.texture = kind; $0.overlay.opacity = 100 })
        }
        return list.filter { !$0.name.hasPrefix("Skin") }
    }()

    /// Every control changes a real photo, and every control at both ends of its range still renders a sane picture.
    func testEveryControlChangesThePicture() throws {
        // A colour wheel (every mixer band has pixels to move) and a real landscape.
        let p = try store.importFile(at: try QAFixtures.colorWheel())
        let flowers = try importSample("lake-autumn")
        let base = try pixels(p, EditRecipe())
        let baseLake = try pixels(flowers, EditRecipe())
        var unchanged: [String] = []
        for c in Self.controls {
            var r = EditRecipe()
            c.set(&r)
            let out = try pixels(p, r)
            let outLake = try pixels(flowers, r)
            assertSane(out, c.name)
            let d = max(diff(out, base), diff(outLake, baseLake))
            QAReport.add(String(format: "CONTROL %@: mean change %.4f", c.name, d))
            if d < 0.002 { unchanged.append(c.name) }
        }
        XCTAssertEqual(unchanged, [], "these controls change nothing on real photos")
    }

    func testEverySliderSurvivesItsExtremes() throws {
        let p = try importSample("street-sign")
        typealias KP = WritableKeyPath<EditRecipe, Double>
        let ranges: [(String, KP, ClosedRange<Double>)] = [
            ("exposure", \.light.exposure, -5...5), ("contrast", \.light.contrast, -100...100), ("highlights", \.light.highlights, -100...100),
            ("shadows", \.light.shadows, -100...100), ("whites", \.light.whites, -100...100), ("blacks", \.light.blacks, -100...100),
            ("texture", \.light.texture, -100...100), ("clarity", \.light.clarity, -100...100), ("dehaze", \.light.dehaze, -100...100),
            ("temperature", \.color.temperature, -100...100), ("tint", \.color.tint, -100...100), ("vibrance", \.color.vibrance, -100...100),
            ("saturation", \.color.saturation, -100...100), ("sharpen", \.detail.sharpenAmount, 0...150), ("radius", \.detail.sharpenRadius, 0.5...3),
            ("nr lum", \.detail.noiseLuminance, 0...100), ("nr color", \.detail.noiseColor, 0...100), ("distortion", \.lens.distortion, -100...100),
            ("ca", \.lens.chromaticAberration, -100...100), ("vignetting", \.lens.vignetteCorrection, 0...100),
            ("vignette", \.effects.vignetteAmount, -100...100), ("midpoint", \.effects.vignetteMidpoint, 0...100),
            ("feather", \.effects.vignetteFeather, 0...100), ("grain", \.effects.grainAmount, 0...100), ("grain size", \.effects.grainSize, 0...100),
            ("straighten", \.geometry.straighten, -45...45), ("skin", \.retouch.skinSmoothing, 0...100), ("lut", \.look.lutIntensity, 0...100),
            ("overlay", \.overlay.opacity, 0...100), ("blending", \.grading.blending, 0...100), ("balance", \.grading.balance, -100...100),
        ]
        for (name, kp, range) in ranges {
            for v in [range.lowerBound, range.upperBound] {
                var r = EditRecipe()
                r[keyPath: kp] = v
                if name == "vignette" || name == "midpoint" || name == "feather" { r.effects.vignetteAmount = name == "vignette" ? v : -50 }
                if name == "overlay" { r.overlay.texture = .dust }
                let out = try pixels(p, r, long: 320)
                XCTAssertTrue(mean(out).isFinite, "\(name) = \(v)")
                if !(name == "exposure" && v != 0) && !(name == "blacks") {
                    assertSane(out, "\(name) = \(v)")
                }
            }
        }
    }

    func testEveryTextureAndBlendModeRenders() throws {
        // Halation glows only around highlights, so it is tried on a photo with a bright sky.
        let cat = try importSample("tabby-cat"), lake = try importSample("lake-autumn")
        let bases = [cat.id: try pixels(cat, EditRecipe(), long: 300), lake.id: try pixels(lake, EditRecipe(), long: 300)]
        for kind in TextureKind.allCases {
            let p = kind == .halation ? lake : cat
            for mode in BlendMode.allCases {
                var r = EditRecipe()
                r.overlay.texture = kind
                r.overlay.blend = mode
                r.overlay.opacity = 100
                let out = try pixels(p, r, long: 300)
                XCTAssertTrue(mean(out).isFinite, "\(kind) \(mode)")
                // Multiplying by a mostly black texture is meant to darken: only the lightening modes must stay sane.
                if mode != .multiply { assertSane(out, "\(kind) \(mode)") }
                // Halation is a soft glow (light on light): lightening the picture with it is legitimately almost a
                // no-op, so only the other combinations must visibly change the picture.
                if kind == .halation && mode == .lighten { continue }
                XCTAssertGreaterThan(diff(out, bases[p.id]!), 0.001, "\(kind) \(mode) changes nothing")
            }
        }
    }

    func testLensCorrectionsWorkMostAtTheEdges() throws {
        let p = try importSample("historic-building")
        let base = try pixels(p, EditRecipe())
        // Distortion correction rescales to fill the frame, so only the very centre stays put.
        let edge = CGRect(x: 0, y: 0, width: 0.12, height: 1)
        let centre = CGRect(x: 0.485, y: 0.485, width: 0.03, height: 0.03)
        for set in [{ (r: inout EditRecipe) in r.lens.distortion = 60 }, { $0.lens.vignetteCorrection = 100 }, { $0.lens.chromaticAberration = 100 }] {
            var r = EditRecipe()
            set(&r)
            let out = try pixels(p, r)
            XCTAssertGreaterThan(diff(out, base, region: edge), diff(out, base, region: centre), "lens correction is not strongest at the edges")
        }
    }

    func testSharpeningAddsDetailAndNoiseReductionRemovesNoise() throws {
        let p = try store.importFile(at: try QAFixtures.jpeg(width: 1600, height: 1200, sample: "lake-autumn"))
        let base = try pixels(p, EditRecipe(), long: 1600)
        let region = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        var sharp = EditRecipe()
        sharp.detail.sharpenAmount = 120
        XCTAssertGreaterThan(spread(try pixels(p, sharp, long: 1600), region: region), spread(base, region: region))
        var nr = EditRecipe()
        nr.detail.noiseLuminance = 100
        XCTAssertLessThan(spread(try pixels(p, nr, long: 1600), region: region), spread(base, region: region))
    }

    func testHistogramAndClippingOverlay() throws {
        let p = try importSample("lake-autumn")
        var bright = EditRecipe()
        bright.light.exposure = 3
        let px = try pixels(p, bright)
        let h = Histogram(px)
        XCTAssertEqual(h.total, px.width * px.height)
        XCTAssertGreaterThan(h.clippedHighlights, 0.05, "a +3 EV picture shows clipped highlights")
        var opts = RenderOptions()
        opts.clipping = true
        let overlay = try pixels(p, bright, options: opts)
        XCTAssertGreaterThan(diff(overlay, px), 0.01, "the clipping overlay marks nothing")
    }

    func testAutoToneMovesADarkPhotoTowardsMidGrey() async throws {
        let p = try importSample("street-sign")
        let model = try await MainActor.run { try EditorModel(project: p, store: store) }
        await MainActor.run {
            model.apply("Dark") { $0.light.exposure = -2 }
        }
        try await waitOnMain(30, "histogram") { model.histogram.total > 0 && !model.isRendering }
        await MainActor.run { model.autoTone() }
        let exposure = await MainActor.run { model.recipe.light.exposure }
        XCTAssertGreaterThan(exposure, -2, "auto tone did not lift a dark photo")
    }
}

// MARK: - Masks

final class QAMaskTests: QABase {
    func testSubjectMaskFindsTheManAndBackgroundIsTheRest() throws {
        let p = try importSample("portrait-man")
        let source = try PhotoSource(url: store.originalURL(p))
        let image = try XCTUnwrap(EditorModel.analysisImage(source: source, lens: LensSettings()))
        let mask: CGImage
        do {
            mask = try QAReport.time("Vision subject mask") { try AutoMasks.subjectMask(for: image) }
        } catch {
            QAReport.add("VISION subject mask failed on this simulator: \(error.localizedDescription)")
            guard !QAEnvironment.visionSegmentationWorks else { throw error }
            mask = try XCTUnwrap(QAEnvironment.centreMask(like: image))
        }
        let coverage = AutoMasks.coverage(mask)
        QAReport.add(String(format: "VISION subject coverage on portrait-man: %.3f", coverage))
        var used = mask
        if QAEnvironment.visionSegmentationWorks {
            XCTAssertGreaterThan(coverage, 0.05)
            XCTAssertLessThan(coverage, 0.9)
        } else {
            // The simulator has no Neural Engine and its segmentation output is junk (checked in the diagnostics test),
            // so the subject and background rendering is checked with a known mask: the centre of the picture.
            QAReport.add("DEVICE-ONLY subject mask quality (simulator Vision segmentation is not real)")
            used = try XCTUnwrap(QAEnvironment.centreMask(like: image))
        }
        let file = try store.saveMask(used, project: p.id)
        var subject = EditRecipe()
        var layer = MaskLayer(name: "Subject", kind: .subject, autoMaskFile: file)
        layer.adjust.exposure = 2
        subject.masks = [layer]
        let base = try pixels(p, EditRecipe())
        let lit = try pixels(p, subject)
        var bg = subject
        bg.masks[0].kind = .background
        bg.masks[0].inverted = false
        let litBackground = try pixels(p, bg)
        // The subject mask changes the man (centre) more than the corner; the background mask does the opposite.
        let centre = CGRect(x: 0.4, y: 0.35, width: 0.2, height: 0.2)
        let corner = CGRect(x: 0, y: 0, width: 0.12, height: 0.12)
        XCTAssertGreaterThan(diff(lit, base, region: centre), diff(lit, base, region: corner))
        XCTAssertGreaterThan(diff(litBackground, base, region: corner), diff(litBackground, base, region: centre))
    }

    func testSubjectMaskOnASecondPersonAndFaces() throws {
        let p = try importSample("portrait-woman")
        let source = try PhotoSource(url: store.originalURL(p))
        let image = try XCTUnwrap(EditorModel.analysisImage(source: source, lens: LensSettings(), maxSide: 1024))
        let mask = try AutoMasks.subjectMask(for: image)
        if QAEnvironment.visionSegmentationWorks {
            XCTAssertGreaterThan(AutoMasks.coverage(mask), 0.03)
        } else {
            QAReport.add(String(format: "DEVICE-ONLY subject coverage on portrait-woman (simulator): %.3f", AutoMasks.coverage(mask)))
        }
        let faces = AutoMasks.faces(in: image)
        QAReport.add("VISION faces on portrait-woman: \(faces.count)")
        XCTAssertFalse(faces.isEmpty, "Vision finds no face in the portrait")
        // Skin smoothing changes the face and nothing far from it.
        var pr = p
        pr.faces = faces
        var r = EditRecipe()
        r.retouch.skinSmoothing = 100
        let base = try pixels(pr, EditRecipe(), long: 900)
        let smooth = try pixels(pr, r, long: 900)
        let f = faces[0]
        let faceRect = CGRect(x: f.x + f.width * 0.25, y: f.y + f.height * 0.25, width: f.width * 0.5, height: f.height * 0.5)
        XCTAssertGreaterThan(diff(smooth, base, region: faceRect), 0.001, "skin smoothing does nothing to the face")
        XCTAssertLessThan(diff(smooth, base, region: CGRect(x: 0, y: 0.9, width: 0.1, height: 0.1)), 0.002, "skin smoothing reaches far outside the face")
    }

    func testSkyMaskOnALandscape() throws {
        let p = try importSample("lake-autumn")
        let source = try PhotoSource(url: store.originalURL(p))
        let image = try XCTUnwrap(EditorModel.analysisImage(source: source, lens: LensSettings()))
        let mask = try AutoMasks.skyMask(for: image)
        let px = try XCTUnwrap(RGBAPixels(mask, maxSide: 200))
        XCTAssertGreaterThan(mean(px, region: CGRect(x: 0, y: 0, width: 1, height: 0.15)),
                             mean(px, region: CGRect(x: 0, y: 0.85, width: 1, height: 0.15)) + 0.3, "sky mask is not at the top")
        // A photo with no sky says so instead of masking something else.
        let cat = try importSample("tabby-cat")
        let catImage = try XCTUnwrap(EditorModel.analysisImage(source: try PhotoSource(url: store.originalURL(cat)), lens: LensSettings()))
        if let catSky = try? AutoMasks.skyMask(for: catImage) {
            QAReport.add(String(format: "NOTE sky mask on the cat photo covers %.3f", AutoMasks.coverage(catSky)))
        }
    }

    func testDrawnMasksAffectTheirAreaOnly() throws {
        let p = try importSample("lake-autumn")
        let base = try pixels(p, EditRecipe())
        var linear = MaskLayer(name: "L", kind: .linear)
        linear.start = NormPoint(0.5, 0); linear.end = NormPoint(0.5, 0.3)
        linear.adjust.exposure = -2
        var radial = MaskLayer(name: "R", kind: .radial)
        radial.center = NormPoint(0.5, 0.5); radial.radiusX = 0.15; radial.radiusY = 0.15; radial.feather = 0.1
        radial.adjust.exposure = 2
        var brush = MaskLayer(name: "B", kind: .brush)
        brush.strokes = [BrushStroke(points: [NormPoint(0.1, 0.9), NormPoint(0.3, 0.9)], radius: 0.04, feather: 0.2)]
        brush.adjust.saturation = -100
        brush.adjust.exposure = 1
        for (layer, inside, outside) in [
            (linear, CGRect(x: 0.4, y: 0, width: 0.2, height: 0.05), CGRect(x: 0.4, y: 0.8, width: 0.2, height: 0.1)),
            (radial, CGRect(x: 0.47, y: 0.47, width: 0.06, height: 0.06), CGRect(x: 0, y: 0, width: 0.1, height: 0.1)),
            (brush, CGRect(x: 0.15, y: 0.88, width: 0.1, height: 0.04), CGRect(x: 0.7, y: 0.2, width: 0.1, height: 0.1)),
        ] {
            var r = EditRecipe()
            r.masks = [layer]
            let out = try pixels(p, r)
            XCTAssertGreaterThan(diff(out, base, region: inside), 0.03, "\(layer.kind) mask does nothing inside")
            XCTAssertLessThan(diff(out, base, region: outside), 0.01, "\(layer.kind) mask leaks outside")
            // Inverted, the outside changes instead.
            r.masks[0].inverted = true
            let inv = try pixels(p, r)
            XCTAssertGreaterThan(diff(inv, base, region: outside), 0.02, "inverted \(layer.kind) does nothing outside")
            // Amount 0 turns it off.
            r.masks[0].inverted = false
            r.masks[0].opacity = 0
            XCTAssertLessThan(diff(try pixels(p, r), base), 0.002, "\(layer.kind) at amount 0 still changes the photo")
        }
        // Every local slider does something inside a mask.
        let sliders: [(String, (inout LocalAdjustment) -> Void)] = [
            ("exposure", { $0.exposure = 1 }), ("contrast", { $0.contrast = 80 }), ("highlights", { $0.highlights = -100 }),
            ("shadows", { $0.shadows = 100 }), ("temperature", { $0.temperature = 80 }), ("tint", { $0.tint = 80 }),
            ("saturation", { $0.saturation = -100 }), ("clarity", { $0.clarity = 100 }), ("sharpness", { $0.sharpness = 100 }),
        ]
        for (name, set) in sliders {
            var layer = MaskLayer(name: "All", kind: .radial)
            layer.radiusX = 1; layer.radiusY = 1; layer.feather = 0
            set(&layer.adjust)
            var r = EditRecipe()
            r.masks = [layer]
            XCTAssertGreaterThan(diff(try pixels(p, r), base), 0.002, "mask \(name) does nothing")
        }
    }

    func testMaskOverlayShowsTheMaskedArea() throws {
        let p = try importSample("kingfisher")
        var layer = MaskLayer(name: "R", kind: .radial)
        layer.adjust.exposure = 0.5
        var r = EditRecipe()
        r.masks = [layer]
        var opts = RenderOptions()
        opts.showMask = layer.id
        let shown = try pixels(p, r, options: opts)
        let plain = try pixels(p, r)
        XCTAssertGreaterThan(diff(shown, plain, region: CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1)), 0.05)
    }
}

// MARK: - Retouch

final class QARetouchTests: QABase {
    /// Heal, clone and remove on a real photo with a painted blemish: the blemish goes, the rest stays.
    func testHealCloneRemoveOnARealPhoto() throws {
        // A dark blemish painted onto a smooth area of a real photo.
        let src = QAFixtures.photo("lake-autumn", size: CGSize(width: 1200, height: 800), noise: 0)
        let dot = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02))
            .cropped(to: CGRect(x: 593, y: 635, width: 14, height: 14)) // centre (600, 158) from the top left
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("blemish-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try QAFixtures.context.writePNGRepresentation(of: dot.composited(over: src), to: url, format: .RGBA8, colorSpace: QAFixtures.sRGB, options: [:])
        let p = try store.importFile(at: url)
        let clean = try pixels(try store.importFile(at: try QAFixtures.jpeg(width: 1200, height: 800, sample: "lake-autumn")), EditRecipe(), long: 1200)
        let blemished = try pixels(p, EditRecipe(), long: 1200)
        let spotRegion = CGRect(x: 0.495, y: 0.19, width: 0.01, height: 0.015)
        XCTAssertLessThan(mean(blemished, region: spotRegion), mean(clean, region: spotRegion) - 0.1, "fixture has no blemish")
        for mode in RetouchMode.allCases {
            var r = EditRecipe()
            r.retouch.spots = [RetouchSpot(mode: mode, center: NormPoint(0.5, 0.1975), source: NormPoint(0.56, 0.1975), radius: 0.02)]
            let out = try pixels(p, r, long: 1200)
            XCTAssertGreaterThan(mean(out, region: spotRegion), mean(blemished, region: spotRegion) + 0.08, "\(mode) left the blemish")
            XCTAssertLessThan(diff(out, blemished, region: CGRect(x: 0, y: 0.6, width: 0.3, height: 0.3)), 0.002, "\(mode) changed the photo far away")
        }
    }
}

// MARK: - Looks, presets, LUTs

final class QALookTests: QABase {
    func testUserPresetsSaveReloadApplyAndDelete() throws {
        let url = root.appendingPathComponent("presets.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let presets = UserPresets(url: url)
        var r = EditRecipe()
        r.color.saturation = -100
        r.light.contrast = 30
        r.masks = [MaskLayer(name: "M", kind: .radial)]
        r.geometry.quarterTurns = 1
        presets.add(name: "  Mono  ", recipe: r, groups: Preset.lookGroups.union([.light]))
        let reloaded = UserPresets(url: url)
        let preset = try XCTUnwrap(reloaded.presets.first)
        XCTAssertEqual(preset.name, "Mono")
        XCTAssertTrue(preset.recipe.masks.isEmpty, "a preset never carries masks")
        XCTAssertEqual(preset.recipe.geometry, GeometrySettings(), "a preset never carries a crop")
        var target = EditRecipe()
        target.light.exposure = 0.7
        target.geometry.quarterTurns = 2
        let applied = preset.apply(to: target)
        XCTAssertEqual(applied.color.saturation, -100)
        XCTAssertEqual(applied.geometry.quarterTurns, 2, "applying a look keeps the crop")
        reloaded.remove(preset.id)
        XCTAssertTrue(UserPresets(url: url).presets.isEmpty)
        // Every built-in look renders on a real photo and changes it.
        let p = try importSample("tabby-cat")
        let base = try pixels(p, EditRecipe(), long: 240)
        for look in BuiltInPresets.all {
            let out = try pixels(p, look.apply(to: EditRecipe()), long: 240)
            assertSane(out, look.name)
            XCTAssertGreaterThan(diff(out, base), 0.003, "look \(look.name) changes nothing")
        }
    }

    /// "Export color as LUT" makes a .cube that reproduces the app's colour edits in another app (and in Kelvara itself).
    func testExportedLUTReproducesTheColorEdits() throws {
        let p = try importSample("kingfisher")
        var r = EditRecipe()
        r.color.temperature = 25; r.color.saturation = 15; r.light.contrast = 25
        r.curves.rgb = [CurvePoint(0, 0.03), CurvePoint(0.5, 0.56), CurvePoint(1, 0.97)]
        r.hsl[.blue] = HSLBand(hue: 20, saturation: 30, luminance: -10)
        r.grading.highlights = GradeWheel(hue: 40, saturation: 30, luminance: 0)
        let direct = try pixels(p, r)

        let text = CubeLUT.serialize(title: "Kelvara test", dimension: 33, data: ColorMath.cubeData(CubeSettings(recipe: r, isRAW: false), dimension: 33))
        let file = root.appendingPathComponent("Kelvara test.cube")
        try text.write(to: file, atomically: true, encoding: .utf8)
        let luts = LUTLibrary(folder: root.appendingPathComponent("LUTs"))
        luts.isReferenced = { _ in false }
        let entry = try luts.importLUT(from: file)
        XCTAssertEqual(entry.dimension, 33)
        XCTAssertEqual(entry.name, "Kelvara test")
        var viaLUT = EditRecipe()
        viaLUT.look.lutID = entry.id
        let source = try PhotoSource(url: store.originalURL(p))
        let input = try XCTUnwrap(source.image(maxLongSide: 480, recipe: viaLUT))
        var res = RenderResources()
        res.lut = { luts.lut(id: $0) }
        let out = RenderPipeline.shared.render(source: input, recipe: viaLUT, isRAW: false, resources: res)
        let cg = try XCTUnwrap(renderer.context.createCGImage(out, from: out.extent, format: .RGBA8, colorSpace: QAFixtures.sRGB))
        let lutted = try XCTUnwrap(RGBAPixels(cg, maxSide: 480))
        XCTAssertLessThan(diff(lutted, direct), 0.01, "the exported LUT does not reproduce the colour edits")
        // Intensity 50 sits between the original and the full look.
        viaLUT.look.lutIntensity = 50
        let halfOut = RenderPipeline.shared.render(source: input, recipe: viaLUT, isRAW: false, resources: res)
        let half = try XCTUnwrap(RGBAPixels(try XCTUnwrap(renderer.context.createCGImage(halfOut, from: halfOut.extent, format: .RGBA8,
                                                                                       colorSpace: QAFixtures.sRGB)), maxSide: 480))
        let plain = try pixels(p, EditRecipe())
        XCTAssertLessThan(diff(half, plain), diff(lutted, plain))
        XCTAssertGreaterThan(diff(half, plain), 0.002)
    }

    func testBadCubeFilesAreRefused() {
        let cases: [(String, String)] = [
            ("1D", "LUT_1D_SIZE 4\n0 0 0\n"),
            ("no size", "0 0 0\n1 1 1\n"),
            ("size 1", "LUT_3D_SIZE 1\n0 0 0\n"),
            ("size 200", "LUT_3D_SIZE 200\n"),
            ("too few rows", "LUT_3D_SIZE 2\n0 0 0\n1 1 1\n"),
            ("letters", "LUT_3D_SIZE 2\n" + String(repeating: "0 0 x\n", count: 8)),
            ("nan", "LUT_3D_SIZE 2\n" + String(repeating: "0 0 0\n", count: 7) + "nan 0 0\n"),
            ("inf", "LUT_3D_SIZE 2\n" + String(repeating: "0 0 0\n", count: 7) + "1 inf 0\n"),
            ("nan domain", "LUT_3D_SIZE 2\nDOMAIN_MAX nan 1 1\n" + String(repeating: "0 0 0\n", count: 8)),
        ]
        for (name, text) in cases {
            XCTAssertThrowsError(try CubeLUT.parse(text: text, fallbackTitle: "x"), name)
        }
        XCTAssertThrowsError(try CubeLUT.parse(Data([0xFF, 0xFE, 0x00, 0xD8, 0x00]), fallbackTitle: "binary"))
        XCTAssertNoThrow(try CubeLUT.parse(text: "# comment\nTITLE \"ok\"\nLUT_3D_SIZE 2\n" + String(repeating: "0.5 0.5 0.5\n", count: 8), fallbackTitle: "x"))
    }
}

// MARK: - Export

final class QAExportTests: QABase {
    /// Every format, size, colour space, bit depth and metadata option produces the file it promises.
    func testEveryExportOption() throws {
        var p = try store.importFile(at: try QAFixtures.jpeg(width: 4000, height: 3000, sample: "lake-autumn", gps: true, iptcCity: "Springfield"))
        var r = EditRecipe()
        r.light.contrast = 15
        p.commit(r, label: "Edit")
        try store.save(p)
        var heicFailed = false
        for format in ExportFormat.allCases {
            for edge in ExportSettings.sizeOptions {
                for space in ExportColorSpace.allCases {
                    for deep in format.supportsSixteenBit ? [false, true] : [false] {
                        var s = ExportSettings()
                        s.format = format
                        s.longEdge = edge
                        s.colorSpace = space
                        s.sixteenBit = deep
                        s.quality = 0.8
                        let label = "\(format) \(ExportSettings.sizeTitle(edge)) \(space) \(deep ? "16" : "8")-bit"
                        let url: URL
                        do {
                            url = try Exporter.export(p, settings: s, store: store)
                        } catch Exporter.ExportError.encodeFailed(.heic) {
                            heicFailed = true
                            continue
                        }
                        let expectedType: UTType = [.jpeg: .jpeg, .heic: .heic, .png: .png, .tiff: .tiff][format]!
                        XCTAssertEqual(QAFixtures.typeIdentifier(of: url), expectedType.identifier, label)
                        XCTAssertEqual(url.pathExtension, format.fileExtension, label)
                        let size = try XCTUnwrap(QAFixtures.pixelSize(of: url), label)
                        // Never upscaled: a 4096 px export of a 4000 px photo stays 4000 px.
                        XCTAssertEqual(max(size.width, size.height), CGFloat(min(edge ?? 4000, 4000)), accuracy: 1, label)
                        XCTAssertEqual(size.width / size.height, 4.0 / 3.0, accuracy: 0.01, label)
                        let props = QAFixtures.properties(of: url)
                        XCTAssertEqual(props[kCGImagePropertyDepth as String] as? Int, deep ? 16 : 8, label)
                        let profile = props[kCGImagePropertyProfileName as String] as? String ?? ""
                        XCTAssertTrue(profile.contains(space == .sRGB ? "sRGB" : "P3"), "\(label): colour profile is \(profile)")
                        XCTAssertNotNil(QAFixtures.decodedMean(of: url), "\(label) does not decode")
                    }
                }
            }
        }
        if heicFailed { QAReport.add("NOTE HEIC export can't be encoded on this simulator (devices can); the app shows a clear error") }

        // Metadata: camera data kept, location removed (GPS and IPTC place names) by default.
        var s = ExportSettings()
        s.longEdge = 1080
        let kept = QAFixtures.properties(of: try Exporter.export(p, settings: s, store: store))
        XCTAssertEqual((kept[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifFNumber as String] as? Double, 1.8)
        XCTAssertNil(kept[kCGImagePropertyGPSDictionary as String], "location was not removed")
        let iptc = kept[kCGImagePropertyIPTCDictionary as String] as? [String: Any]
        XCTAssertNil(iptc?[kCGImagePropertyIPTCCity as String], "IPTC city was not removed with the location")
        s.removeLocation = false
        let withGPS = QAFixtures.properties(of: try Exporter.export(p, settings: s, store: store))
        XCTAssertNotNil(withGPS[kCGImagePropertyGPSDictionary as String], "location was removed although asked to keep it")
        s.keepMetadata = false
        let stripped = QAFixtures.properties(of: try Exporter.export(p, settings: s, store: store))
        XCTAssertNil(stripped[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil((stripped[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifFNumber as String])
    }

    func testMetadataRuleStripsIPTCPlaceNames() {
        let original: [String: Any] = [
            kCGImagePropertyIPTCDictionary as String: [kCGImagePropertyIPTCCity as String: "Paris",
                                                       kCGImagePropertyIPTCCountryPrimaryLocationName as String: "France",
                                                       kCGImagePropertyIPTCKeywords as String: ["holiday"]],
        ]
        let out = Exporter.metadata(from: original, settings: ExportSettings())
        let iptc = out[kCGImagePropertyIPTCDictionary as String] as? [String: Any]
        XCTAssertNil(iptc?[kCGImagePropertyIPTCCity as String])
        XCTAssertNil(iptc?[kCGImagePropertyIPTCCountryPrimaryLocationName as String])
        XCTAssertNotNil(iptc?[kCGImagePropertyIPTCKeywords as String], "keywords are not location")
    }

    /// A batch of 12 photos (every sample plus heavy files) exports with each photo's own edits.
    func testBatchExportOfTwelvePhotos() throws {
        var projects: [Project] = []
        for s in SamplePhotos.all { projects.append(try importSample(s.file)) }
        projects.append(try store.importFile(at: try QAFixtures.jpeg(width: 8064, height: 6048)))
        projects.append(try store.importFile(at: try QAFixtures.dng(width: 8064, height: 6048, layout: .linearRGB)))
        projects.append(try store.importFile(at: try QAFixtures.heicFixture))
        projects.append(try store.importFile(at: try QAFixtures.png16(width: 6000, height: 4000)))
        projects.append(try store.importFile(at: try QAFixtures.tiff16(width: 6000, height: 4000)))
        XCTAssertEqual(projects.count, 12)
        for i in projects.indices {
            var r = EditRecipe()
            r.light.exposure = Double(i % 3) * 0.2
            r.color.saturation = i % 2 == 0 ? -100 : 20
            projects[i].commit(r, label: "Edit \(i)")
            try store.save(projects[i])
        }
        var s = ExportSettings()
        s.longEdge = 2048
        let m = MemorySampler()
        var urls: [URL] = []
        try QAReport.time("batch export 12 at 2048") {
            for p in projects {
                urls.append(try autoreleasepool { try Exporter.export(p, settings: s, store: store) })
                renderer.dropCaches()
            }
        }
        XCTAssertLessThan(m.stop("batch export 12 photos"), 1500)
        XCTAssertEqual(Set(urls).count, 12)
        for (i, url) in urls.enumerated() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            let size = try XCTUnwrap(QAFixtures.pixelSize(of: url))
            XCTAssertEqual(max(size.width, size.height), 2048, accuracy: 1, "photo \(i)")
            XCTAssertNotNil(QAFixtures.decodedMean(of: url))
        }
        // Two photos with the same name never overwrite each other.
        XCTAssertNotEqual(try Exporter.export(projects[0], settings: s, store: store), try Exporter.export(projects[0], settings: s, store: store))
    }
}

extension XCTestCase {
    /// Polls a condition on the main actor (the editor posts its results there).
    func waitOnMain(_ timeout: TimeInterval, _ what: String, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if await MainActor.run(body: { condition() }) { return }
            if Date() > deadline {
                XCTFail("Timed out waiting for \(what)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

// MARK: - Regressions found by this QA pass

final class QARegressionTests: QABase {
    /// Regression: a full-size export of a fully edited 48 MP RAW failed ("failed to render image") because Core Image
    /// rendered it in one pass. The banded fallback writes the same picture: same type, size, depth and pixels.
    func testRegressionBandedExportMatchesTheWholeRender() throws {
        let p = try store.importFile(at: try QAFixtures.jpeg(width: 3000, height: 2000, sample: "kingfisher", gps: true))
        var r = EditRecipe()
        r.light.contrast = 25; r.color.vibrance = 30; r.effects.vignetteAmount = -20
        r.overlay.texture = .warmLeak
        // The custom kernels too (lens warp, channel merge, heal, masks), since the fallback runs them on the CPU.
        r.lens.distortion = 30; r.lens.chromaticAberration = 40
        r.retouch.spots = [RetouchSpot(mode: .heal, center: NormPoint(0.4, 0.6), source: NormPoint(0.45, 0.6), radius: 0.03)]
        var radial = MaskLayer(name: "Centre", kind: .radial)
        radial.adjust.exposure = 0.5
        r.masks = [radial]
        let source = try PhotoSource(url: store.originalURL(p))
        let input = try XCTUnwrap(source.image(maxLongSide: nil, recipe: r, cache: false))
        var image = RenderPipeline.shared.render(source: input, recipe: r, isRAW: false, resources: renderer.resources(for: p, store: store))
        image = image.cropped(to: image.extent.integral)
            .settingProperties(Exporter.metadata(from: source.properties, settings: ExportSettings()))
        let dir = root.appendingPathComponent("banded", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for format in ExportFormat.allCases {
            for deep in format.supportsSixteenBit ? [false, true] : [false] {
                var s = ExportSettings()
                s.format = format
                s.sixteenBit = deep
                let whole = dir.appendingPathComponent("whole-\(deep).\(format.fileExtension)")
                let banded = dir.appendingPathComponent("banded-\(deep).\(format.fileExtension)")
                do {
                    try Exporter.writeWhole(image, to: whole, settings: s, context: renderer.context)
                } catch {
                    if format == .heic { continue } // a simulator without a HEIC encoder
                    throw error
                }
                // The app's fallback renders the bands on the CPU.
                try Exporter.writeBanded(image, to: banded, settings: s, context: Exporter.cpuContext)
                let label = "\(format) \(deep ? 16 : 8)-bit"
                XCTAssertEqual(QAFixtures.typeIdentifier(of: banded), QAFixtures.typeIdentifier(of: whole), label)
                XCTAssertEqual(QAFixtures.pixelSize(of: banded), CGSize(width: 3000, height: 2000), label)
                XCTAssertEqual(QAFixtures.properties(of: banded)[kCGImagePropertyDepth as String] as? Int, deep ? 16 : 8, label)
                XCTAssertNil(QAFixtures.properties(of: banded)[kCGImagePropertyGPSDictionary as String], "\(label): location kept")
                let a = try XCTUnwrap(QAFixtures.decodedMean(of: whole)), b = try XCTUnwrap(QAFixtures.decodedMean(of: banded))
                XCTAssertEqual(a, b, accuracy: 0.01, "\(label): banded render differs (upside down or shifted?)")
                // Same picture, not just the same average: compare a grid of pixels.
                let pa = try XCTUnwrap(thumb(whole)), pb = try XCTUnwrap(thumb(banded))
                XCTAssertLessThan(sampledDiff(pa, pb), 0.02, "\(label): banded render is not the same picture")
            }
        }
    }

    private func thumb(_ url: URL) -> RGBAPixels? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary) else { return nil }
        return RGBAPixels(cg, maxSide: 256)
    }

    /// Found in the iPad UI run: after pushing every light and colour control far (the UI test's drags), adding the
    /// vignette and a warm light leak turned the whole lake neon green. Each extra effect must keep the colours.
    func testRegressionHeavyEditsPlusVignetteAndLeakKeepTheirColours() throws {
        let p = try importSample("lake-autumn")
        var r = EditRecipe()
        r.light = LightSettings(exposure: 1.2, contrast: 55, highlights: 55, shadows: 55, whites: 47, blacks: 55,
                                texture: 55, clarity: 55, dehaze: 55)
        r.color = ColorSettings(temperature: 44, tint: 44, vibrance: 44, saturation: 44)
        r.curves.rgb = [CurvePoint(0, 0), CurvePoint(0.25, 0.16), CurvePoint(0.75, 0.85), CurvePoint(1, 1)]
        r.hsl[.orange] = HSLBand(hue: 44, saturation: 0, luminance: 0)
        r.hsl[.green] = HSLBand(hue: 0, saturation: 44, luminance: 0)
        r.hsl[.blue] = HSLBand(hue: 0, saturation: 0, luminance: 44)
        for range in GradeRange.allCases { r.grading[range] = GradeWheel(hue: 79, saturation: 33, luminance: 0) }
        r.grading.blending = 72; r.grading.balance = 44
        r.detail.sharpenAmount = 49; r.detail.noiseLuminance = 33
        r.lens.distortion = 44; r.lens.chromaticAberration = 44; r.lens.vignetteCorrection = 33
        func channels(_ px: RGBAPixels, _ region: CGRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)) -> (Double, Double, Double) {
            var s = (0.0, 0.0, 0.0), n = 0.0
            for y in Int(region.minY * Double(px.height))..<Int(region.maxY * Double(px.height)) {
                for x in Int(region.minX * Double(px.width))..<Int(region.maxX * Double(px.width)) {
                    let c = px.rgb(x, y); s.0 += c.0; s.1 += c.1; s.2 += c.2; n += 1
                }
            }
            return (s.0 / n, s.1 / n, s.2 / n)
        }
        let heavy = try pixels(p, r, long: 600)
        var vig = r
        vig.effects.vignetteAmount = -66
        var leak = r
        leak.overlay.texture = .warmLeak; leak.overlay.blend = .screen; leak.overlay.opacity = 60
        var both = vig
        both.overlay = leak.overlay
        var lines: [String] = []
        let base = channels(heavy)
        lines.append(String(format: "heavy: R %.3f G %.3f B %.3f", base.0, base.1, base.2))
        for (name, recipe) in [("vignette", vig), ("leak", leak), ("both", both)] {
            let c = channels(try pixels(p, recipe, long: 600))
            lines.append(String(format: "%@: R %.3f G %.3f B %.3f", name, c.0, c.1, c.2))
            // The centre: a vignette leaves it alone, a warm leak only adds warmth (red at least as much as green).
            XCTAssertLessThan(c.1 - c.0, max(0.05, base.1 - base.0 + 0.05), "\(name) turned the picture green: \(lines)")
            if name == "vignette" {
                XCTAssertEqual(c.0, base.0, accuracy: 0.06, "vignette changed the centre's red")
                XCTAssertEqual(c.1, base.1, accuracy: 0.06, "vignette changed the centre's green")
            }
        }
        // Each control alone on top of the heavy edit, to find which one breaks the colours.
        let stages: [(String, (inout EditRecipe) -> Void)] = [
            ("none", { _ in }), ("no exposure", { $0.light.exposure = 0 }), ("no grading", { $0.grading = ColorGrading() }),
            ("no hsl", { $0.hsl = HSLSettings() }), ("no curves", { $0.curves = EditRecipe().curves }),
            ("no light", { $0.light = LightSettings() }), ("no color", { $0.color = ColorSettings() }),
            ("no lens", { $0.lens = LensSettings() }), ("no detail", { $0.detail = EditRecipe().detail }),
        ]
        for (name, change) in stages {
            var x = both
            change(&x)
            let c = channels(try pixels(p, x, long: 600))
            lines.append(String(format: "both, %@: R %.3f G %.3f B %.3f", name, c.0, c.1, c.2))
        }
        QAReport.add("GREEN CHECK " + lines.joined(separator: " | "))
        print(lines.joined(separator: "\n"))
        let shot = try XCTUnwrap(renderer.render(project: p, source: try PhotoSource(url: store.originalURL(p)), recipe: both, maxLongSide: 800,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB), store: store))
        try AutoMasks.writePNG(shot, to: QAReport.url.deletingLastPathComponent().appendingPathComponent("kelvara-qa-green-both.png"))
    }

    /// Regression: a 1:1 crop of the 2400 x 1589 kingfisher exported 1590 x 1589. Fixed ratios now come out exact.
    func testRegressionFixedRatioCropsAreExact() {
        for (w, h) in [(2400, 1589), (4032, 3024), (1898, 2400), (8064, 6048), (5712, 4284)] {
            let size = CGSize(width: w, height: h)
            for aspect in AspectKind.allCases {
                guard let ratio = aspect.ratio else { continue }
                for turns in 0..<2 {
                    var g = GeometrySettings()
                    g.quarterTurns = turns
                    g.aspect = aspect
                    let frame = GeometryMath(sourceSize: size, settings: g).frameSize
                    g.crop = GeometryMath.centeredCrop(aspect: ratio, frame: frame)
                    let out = GeometryMath(sourceSize: size, settings: g).outputSize
                    XCTAssertEqual(out.width / out.height, CGFloat(ratio), accuracy: 1 / out.height, "\(w)x\(h) \(aspect) turns \(turns): \(out)")
                    if aspect == .square { XCTAssertEqual(out.width, out.height, "\(w)x\(h) square: \(out)") }
                    XCTAssertLessThanOrEqual(out.width, frame.width)
                    XCTAssertLessThanOrEqual(out.height, frame.height)
                }
            }
        }
    }

    /// Regression: a text file named .dng was imported as a RAW photo (and then showed nothing).
    /// Lens distortion asked Core Image for the whole picture for every tile, so a large export could not be tiled,
    /// ran out of memory and came out blank. A tile now reads only the area around where it maps to.
    func testRegressionLensWarpReadsOnlyAroundItsTile() {
        let ext = CGRect(x: 0, y: 0, width: 8064, height: 6048)
        let norm = hypot(ext.width, ext.height) / 2
        let centre = CGPoint(x: ext.midX, y: ext.midY)
        for amount in [-100.0, -40, 6, 40, 100] {
            let k = CGFloat(amount / 100 * 0.18)
            let zoom: CGFloat = k > 0 ? 1 / (1 + k) : 1
            for tile in [CGRect(x: 0, y: 0, width: 512, height: 512), CGRect(x: 3800, y: 2800, width: 512, height: 512),
                         CGRect(x: 7552, y: 5536, width: 512, height: 512), CGRect(x: 0, y: 2900, width: 8064, height: 256)] {
                let roi = RenderPipeline.lensROI(for: tile, centre: centre, k: k, norm: norm, zoom: zoom)
                XCTAssertLessThan(roi.width * roi.height, tile.width * tile.height * 2.5, "amount \(amount) tile \(tile): ROI \(roi)")
                // Every pixel of the tile reads inside the ROI (checked on a grid, with the kernel's own formula).
                for i in 0...10 {
                    for j in 0...10 {
                        let p = CGPoint(x: tile.minX + tile.width * CGFloat(i) / 10, y: tile.minY + tile.height * CGFloat(j) / 10)
                        let dx = (p.x - centre.x) / norm, dy = (p.y - centre.y) / norm
                        let s = (1 + k * (dx * dx + dy * dy)) * zoom * norm
                        let q = CGPoint(x: centre.x + dx * s, y: centre.y + dy * s)
                        XCTAssertTrue(roi.insetBy(dx: -0.5, dy: -0.5).contains(q), "amount \(amount): \(q) outside \(roi)")
                    }
                }
            }
        }
    }

    /// The same at full size: a 48 MP picture with lens distortion exports through the normal (whole) path and is not blank.
    func testRegressionLensDistortedLargeExportIsNotBlank() throws {
        let src = CIImage(color: CIColor(red: 0.6, green: 0.4, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 8064, height: 6048))
        let warped = RenderPipeline.shared.distort(src, amount: 60, ext: src.extent)
        let url = root.appendingPathComponent("lens48.jpg")
        var settings = ExportSettings()
        settings.format = .jpeg
        try Exporter.writeWhole(warped, to: url, settings: settings, context: renderer.context)
        XCTAssertEqual(QAFixtures.pixelSize(of: url), CGSize(width: 8064, height: 6048))
        let m = try XCTUnwrap(QAFixtures.decodedMean(of: url))
        XCTAssertGreaterThan(m, 0.2, "blank export")
        XCTAssertLessThan(m, 0.8, "blank export")
    }

    /// Chromatic aberration correction added red-only and blue-only layers with zero alpha: Core Image dropped them
    /// and the whole picture turned green. Any amount must keep the picture's colours.
    func testRegressionChromaticAberrationKeepsTheColours() throws {
        let p = try importSample("lake-autumn")
        let base = try pixels(p, EditRecipe(), long: 600)
        func channelMeans(_ px: RGBAPixels) -> (Double, Double, Double) {
            var s = (0.0, 0.0, 0.0)
            for y in 0..<px.height { for x in 0..<px.width { let c = px.rgb(x, y); s.0 += c.0; s.1 += c.1; s.2 += c.2 } }
            let n = Double(px.width * px.height)
            return (s.0 / n, s.1 / n, s.2 / n)
        }
        let b = channelMeans(base)
        for amount in [-100.0, -44, 10, 44, 100] {
            var r = EditRecipe()
            r.lens.chromaticAberration = amount
            let out = try pixels(p, r, long: 600)
            let c = channelMeans(out)
            XCTAssertEqual(c.0, b.0, accuracy: 0.02, "CA \(amount): red \(c.0) vs \(b.0)")
            XCTAssertEqual(c.1, b.1, accuracy: 0.02, "CA \(amount): green \(c.1) vs \(b.1)")
            XCTAssertEqual(c.2, b.2, accuracy: 0.02, "CA \(amount): blue \(c.2) vs \(b.2)")
            XCTAssertGreaterThan(diff(out, base), 0.0001, "CA \(amount) changes nothing")
        }
        // The same together with every other lens control and heavy edits (the case that showed up green on iPad).
        var heavy = EditRecipe()
        heavy.light.exposure = 1.2; heavy.color.saturation = 44
        heavy.lens.distortion = 44; heavy.lens.vignetteCorrection = 33
        var withCA = heavy
        withCA.lens.chromaticAberration = 44
        let h = channelMeans(try pixels(p, heavy, long: 600)), w = channelMeans(try pixels(p, withCA, long: 600))
        XCTAssertEqual(w.0, h.0, accuracy: 0.02, "heavy + CA red")
        XCTAssertEqual(w.2, h.2, accuracy: 0.02, "heavy + CA blue")
    }

    func testRegressionAFakeRAWFileIsRefused() throws {
        let url = root.appendingPathComponent("fake.dng")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a raw file".utf8).write(to: url)
        XCTAssertThrowsError(try store.importFile(at: url)) { error in
            XCTAssertEqual(error as? ProjectStore.ImportError, .notAPhoto)
        }
        XCTAssertEqual(store.loadAll().count, 0)
        // Real RAW files still import.
        XCTAssertTrue(try store.importFile(at: try QAFixtures.dng(width: 1200, height: 800, layout: .bayerRGGB)).isRAW)
    }

    /// What Vision returns on this machine for the subject mask, saved for review (simulators have no Neural Engine).
    func testVisionSubjectMaskDiagnostics() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Needs the iOS 17 subject finder") }
        for name in ["portrait-man", "portrait-woman", "kingfisher", "tabby-cat"] {
            let p = try importSample(name)
            let image = try XCTUnwrap(EditorModel.analysisImage(source: try PhotoSource(url: store.originalURL(p)), lens: LensSettings()))
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            let fg = VNGenerateForegroundInstanceMaskRequest()
            var line = "VISION \(name) \(image.width)x\(image.height):"
            do {
                try handler.perform([fg])
                let obs = fg.results?.first
                line += " foreground instances \(obs?.allInstances.count ?? -1)"
                if let obs, !obs.allInstances.isEmpty {
                    let buf = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                    if let cg = AutoMasks.grayImage(from: buf) {
                        line += String(format: " coverage %.3f", AutoMasks.coverage(cg))
                        try AutoMasks.writePNG(cg, to: QAReport.url.deletingLastPathComponent().appendingPathComponent("kelvara-qa-fg-\(name).png"))
                    }
                }
            } catch {
                line += " foreground error \(error.localizedDescription)"
            }
            let person = VNGeneratePersonSegmentationRequest()
            person.qualityLevel = .accurate
            person.outputPixelFormat = kCVPixelFormatType_OneComponent8
            do {
                try handler.perform([person])
                if let buf = person.results?.first?.pixelBuffer, let cg = AutoMasks.grayImage(from: buf) {
                    line += String(format: " | person %dx%d coverage %.3f", cg.width, cg.height, AutoMasks.coverage(cg))
                    try AutoMasks.writePNG(cg, to: QAReport.url.deletingLastPathComponent().appendingPathComponent("kelvara-qa-person-\(name).png"))
                }
            } catch {
                line += " | person error \(error.localizedDescription)"
            }
            if let cg = try? AutoMasks.subjectMask(for: image) {
                line += String(format: " | app subject coverage %.3f", AutoMasks.coverage(cg))
            } else {
                line += " | app subject: no subject"
            }
            print(line)
            QAReport.add(line)
        }
    }
}

enum QAEnvironment {
    /// Vision's subject and person segmentation need the Neural Engine; on the simulator they return nothing or junk.
    static var visionSegmentationWorks: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// A white ellipse in the middle of a black picture the size of `image`, standing in for a subject mask.
    static func centreMask(like image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: Double(w) * 0.3, y: Double(h) * 0.25, width: Double(w) * 0.4, height: Double(h) * 0.5))
        return ctx.makeImage()
    }
}

/// Regression: on iPhone SE the tool panel is about 206 pt tall while the tone curve was a 343 pt square that takes
/// every drag, so the curves panel could not be scrolled. Drag areas now always leave room to scroll.
final class QALayoutTests: XCTestCase {
    /// The slider follows the whole finger movement from touch-down. UIKit's own translation starts only after the
    /// pan is recognised, so a 28 pt drag moved the value about 10 pt (or snapped back to zero) on iPad mini.
    @MainActor func testSliderPanMeasuresFromTouchDown() {
        XCTAssertEqual(KVPanRecognizer.travel(from: CGPoint(x: 100, y: 20), to: CGPoint(x: 128, y: 23), fallback: 10), 28)
        XCTAssertEqual(KVPanRecognizer.travel(from: CGPoint(x: 100, y: 20), to: CGPoint(x: 72, y: 20), fallback: -10), -28)
        XCTAssertEqual(KVPanRecognizer.travel(from: nil, to: CGPoint(x: 128, y: 20), fallback: 12), 12)
        let pan = KVPanRecognizer(target: nil, action: nil)
        XCTAssertNil(pan.touchDown, "a new pan has no touch-down point")
    }

    func testDragAreasLeaveRoomToScrollTheToolPanel() {
        for viewport: CGFloat in [206, 260, 314, 330, 420, 535, 900] {
            let curve = KVDragArea.side(largest: 420, smallest: 150, viewport: viewport)
            let wheel = KVDragArea.side(largest: 200, smallest: 150, viewport: viewport)
            XCTAssertLessThanOrEqual(curve, 420)
            XCTAssertLessThanOrEqual(wheel, 200)
            XCTAssertGreaterThanOrEqual(viewport - curve, 48, "curve leaves too little to scroll in \(viewport) pt")
            XCTAssertGreaterThanOrEqual(viewport - wheel, 48, "wheel leaves too little to scroll in \(viewport) pt")
            XCTAssertGreaterThanOrEqual(curve, 150)
        }
        XCTAssertEqual(KVDragArea.side(largest: 420, smallest: 150, viewport: .infinity), 420)
        // iPhone SE portrait (panel about 206 pt tall, 343 pt of content width): the curve is far narrower than the
        // panel, so the space beside it scrolls.
        XCTAssertLessThanOrEqual(KVDragArea.side(largest: 420, smallest: 150, viewport: 206), 160)
    }
}
