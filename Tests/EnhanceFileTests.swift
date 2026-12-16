import XCTest
import CoreGraphics
import CoreML
import ImageIO
@testable import Kelvara

/// The full-size files Enhance writes, the bundled models and the on-demand export.
final class EnhanceFileTests: XCTestCase {
    private let noModels = Enhancer(models: NoModels())

    func testBothModelsAreInTheApp() {
        for kind in ModelKind.allCases {
            XCTAssertNotNil(BundleModelProvider.shared.url(for: kind), "\(kind.resourceName) was not fetched into Models/")
        }
    }

    func testLicencesCoverTheModels() {
        let names = LicensesView.load().map(\.name).joined(separator: " ")
        for word in ["Real-ESRGAN", "DDColor", "Google Mobile Ads"] {
            XCTAssertTrue(names.contains(word), word)
        }
    }

    /// The real models, on a tiny picture: they load and return the expected sizes.
    func testTheBundledModelsRun() async throws {
        guard ModelKind.supportedBySystem else { throw XCTSkip("The models need iOS 17") }
        let provider = BundleModelProvider()
        provider.computeUnits = .cpuOnly
        let engine = Enhancer(models: provider)
        let image = TestImages.cgPattern(width: 96, height: 64)
        let bigger = try await engine.run([.upscale(factor: 2)], on: image)
        XCTAssertEqual(bigger.image.width, 192)
        XCTAssertEqual(bigger.image.height, 128)
        let grey = try XCTUnwrap(TestImages.gray(width: 96, height: 64).makeCGImage())
        do {
            let coloured = try await engine.run([.colorize], on: grey)
            XCTAssertEqual(coloured.image.width, 96)
        } catch EnhanceError.noColourFound {
            // A plain gradient can stay grey: the model still loaded and ran.
        }
    }

    func testFileNamesAreSafeAndUnique() {
        let a = EnhanceRenderer.fileName(for: "Street scene, 1864 / test", format: .jpeg)
        let b = EnhanceRenderer.fileName(for: "Street scene, 1864 / test", format: .jpeg)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.hasPrefix("Kelvara-Street-scene-1864-test-"))
        XCTAssertTrue(a.hasSuffix(".jpg"))
        XCTAssertFalse(a.contains("/"))
        XCTAssertTrue(EnhanceRenderer.fileName(for: "", format: .heic).contains("Photo"))
    }

    func testExportOperationsReplaceTheUpscaleStep() {
        let source = PixelSize(width: 1000, height: 800)
        let recipe: [EnhanceOperation] = [.upscale(factor: 4), .unblur]
        XCTAssertEqual(EnhanceRenderer.operations(recipe: recipe, size: .factor(1), source: source), [.unblur])
        XCTAssertEqual(EnhanceRenderer.operations(recipe: recipe, size: .factor(2), source: source), [.unblur, .upscale(factor: 2)])
        XCTAssertEqual(EnhanceRenderer.operations(recipe: recipe, size: .custom(3000), source: source), [.unblur, .upscale(factor: 4)])
        XCTAssertEqual(EnhanceRenderer.operations(recipe: recipe, size: .custom(600), source: source), [.unblur])
        let expected = EnhanceRenderer.expectedSize(source: PixelSize(width: 4032, height: 3024), size: .factor(4))
        XCTAssertTrue(expected.capped)
        XCTAssertTrue(SizeCap.fits(expected.size))
    }

    func testFullExportDropsLocationUnlessAsked() async throws {
        let data = TestImages.jpegWithLocation(width: 300, height: 200)
        let asset = try XCTUnwrap(PhotoAsset.from(data: data, title: "Test"))
        var options = EnhanceExportOptions()
        options.size = .custom(150)
        let result = try await EnhanceRenderer.render(asset, recipe: [.restoreOld(strength: 0.5)], options: options,
                                                      enhancer: noModels, cancel: CancelToken(), progress: { _ in })
        XCTAssertEqual(result.item.pixelSize, PixelSize(width: 150, height: 100))
        let written = try Data(contentsOf: result.item.url)
        XCTAssertNil(TestImages.properties(of: written)[kCGImagePropertyGPSDictionary as String])

        options.removePrivate = false
        let kept = try await EnhanceRenderer.render(asset, recipe: [], options: options, enhancer: noModels,
                                                    cancel: CancelToken(), progress: { _ in })
        let keptData = try Data(contentsOf: kept.item.url)
        XCTAssertNotNil(TestImages.properties(of: keptData)[kCGImagePropertyGPSDictionary as String])
        EnhanceRenderer.clearExports()
    }

    @MainActor
    func testExportModelMakesEveryPhotoOnce() async throws {
        let assets = try (0..<2).map { index in
            try XCTUnwrap(PhotoAsset.from(data: TestImages.jpegWithLocation(width: 80, height: 60), title: "Photo \(index)"))
        }
        let model = EnhanceExportModel(assets: assets, recipe: [.unblur], size: .factor(1), before: nil, after: nil,
                                       enhancer: noModels)
        XCTAssertEqual(model.factors, [1], "no upscale sizes without the model")
        let first = await model.make()
        XCTAssertEqual(first?.count, 2)
        let again = await model.make()
        XCTAssertEqual(first?.map(\.id), again?.map(\.id), "finished files are reused")
    }

    @MainActor
    func testWorkspaceExportWaitsForTheResultOnScreen() async throws {
        let data = TestImages.jpegData(TestImages.cgPattern(width: 160, height: 120))
        let asset = try XCTUnwrap(PhotoAsset.from(data: data, title: "Test"))
        let model = EnhanceModel(asset: asset, enhancer: noModels)
        await model.load()
        XCTAssertTrue(model.canExport)
        XCTAssertFalse(model.isAvailable(.upscale))
        XCTAssertEqual(model.selectedTool, .unblur, "the workspace opens on a tool this device can run")
        model.setEnabled(.unblur, true)
        XCTAssertFalse(model.canExport, "still processing")
        for _ in 0..<200 where model.isProcessing {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(model.canExport)
    }
}
