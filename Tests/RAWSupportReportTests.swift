import XCTest
import CoreImage
import ImageIO

/// Prints what this system can do with the test RAW file, so a failure on an old system can be told apart from a bug.
final class RAWSupportReportTests: XCTestCase {
    func testReportRAWSupport() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sample-linear", withExtension: "dng"))
        let types = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []
        print("RAWREPORT dng type listed:", types.contains("com.adobe.raw-image"))
        print("RAWREPORT supported camera models:", CIRAWFilter.supportedCameraModels.count)
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        print("RAWREPORT source type:", source.flatMap { CGImageSourceGetType($0) as String? } ?? "none",
              "status:", source.map { CGImageSourceGetStatus($0).rawValue } ?? -99,
              "count:", source.map { CGImageSourceGetCount($0) } ?? 0)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
        print("RAWREPORT width:", properties[kCGImagePropertyPixelWidth as String] ?? "none")
        let filter = CIRAWFilter(imageURL: url)
        print("RAWREPORT filter:", filter != nil, "extent:", filter?.outputImage?.extent ?? .null,
              "decoder versions:", filter?.supportedDecoderVersions.map(\.rawValue) ?? [])
    }
}
