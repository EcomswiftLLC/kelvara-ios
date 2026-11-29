import XCTest
import CoreImage
@testable import Kelvara

/// The RAW path on a LinearRaw DNG (the layout of Apple ProRAW) made by tools/make_test_dng.py from a sample photo.
final class RAWTests: XCTestCase {
    private var dng: URL {
        get throws { try XCTUnwrap(Bundle(for: RAWTests.self).url(forResource: "sample-linear", withExtension: "dng")) }
    }

    func testDNGIsDevelopedByTheRAWDecoder() throws {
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

    func testRAWImportsAsARAWProjectAndExports() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraRAW-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let p = try store.importFile(at: try dng)
        XCTAssertTrue(p.isRAW)
        let url = try Exporter.export(p, settings: ExportSettings(), store: store)
        XCTAssertEqual(url.pathExtension, "jpg")
    }
}
