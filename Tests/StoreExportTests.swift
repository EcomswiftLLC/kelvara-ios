import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import Kelvara

/// Projects on disk and exported files, on the bundled sample photos.
final class StoreExportTests: XCTestCase {
    var root: URL!
    var store: ProjectStore!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraTests-\(UUID().uuidString)")
        store = ProjectStore(root: root)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func sampleURL(_ name: String = "lake-autumn") throws -> URL {
        try XCTUnwrap(SamplePhotos.url(SamplePhotos.Sample(file: name, title: name, credit: "")), "sample \(name) missing from the app bundle")
    }

    func testEverySampleIsBundled() throws {
        for s in SamplePhotos.all {
            XCTAssertNotNil(SamplePhotos.url(s), s.file)
        }
    }

    func testImportSaveLoadAndBackup() throws {
        var p = try store.importFile(at: try sampleURL(), displayName: "Lake")
        XCTAssertEqual(p.pixelWidth, 2400)
        XCTAssertEqual(p.pixelHeight, 1600)
        XCTAssertFalse(p.isRAW)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(p.id).path), "thumbnail written")
        var r = p.recipe
        r.light.exposure = 0.5
        p.commit(r, label: "Exposure")
        try store.save(p)
        r.light.contrast = 10
        p.commit(r, label: "Contrast")
        try store.save(p)
        XCTAssertEqual(store.load(p.id)?.recipe, p.recipe)
        // A damaged project.json falls back to the backup from the save before.
        try Data("{ not json".utf8).write(to: store.folder(p.id).appendingPathComponent("project.json"))
        let restored = try XCTUnwrap(store.load(p.id))
        XCTAssertEqual(restored.recipe.light.exposure, 0.5)
        XCTAssertEqual(store.loadAll().count, 1)
    }

    func testOriginalIsNeverChanged() throws {
        let url = try sampleURL()
        let before = try Data(contentsOf: url)
        var p = try store.importFile(at: url)
        var r = EditRecipe()
        r.color.saturation = -100
        p.commit(r, label: "BW")
        try store.save(p)
        _ = try Exporter.export(p, settings: ExportSettings(), store: store)
        XCTAssertEqual(try Data(contentsOf: store.originalURL(p)), before)
    }

    func testDuplicateAndDelete() throws {
        var p = try store.importFile(at: try sampleURL("kingfisher"))
        var r = EditRecipe()
        r.light.clarity = 20
        p.commit(r, label: "Clarity")
        try store.save(p)
        let copy = try store.duplicate(p)
        XCTAssertNotEqual(copy.id, p.id)
        XCTAssertEqual(copy.recipe, p.recipe)
        XCTAssertEqual(store.loadAll().count, 2)
        store.delete(p.id)
        XCTAssertEqual(store.loadAll().map(\.id), [copy.id])
    }

    func testRejectsNonPhotos() throws {
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-photo.jpg")
        try Data("hello".utf8).write(to: bad)
        XCTAssertThrowsError(try store.importFile(at: bad))
        XCTAssertEqual(store.loadAll().count, 0, "a failed import leaves nothing behind")
    }

    func testPruneMasksKeepsUsedFilesOnly() throws {
        var p = try store.importFile(at: try sampleURL())
        let img = try XCTUnwrap(SkyDetector.image([UInt8](repeating: 255, count: 16), width: 4, height: 4))
        let used = try store.saveMask(img, project: p.id)
        let unused = try store.saveMask(img, project: p.id)
        var r = EditRecipe()
        r.masks = [MaskLayer(name: "Sky", kind: .sky, autoMaskFile: used)]
        p.commit(r, label: "Mask")
        store.pruneMasks(p)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.maskURL(p.id, file: used).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.maskURL(p.id, file: unused).path))
    }

    // MARK: Export

    private func size(of url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let w = props[kCGImagePropertyPixelWidth as String] as? Int, let h = props[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    func testExportFormatsAndSizes() throws {
        var p = try store.importFile(at: try sampleURL())
        var r = EditRecipe()
        r.light.contrast = 20
        r.geometry.crop = NormRect(x: 0, y: 0, width: 0.5, height: 1)
        p.commit(r, label: "Crop")
        for format in ExportFormat.allCases {
            var s = ExportSettings()
            s.format = format
            s.longEdge = 1080
            do {
                let url = try Exporter.export(p, settings: s, store: store)
                XCTAssertEqual(url.pathExtension, format.fileExtension)
                let out = try XCTUnwrap(size(of: url), "\(format) is unreadable")
                XCTAssertEqual(max(out.width, out.height), 1080, accuracy: 2, "\(format)")
                XCTAssertEqual(out.width / out.height, 1200.0 / 1600.0, accuracy: 0.01)
            } catch Exporter.ExportError.encodeFailed(let f) where f == .heic {
                // Some simulators cannot encode HEIC. Devices can.
                continue
            }
        }
        var full = ExportSettings()
        full.longEdge = nil
        let url = try Exporter.export(p, settings: full, store: store)
        XCTAssertEqual(size(of: url), CGSize(width: 1200, height: 1600))
    }

    func testSixteenBitTIFF() throws {
        let p = try store.importFile(at: try sampleURL("kingfisher"))
        var s = ExportSettings()
        s.format = .tiff
        s.sixteenBit = true
        s.longEdge = 800
        let url = try Exporter.export(p, settings: s, store: store)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
        XCTAssertEqual(props[kCGImagePropertyDepth as String] as? Int, 16)
    }

    func testMetadataRules() {
        let original: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyPixelWidth as String: 4000,
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 51.5],
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifFNumber as String: 1.8, kCGImagePropertyExifPixelXDimension as String: 4000],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "Camera", kCGImagePropertyTIFFOrientation as String: 6],
        ]
        var s = ExportSettings()
        let kept = Exporter.metadata(from: original, settings: s)
        XCTAssertNil(kept[kCGImagePropertyOrientation as String], "pixels are already upright")
        XCTAssertNil(kept[kCGImagePropertyGPSDictionary as String], "location removed by default")
        XCTAssertEqual((kept[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifFNumber as String] as? Double, 1.8)
        XCTAssertNil((kept[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifPixelXDimension as String])
        let tiff = kept[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFModel as String] as? String, "Camera")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFSoftware as String] as? String, "Kelvara")
        s.removeLocation = false
        XCTAssertNotNil(Exporter.metadata(from: original, settings: s)[kCGImagePropertyGPSDictionary as String])
        s.keepMetadata = false
        let stripped = Exporter.metadata(from: original, settings: s)
        XCTAssertNil(stripped[kCGImagePropertyExifDictionary as String])
        XCTAssertNil(stripped[kCGImagePropertyGPSDictionary as String])
    }

    func testExportedJPEGCarriesTheSoftwareTag() throws {
        let p = try store.importFile(at: try sampleURL("street-sign"))
        var s = ExportSettings()
        s.longEdge = 600
        let url = try Exporter.export(p, settings: s, store: store)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]
        let tiff = props?[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFSoftware as String] as? String, "Kelvara", "metadata reaches the file")
    }

    func testOutputSizeFollowsGeometry() {
        var p = Project(originalFileName: "o.jpg", displayName: "x", pixelWidth: 8064, pixelHeight: 6048, isRAW: true, cameraSummary: nil)
        p.recipe.geometry.quarterTurns = 1
        var s = ExportSettings()
        XCTAssertEqual(Exporter.outputSize(for: p, settings: s), CGSize(width: 6048, height: 8064))
        s.longEdge = 2048
        XCTAssertEqual(Exporter.outputSize(for: p, settings: s).height, 2048)
        s.longEdge = 99_999
        XCTAssertEqual(Exporter.outputSize(for: p, settings: s).height, 8064, "never upscaled")
    }

    func testFileNameIsSafe() {
        let p = Project(originalFileName: "o.jpg", displayName: "a/b", pixelWidth: 1, pixelHeight: 1, isRAW: false, cameraSummary: nil)
        XCTAssertEqual(Exporter.fileName(for: p, settings: ExportSettings()), "a-b.jpg")
    }

    /// A 24 MP photo exports at full size without running out of memory on the simulator.
    func testLargePhotoExport() throws {
        let big = FileManager.default.temporaryDirectory.appendingPathComponent("big-\(UUID().uuidString).jpg")
        let image = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 6000, height: 4000))
        try Renderer.shared.context.writeJPEGRepresentation(of: image, to: big, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        var p = try store.importFile(at: big)
        var r = EditRecipe()
        r.light.clarity = 30
        r.effects.grainAmount = 20
        r.masks = [MaskLayer(name: "G", kind: .linear)]
        r.masks[0].adjust.exposure = -1
        r.retouch.spots = [RetouchSpot(mode: .heal, center: .center, source: NormPoint(0.6, 0.5), radius: 0.02)]
        p.commit(r, label: "Edits")
        let url = try Exporter.export(p, settings: ExportSettings(), store: store)
        XCTAssertEqual(size(of: url), CGSize(width: 6000, height: 4000))
    }
}
