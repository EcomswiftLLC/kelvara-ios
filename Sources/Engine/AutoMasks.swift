import CoreImage
import Vision
import ImageIO
import UniformTypeIdentifiers

/// On-device masks computed from the photo with Apple's Vision framework (subject, people, faces) and a color-based
/// sky finder. Nothing leaves the device.
enum AutoMasks {
    enum Failure: LocalizedError {
        case noSubject, noSky, unavailable, unreadable
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The photo couldn't be read for mask detection."

            case .noSubject: return "No clear subject was found in this photo. Try a brush or a radial gradient instead." + AutoMasks.olderSystemNote
            case .noSky: return "No open sky was found along the top of this photo. Paint the area with the brush instead."
            case .unavailable: return "Subject detection isn't available on this device. Use the brush or a gradient instead."
            }
        }
    }

    /// Extra sentence for "nothing found" messages on systems that can only find people.
    static var olderSystemNote: String {
        if #available(iOS 17.0, *) { return "" }
        return " On iOS 16, only people can be detected."
    }

    /// No color management: mask values stay exactly as computed.
    static let maskContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    /// Foreground subject (people, animals, objects). Falls back to person segmentation when needed.
    static func subjectMask(for image: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if #available(iOS 17.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            do {
                try handler.perform([request])
                if let obs = request.results?.first, !obs.allInstances.isEmpty {
                    let buffer = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                    if let cg = grayImage(from: buffer) { return cg }
                }
            } catch {
                // Try person segmentation below.
            }
        }
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .accurate
        person.outputPixelFormat = kCVPixelFormatType_OneComponent8
        do {
            try handler.perform([person])
        } catch {
            throw Failure.unavailable
        }
        guard let buffer = person.results?.first?.pixelBuffer, let cg = grayImage(from: buffer), coverage(cg) > 0.005 else {
            throw Failure.noSubject
        }
        return cg
    }

    static func skyMask(for image: CGImage) throws -> CGImage {
        guard let px = RGBAPixels(image, maxSide: 512), let result = SkyDetector.mask(px),
              let cg = SkyDetector.image(result.mask, width: px.width, height: px.height) else {
            throw Failure.noSky
        }
        return cg
    }

    /// Face rectangles, normalised, top-left origin.
    static func faces(in image: CGImage) -> [NormRect] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNDetectFaceRectanglesRequest()
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).map { face in
            let b = face.boundingBox
            return NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
        }
    }

    static func grayImage(from buffer: CVPixelBuffer) -> CGImage? {
        let ci = CIImage(cvPixelBuffer: buffer)
        return maskContext.createCGImage(ci, from: ci.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }

    /// Share of the mask that is mostly white.
    static func coverage(_ image: CGImage) -> Double {
        guard let px = RGBAPixels(image, maxSide: 128) else { return 0 }
        var on = 0
        for y in 0..<px.height {
            for x in 0..<px.width where px.rgb(x, y).0 > 0.5 { on += 1 }
        }
        return Double(on) / Double(max(1, px.width * px.height))
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func readImage(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
