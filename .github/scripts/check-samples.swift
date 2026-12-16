// Usage: swift .github/scripts/check-samples.swift Sources/Resources/Samples
// Background removal and ID photo offer bundled photos to try, so each has to give a result, never "nothing found".
// The Simulator cannot run Vision segmentation; the runner's own macOS runs the same requests.
import Foundation
import ImageIO
import Vision

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
var empty: [String] = []

func load(_ name: String) -> CGImage {
    let url = folder.appendingPathComponent(name + ".jpg")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        print("::error::\(name).jpg cannot be read")
        exit(1)
    }
    return image
}

/// Share of the picture the mask marks as a person.
func coverage(_ buffer: CVPixelBuffer) -> Double {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
    let row = CVPixelBufferGetBytesPerRow(buffer)
    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    var marked = 0
    for y in 0..<height {
        for x in 0..<width where bytes[y * row + x] > 127 { marked += 1 }
    }
    return Double(marked) / Double(width * height)
}

/// Prints what each request found. A request the machine cannot run is a warning, an empty result is a failure.
func check(_ label: String, _ name: String, _ work: (VNImageRequestHandler) throws -> String?) {
    let handler = VNImageRequestHandler(cgImage: load(name), options: [:])
    do {
        if let found = try work(handler) {
            print("\(label) \(name): \(found)")
        } else {
            print("::error::\(label) \(name): nothing found")
            empty.append("\(label) \(name)")
        }
    } catch {
        print("::warning::\(label) \(name) could not run here: \(error.localizedDescription)")
    }
}

// People: the only subjects iOS 16 can lift, and what ID photo needs.
for name in ["portrait-man", "portrait-woman"] {
    check("person", name) { handler in
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try handler.perform([request])
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }
        let share = coverage(buffer)
        return share > 0.005 ? String(format: "%.0f%% of the picture", share * 100) : nil
    }
    check("face", name) { handler in
        let request = VNDetectFaceRectanglesRequest()
        try handler.perform([request])
        let count = request.results?.count ?? 0
        return count > 0 ? "\(count) found" : nil
    }
}

// Any subject: what iOS 17 and later offer for background removal.
for name in ["portrait-man", "kingfisher", "tabby-cat"] {
    check("subject", name) { handler in
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
        return "\(result.allInstances.count) found"
    }
}

exit(empty.isEmpty ? 0 : 1)
