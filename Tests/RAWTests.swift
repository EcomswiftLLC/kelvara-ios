import XCTest
import CoreImage
@testable import Kelvara

/// The iOS 16.4 simulator decodes none of the test DNGs (13 layouts probed, all read by iOS 26), so below iOS 17 the
/// RAW checks are skipped where its decoder gives no picture. RAW on iOS 16 has to be checked on a real device.
enum RAWDecoder {
    static var readsTestDNG: Bool {
        if #available(iOS 17.0, *) { return true }
        guard let url = Bundle(for: RAWTests.self).url(forResource: "sample-linear", withExtension: "dng"),
              let out = CIRAWFilter(imageURL: url)?.outputImage else { return false }
        return !out.extent.isNull && !out.extent.isInfinite
    }

    static func require() throws {
        try XCTSkipUnless(readsTestDNG, "This iOS 16 simulator has no decoder for the test DNG; check RAW on a real device")
    }
}

/// The RAW path on a LinearRaw DNG (the layout of Apple ProRAW) made by tools/make_test_dng.py from a sample photo.
final class RAWTests: XCTestCase {
    private var dng: URL {
        get throws { try XCTUnwrap(Bundle(for: RAWTests.self).url(forResource: "sample-linear", withExtension: "dng")) }
    }

    func testDNGIsDevelopedByTheRAWDecoder() throws {
        try RAWDecoder.require()
        let source = try PhotoSource(url: try dng)
        XCTAssertTrue(source.isRAW)
        XCTAssertEqual(source.size, CGSize(width: 600, height: 400))
        XCTAssertNotNil(source.asShotTemperature)
        let base = try XCTUnwrap(source.image(maxLongSide: 300, recipe: EditRecipe()))
        XCTAssertEqual(max(base.extent.width, base.extent.height), 300, accuracy: 2)
        var brighter = EditRecipe()
        brighter.light.exposure = 1
        let lifted = try XCTUnwrap(source.image(maxLongSide: 300, recipe: brighter))
        func mean(_ i: CIImage) -> Double {
            let avg = i.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: i.extent)])
            var px = [UInt8](repeating: 0, count: 4)
            Renderer.shared.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return Double(px[0]) + Double(px[1]) + Double(px[2])
        }
        XCTAssertGreaterThan(mean(lifted), mean(base) + 30, "exposure is applied in the decoder")
        var warmer = EditRecipe()
        warmer.color.temperature = 80
        let warm = try XCTUnwrap(source.image(maxLongSide: 300, recipe: warmer))
        let out = RenderPipeline.shared.render(source: warm, recipe: warmer, isRAW: true)
        XCTAssertEqual(out.extent.size, warm.extent.size)
    }

    /// Mean red, green and blue of a picture, 0 to 255 each.
    private func means(_ image: CIImage) -> (red: Double, green: Double, blue: Double) {
        let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        Renderer.shared.context.render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    /// The RAW sample inside the app is developed by the RAW decoder, and the decoder's own controls change it.
    func testBundledRAWSampleIsDevelopedAsRAW() throws {
        try RAWDecoder.require()
        let sample = try XCTUnwrap(SamplePhotos.all.first { $0.ext == "dng" }, "no RAW sample listed")
        let source = try PhotoSource(url: try XCTUnwrap(SamplePhotos.url(sample), "the RAW sample is not in the app"))
        XCTAssertTrue(source.isRAW)
        XCTAssertEqual(source.size, CGSize(width: 1500, height: 1000))
        XCTAssertNotNil(source.asShotTemperature)
        func developed(_ change: (inout EditRecipe) -> Void) throws -> (red: Double, green: Double, blue: Double) {
            var recipe = EditRecipe()
            change(&recipe)
            return means(try XCTUnwrap(source.image(maxLongSide: 300, recipe: recipe)))
        }
        let base = try developed { _ in }
        let brighter = try developed { $0.light.exposure = 1 }
        XCTAssertGreaterThan(brighter.green, base.green + 10, "exposure is applied in the decoder")
        let warmer = try developed { $0.color.temperature = 80 }
        XCTAssertGreaterThan(warmer.red - warmer.blue, base.red - base.blue + 5, "white balance is applied in the decoder")
        _ = try developed { $0.detail.noiseLuminance = 80; $0.detail.noiseColor = 80 }
    }

    func testRAWImportsAsARAWProjectAndExports() throws {
        try RAWDecoder.require()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraRAW-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let p = try store.importFile(at: try dng)
        XCTAssertTrue(p.isRAW)
        let url = try Exporter.export(p, settings: ExportSettings(), store: store)
        XCTAssertEqual(url.pathExtension, "jpg")
    }
}
