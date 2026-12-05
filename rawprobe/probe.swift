import Foundation
import CoreImage
import ImageIO

/// Reports what this system's ImageIO and RAW decoder make of each file.
let context = CIContext()
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)
    let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
    let filter = CIRAWFilter(imageURL: url)
    let extent = filter?.outputImage?.extent ?? .null
    var rendered = "no"
    if let out = filter?.outputImage, !out.extent.isInfinite, !out.extent.isNull,
       context.createCGImage(out, from: out.extent) != nil { rendered = "yes" }
    print("PROBE", url.lastPathComponent,
          "| type", source.flatMap { CGImageSourceGetType($0) as String? } ?? "none",
          "| width", props[kCGImagePropertyPixelWidth as String] ?? "none",
          "| raw extent", extent.isNull ? "null" : extent.isInfinite ? "infinite" : "\(Int(extent.width))x\(Int(extent.height))",
          "| versions", filter?.supportedDecoderVersions.map(\.rawValue) ?? [],
          "| rendered", rendered)
}
