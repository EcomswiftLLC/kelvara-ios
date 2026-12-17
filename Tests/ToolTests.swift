import XCTest
import CoreImage
import ImageIO
import UIKit
@testable import Kelvara

/// The tools outside the photo editor: files, privacy details, layouts and print sheets.
final class ToolTests: XCTestCase {
    private func makeImage(width: Int, height: Int) -> CGImage {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        }
        return image.cgImage!
    }

    func testEncodeTargetBytes() {
        let cg = makeImage(width: 800, height: 600)
        let result = ImageCodec.encode(cg, format: .jpeg, targetBytes: 20_000)
        XCTAssertNotNil(result)
        XCTAssertLessThanOrEqual(result?.data.count ?? Int.max, 20_000)
    }

    /// Compress, left as it opens, must make the files smaller.
    @MainActor
    func testTheDefaultCompressionMakesTheSamplesSmaller() throws {
        for sample in ToolSample.scenes {
            let original = try XCTUnwrap(sample.photo).data
            let image = try XCTUnwrap(PhotoLoader.decode(original, maxPixel: 6000))
            let smaller = try XCTUnwrap(ImageCodec.encode(image, format: .jpeg, quality: CompressView.defaultQuality / 100))
            XCTAssertLessThan(smaller.count, original.count, "\(sample.title) grew from \(original.count) to \(smaller.count) bytes")
        }
    }

    func testCollageLayoutsTile() {
        XCTAssertTrue(CollageLayouts.allValid)
    }

    func testJPEGExportPutsTransparencyOnWhite() throws {
        let size = CGSize(width: 40, height: 40)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let clear = UIGraphicsImageRenderer(size: size, format: format).image { _ in }.cgImage!
        let data = try XCTUnwrap(ImageCodec.encode(clear, format: .jpeg, quality: 0.95))
        let decoded = try XCTUnwrap(PhotoLoader.decode(data, maxPixel: 100))
        let pixel = try XCTUnwrap(decoded.dataProvider?.data)
        let bytes = CFDataGetBytePtr(pixel)!
        XCTAssertGreaterThan(Int(bytes[0]) + Int(bytes[1]) + Int(bytes[2]), 700, "transparent areas must be white in a JPEG")
    }

    func testLazyPhotoKeepsSizeAndDecodesOnDemand() throws {
        let cg = makeImage(width: 900, height: 600)
        let data = try XCTUnwrap(ImageCodec.encode(cg, format: .jpeg, quality: 0.9))
        let lazy = try XCTUnwrap(PhotoLoader.loadLazy(data: data, maxPixel: 300, name: "T"))
        XCTAssertEqual(lazy.pixelSize.width, 300)
        XCTAssertEqual(lazy.pixelSize.height, 200)
        XCTAssertEqual(lazy.image.width, 300)
        XCTAssertEqual(lazy.image.height, 200)
    }

    // MARK: - privacy metadata

    private func sampleMetadata() -> [String: Any] {
        [
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 48.85, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 2.35, kCGImagePropertyGPSLongitudeRef as String: "E",
            ] as [String: Any],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCCity as String: "Paris",
                kCGImagePropertyIPTCCountryPrimaryLocationName as String: "France",
                kCGImagePropertyIPTCCopyrightNotice as String: "Jane Doe",
            ],
            kCGImagePropertyMakerCanonDictionary as String: ["OwnerName": "Jane Doe"],
            kCGImagePropertyMakerNikonDictionary as String: ["SerialNumber": "123"],
            kCGImagePropertyMakerOlympusDictionary as String: ["SerialNumber": "456"],
            kCGImagePropertyExifAuxDictionary as String: ["SerialNumber": "789", "OwnerName": "Jane Doe"],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifBodySerialNumber as String: "SN-1",
                kCGImagePropertyExifCameraOwnerName as String: "Jane Doe",
                kCGImagePropertyExifImageUniqueID as String: "unique-id",
                kCGImagePropertyExifUserComment as String: "private note",
                kCGImagePropertyExifDateTimeOriginal as String: "2026:01:02 10:20:30",
            ],
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Canon",
                kCGImagePropertyTIFFModel as String: "EOS",
                kCGImagePropertyTIFFArtist as String: "Jane Doe",
                kCGImagePropertyTIFFCopyright as String: "(c) Jane",
                kCGImagePropertyTIFFImageDescription as String: "family trip",
            ],
        ]
    }

    func testPrivacySafeRemovesIdentifyingDictionariesAndKeys() throws {
        let safe = ImageCodec.privacySafe(sampleMetadata())
        for key in [
            kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary,
            kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary, kCGImagePropertyMakerOlympusDictionary,
        ] {
            XCTAssertNil(safe[key as String], "\(key) must be removed")
        }
        let exif = try XCTUnwrap(safe[kCGImagePropertyExifDictionary as String] as? [String: Any])
        XCTAssertNil(exif[kCGImagePropertyExifBodySerialNumber as String])
        XCTAssertNil(exif[kCGImagePropertyExifCameraOwnerName as String])
        XCTAssertNil(exif[kCGImagePropertyExifImageUniqueID as String])
        XCTAssertNil(exif[kCGImagePropertyExifUserComment as String])
        XCTAssertNotNil(exif[kCGImagePropertyExifDateTimeOriginal as String], "the date stays")
        let tiff = try XCTUnwrap(safe[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertNil(tiff[kCGImagePropertyTIFFArtist as String])
        XCTAssertNil(tiff[kCGImagePropertyTIFFCopyright as String])
        XCTAssertNil(tiff[kCGImagePropertyTIFFImageDescription as String])
        XCTAssertNotNil(tiff[kCGImagePropertyTIFFMake as String], "the camera make stays")
        XCTAssertFalse(ImageCodec.containsLocation(safe))
    }

    func testPrivacySafeFileHasNoLocationOrIdentifiersWhenReadBack() throws {
        let image = makeImage(width: 64, height: 48)
        let raw = try XCTUnwrap(ImageCodec.encode(image, format: .jpeg, quality: 0.9, properties: sampleMetadata()))
        let rawProps = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(raw as CFData, nil)), 0, nil) as? [String: Any]
        )
        XCTAssertTrue(ImageCodec.containsLocation(rawProps), "the injected GPS position must be in the unsanitised file")
        XCTAssertTrue(MtdReader.hasLocation(raw))

        let safeData = try XCTUnwrap(ImageCodec.encode(image, format: .jpeg, quality: 0.9, properties: ImageCodec.privacySafe(sampleMetadata())))
        let safeProps = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(safeData as CFData, nil)), 0, nil) as? [String: Any]
        )
        XCTAssertFalse(ImageCodec.containsLocation(safeProps))
        XCTAssertFalse(MtdReader.hasLocation(safeData))
        let aux = safeProps[kCGImagePropertyExifAuxDictionary as String] as? [String: Any]
        XCTAssertNil(aux?["SerialNumber"])
        XCTAssertNil(safeProps[kCGImagePropertyMakerCanonDictionary as String])
        let safeExif = safeProps[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertNil(safeExif?[kCGImagePropertyExifBodySerialNumber as String])
        XCTAssertNil(safeExif?[kCGImagePropertyExifImageUniqueID as String])
    }

    func testPhotoDetailsCopyUsesTheSharedSwitches() throws {
        // Both switches at their starting values: the place, identifiers and comments go; date, camera and exposure stay.
        let cleaned = ImageCodec.outgoing(sampleMetadata(), keepDetails: true, removePrivate: true)
        XCTAssertNil(cleaned[kCGImagePropertyGPSDictionary as String])
        XCTAssertFalse(ImageCodec.containsLocation(cleaned))
        XCTAssertNil((cleaned[kCGImagePropertyIPTCDictionary as String] as? [String: Any])?[kCGImagePropertyIPTCCity as String])
        let tiff = try XCTUnwrap(cleaned[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertNotNil(tiff[kCGImagePropertyTIFFMake as String])
        let exif = try XCTUnwrap(cleaned[kCGImagePropertyExifDictionary as String] as? [String: Any])
        XCTAssertNil(exif[kCGImagePropertyExifBodySerialNumber as String])

        // Camera details off: the copy carries no photo details at all.
        XCTAssertTrue(ImageCodec.outgoing(sampleMetadata(), keepDetails: false, removePrivate: true).isEmpty)
        XCTAssertTrue(ImageCodec.outgoing(sampleMetadata(), keepDetails: false, removePrivate: false).isEmpty)

        // Details kept and the second switch off: nothing private is removed.
        let kept = ImageCodec.outgoing(sampleMetadata(), keepDetails: true, removePrivate: false)
        XCTAssertTrue(ImageCodec.containsLocation(kept), "the person chose to keep the location")
    }

    func testPlaceRowsListIPTCPlaceNames() {
        let rows = MtdReader.placeRows(sampleMetadata())
        XCTAssertEqual(rows.first { $0.label == "City" }?.value, "Paris")
        XCTAssertEqual(rows.first { $0.label == "Country" }?.value, "France")
        XCTAssertTrue(MtdReader.placeRows([:]).isEmpty)
    }

    // MARK: - a file that cannot be decoded is a failure, never an empty picture

    func testUndecodablePhotoHasNoImage() {
        let broken = LoadedPhoto(lazyData: Data([0, 1, 2, 3]), properties: [:], name: "Broken", pixelSize: CGSize(width: 10, height: 10), maxPixel: 100)
        XCTAssertNil(broken.decodedImage)
        XCTAssertNil(broken.thumbnail(maxPixel: 50))
    }

    // MARK: - sizes are described truthfully

    func testScaledPhotoSaysSoAndNeverCallsItOriginal() throws {
        let data = try XCTUnwrap(ImageCodec.encode(makeImage(width: 900, height: 600), format: .jpeg, quality: 0.9))
        let big = try XCTUnwrap(PhotoLoader.loadLazy(data: data, maxPixel: 300, name: "T"))
        XCTAssertTrue(big.isDownscaled)
        XCTAssertEqual(big.fullPixelSize.width, 900)
        XCTAssertTrue(big.sizeText.contains("scaled down from 900 \u{00D7} 600"), big.sizeText)
        XCTAssertEqual(big.fullSizeChipTitle, "Up to 300 px")

        let small = try XCTUnwrap(PhotoLoader.loadLazy(data: data, maxPixel: 4096, name: "T"))
        XCTAssertFalse(small.isDownscaled)
        XCTAssertEqual(small.sizeText, "900 \u{00D7} 600")
        XCTAssertEqual(small.fullSizeChipTitle, "Full size")
    }

    func testThumbnailIsDecodedSmall() throws {
        let data = try XCTUnwrap(ImageCodec.encode(makeImage(width: 900, height: 600), format: .jpeg, quality: 0.9))
        let photo = try XCTUnwrap(PhotoLoader.loadLazy(data: data, maxPixel: 4096, name: "T"))
        let thumb = try XCTUnwrap(photo.thumbnail(maxPixel: 168))
        XCTAssertLessThanOrEqual(max(thumb.width, thumb.height), 168)
        XCTAssertGreaterThan(max(thumb.width, thumb.height), 100)
    }

    // MARK: - print sheets

    func testSheetRectsForTwoByTwoInchOnFourBySix() {
        let photo = CGSize(width: 600, height: 600)
        let sheet = PssSheet.fourBySix.pixelSize
        let rects = PssCompositor.sheetRects(photo: photo, sheet: sheet)
        // 2 x 2 inch at 300 dpi cannot fit two across a 4 inch wide sheet once the margins and cutting gaps are kept.
        XCTAssertEqual(rects.count, 2)
        let bounds = CGRect(origin: .zero, size: sheet)
        for rect in rects {
            XCTAssertTrue(bounds.contains(rect), "\(rect) is outside the sheet")
            XCTAssertEqual(rect.size, photo)
        }
        XCTAssertFalse(rects[0].insetBy(dx: -PssCompositor.sheetGap + 1, dy: -PssCompositor.sheetGap + 1).intersects(rects[1]))
    }

    func testSheetRectsNeverOverlapOrLeaveTheSheet() {
        let cases: [(CGSize, CGSize)] = [
            (PssCompositor.pixels(fromMillimetres: CGSize(width: 35, height: 45)), PssSheet.a4.pixelSize),
            (PssCompositor.pixels(fromMillimetres: CGSize(width: 35, height: 45)), PssSheet.fourBySix.pixelSize),
            (PssCompositor.pixels(fromMillimetres: CGSize(width: 50.8, height: 50.8)), PssSheet.letter.pixelSize),
        ]
        for (photo, sheet) in cases {
            let rects = PssCompositor.sheetRects(photo: photo, sheet: sheet)
            XCTAssertFalse(rects.isEmpty)
            let bounds = CGRect(origin: .zero, size: sheet)
            for (i, a) in rects.enumerated() {
                XCTAssertTrue(bounds.contains(a))
                for b in rects[(i + 1)...] { XCTAssertFalse(a.intersects(b)) }
            }
        }
    }

    func testSheetRectsEmptyWhenPhotoDoesNotFit() {
        XCTAssertTrue(PssCompositor.sheetRects(photo: CGSize(width: 3000, height: 3000), sheet: PssSheet.fourBySix.pixelSize).isEmpty)
        XCTAssertTrue(PssCompositor.sheetRects(photo: .zero, sheet: PssSheet.a4.pixelSize).isEmpty)
    }

    // MARK: - encoding to a target size

    private func noiseImage(side: Int) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        var generator = SystemRandomNumberGenerator()
        for i in 0..<bytes.count { bytes[i] = i % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &generator) }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    func testEncodeTargetBytesScalesDownWhenQualityAloneIsNotEnough() throws {
        let image = noiseImage(side: 800)
        // 3 KB is far below what 800 x 800 pixels of noise need even at the lowest quality, so the pixels must shrink.
        let result = try XCTUnwrap(ImageCodec.encode(image, format: .jpeg, targetBytes: 3_000))
        XCTAssertLessThan(result.size.width, 800)
        XCTAssertFalse(result.data.isEmpty)
    }

    func testEncodeTargetBytesKeepsPixelsWhenTheTargetIsGenerous() throws {
        let image = makeImage(width: 400, height: 300)
        let result = try XCTUnwrap(ImageCodec.encode(image, format: .jpeg, targetBytes: 5_000_000))
        XCTAssertEqual(result.size.width, 400)
        XCTAssertEqual(result.size.height, 300)
    }

    func testEncodeTargetBytesForPNGIgnoresTheTarget() throws {
        let image = makeImage(width: 120, height: 80)
        let result = try XCTUnwrap(ImageCodec.encode(image, format: .png, targetBytes: 10))
        XCTAssertEqual(result.size.width, 120)
    }

    // MARK: - share files

    func testShareFilesLiveInOneFolderThatCanBeCleared() throws {
        let item = ExportItem(data: Data([1, 2, 3]), filename: "unit-test-share.jpg")
        let url = try XCTUnwrap(item.temporaryURL())
        XCTAssertTrue(url.path.contains("ToolShare"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        ExportItem.clearShareFolder()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testEveryToolIsListedOnceWithAnIconThatExists() {
        XCTAssertEqual(AppTool.Group.allCases.flatMap(\.tools).count, AppTool.allCases.count)
        for tool in AppTool.allCases {
            XCTAssertFalse(tool.title.isEmpty)
            XCTAssertFalse(tool.blurb.isEmpty)
            XCTAssertNotNil(UIImage(systemName: tool.symbol), "Missing SF Symbol \(tool.symbol)")
        }
    }

    func testEverySampleIsBundled() {
        for sample in ToolSample.scenes + ToolSample.subjects + ToolSample.portraits + ToolSample.repairs {
            XCTAssertNotNil(sample.photo, "\(sample.file).jpg is not in the app")
        }
    }

    /// Samples are named one by one, so the app icon or another bundled picture can never turn up as a sample photo.
    func testTheSampleListsNameOnlySamplePhotos() {
        let photos: Set<String> = ["lake-autumn", "kingfisher", "historic-building", "street-sign", "tabby-cat",
                                   "portrait-man", "portrait-woman", "old-portrait-1859", "tabby-cat-noisy",
                                   "portrait-woman-lowres", "lake-autumn-raw"]
        let tools = ToolSample.scenes + ToolSample.subjects + ToolSample.portraits + ToolSample.repairs
        let listed = tools.map(\.file) + SamplePhotos.all.map(\.file)
        XCTAssertEqual(Set(listed).subtracting(photos), [])
        for sample in SamplePhotos.all {
            XCTAssertNotNil(SamplePhotos.url(sample), "\(sample.file).\(sample.ext) is not in the app")
        }
    }

    func testBackgroundRemovalOffersSamplesThisSystemCanLift() {
        let files = ToolSample.subjects.map(\.file)
        if #available(iOS 17.0, *) {
            XCTAssertEqual(files, ["portrait-man", "kingfisher", "tabby-cat"])
        } else {
            XCTAssertEqual(files, ["portrait-man", "portrait-woman"], "only people can be lifted before iOS 17")
        }
    }

    @MainActor
    func testPhotosFromOtherPlacesFillASelection() throws {
        let data = try XCTUnwrap(ImageCodec.encode(makeImage(width: 90, height: 60), format: .jpeg))
        let selection = PhotoSelection()
        selection.add([ToolPhoto(data: data, name: "One"), ToolPhoto(data: Data([1, 2]), name: "Broken")])
        XCTAssertEqual(selection.photos.map(\.name), ["One"])
        XCTAssertEqual(selection.failedCount, 1)
    }

    /// A library photo reaches a tool developed, and a tool result can go back into the library.
    @MainActor
    func testLibraryPhotosGoToToolsAndResultsComeBack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ToolLibrary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let library = LibraryModel(store: store)
        let data = try XCTUnwrap(ImageCodec.encode(makeImage(width: 320, height: 200), format: .jpeg))
        let item = ExportItem(data: data, filename: "result.jpg")
        let url = try XCTUnwrap(item.temporaryURL())
        let added = await library.add([url])
        XCTAssertEqual(added, 1)
        let project = try XCTUnwrap(library.projects.first)
        let developed = await LibraryModel.developed(project, store: store)
        let photo = try XCTUnwrap(developed)
        let decoded = try XCTUnwrap(PhotoLoader.decode(photo.data, maxPixel: 1000))
        XCTAssertEqual(decoded.width, 320)
        XCTAssertEqual(decoded.height, 200)
        ExportItem.clearShareFolder()
    }
}
