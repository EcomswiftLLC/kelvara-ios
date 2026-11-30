import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Darwin
import os
@testable import Kelvara

/// Heavy, realistic test photos made at run time from the bundled Pexels samples (no copyrighted test data in the repo):
/// a 48 MP LinearRaw DNG (Apple ProRAW layout), a 48 MP Bayer DNG (camera RAW layout), 48 MP JPEG, 24 MP 16-bit PNG
/// and TIFF, a 70 MP RAW and JPEG for the 60 MP cap, and EXIF-rotated JPEG. Made once per test run and reused.
enum QAFixtures {
    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraQAFixtures", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let context = CIContext(options: [.cacheIntermediates: false])
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let linearSRGB = CGColorSpace(name: CGColorSpace.linearSRGB)!

    static func sampleURL(_ name: String) -> URL {
        SamplePhotos.url(SamplePhotos.Sample(file: name, title: name, credit: ""))!
    }

    /// A bundled sample scaled (Lanczos) to `size`, with fine noise so encoders and noise reduction see real detail.
    static func photo(_ sample: String = "lake-autumn", size: CGSize, noise: Double = 0.02) -> CIImage {
        let src = CIImage(contentsOf: sampleURL(sample), options: [.applyOrientationProperty: true])!
        let sx = size.width / src.extent.width, sy = size.height / src.extent.height
        var img = src.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy,
        ])
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
            .clampedToExtent()
            .cropped(to: CGRect(origin: .zero, size: size))
        if noise > 0 {
            let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: noise, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: noise, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: noise, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -noise / 2, y: -noise / 2, z: -noise / 2, w: 0),
                ])
                .cropped(to: CGRect(origin: .zero, size: size))
            img = grain.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img])
                .cropped(to: CGRect(origin: .zero, size: size))
        }
        return img
    }

    private static func cached(_ name: String, make: (URL) throws -> Void) throws -> URL {
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let tmp = folder.appendingPathComponent("tmp-" + name)
        try? FileManager.default.removeItem(at: tmp)
        try make(tmp)
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }

    // MARK: Ordinary formats

    static func jpeg(width: Int, height: Int, sample: String = "lake-autumn", orientation: Int = 1, gps: Bool = false,
                     iptcCity: String? = nil) throws -> URL {
        let name = "jpeg-\(sample)-\(width)x\(height)-o\(orientation)\(gps ? "-gps" : "")\(iptcCity == nil ? "" : "-iptc").jpg"
        return try cached(name) { url in
            let img = photo(sample, size: CGSize(width: width, height: height))
            guard let cg = context.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: sRGB),
                  let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            var props: [String: Any] = [
                kCGImageDestinationLossyCompressionQuality as String: 0.9,
                kCGImagePropertyOrientation as String: orientation,
                kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "Ecom Swift LLC",
                                                           kCGImagePropertyTIFFModel as String: "QA Camera"],
                kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifFNumber as String: 1.8,
                                                           kCGImagePropertyExifISOSpeedRatings as String: [100],
                                                           kCGImagePropertyExifExposureTime as String: 0.008],
            ]
            if gps {
                props[kCGImagePropertyGPSDictionary as String] = [kCGImagePropertyGPSLatitude as String: 51.5,
                                                                  kCGImagePropertyGPSLatitudeRef as String: "N",
                                                                  kCGImagePropertyGPSLongitude as String: 0.12,
                                                                  kCGImagePropertyGPSLongitudeRef as String: "W"]
            }
            if let iptcCity {
                props[kCGImagePropertyIPTCDictionary as String] = [kCGImagePropertyIPTCCity as String: iptcCity,
                                                                   kCGImagePropertyIPTCCountryPrimaryLocationName as String: "Testland"]
            }
            CGImageDestinationAddImage(dest, cg, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    static func png16(width: Int, height: Int) throws -> URL {
        try cached("png16-\(width)x\(height).png") { url in
            try context.writePNGRepresentation(of: photo("kingfisher", size: CGSize(width: width, height: height)), to: url,
                                               format: .RGBA16, colorSpace: sRGB, options: [:])
        }
    }

    static func png8(width: Int, height: Int) throws -> URL {
        try cached("png8-\(width)x\(height).png") { url in
            try context.writePNGRepresentation(of: photo("street-sign", size: CGSize(width: width, height: height)), to: url,
                                               format: .RGBA8, colorSpace: sRGB, options: [:])
        }
    }

    static func tiff16(width: Int, height: Int) throws -> URL {
        try cached("tiff16-\(width)x\(height).tif") { url in
            try context.writeTIFFRepresentation(of: photo("historic-building", size: CGSize(width: width, height: height)), to: url,
                                                format: .RGBA16, colorSpace: sRGB, options: [:])
        }
    }

    /// Every hue at full and half saturation around a wheel, on mid grey: each colour mixer band has pixels.
    static func colorWheel() throws -> URL {
        try cached("color-wheel.png") { url in
            let wheel = CIFilter(name: "CIHueSaturationValueGradient", parameters: [
                "inputRadius": 400, "inputValue": 0.9, "inputSoftness": 1, "inputDither": 0,
            ])!.outputImage!
            let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            let img = wheel.composited(over: grey).cropped(to: wheel.extent)
            try context.writePNGRepresentation(of: img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY)),
                                               to: url, format: .RGBA8, colorSpace: sRGB, options: [:])
        }
    }

    /// HEIC written by Core Image on the simulator, or nil when this simulator can't encode HEIC.
    static func heic(width: Int, height: Int) -> URL? {
        try? cached("heic-\(width)x\(height).heic") { url in
            try context.writeHEIFRepresentation(of: photo("tabby-cat", size: CGSize(width: width, height: height)), to: url,
                                                format: .RGBA8, colorSpace: sRGB, options: [:])
        }
    }

    /// The committed 12 MP HEIC (made with libheif from a Pexels sample), rotated like an iPhone portrait shot.
    static var heicFixture: URL {
        get throws { try XCTUnwrap(Bundle(for: QAFixtureBundleToken.self).url(forResource: "heic-12mp-orient6", withExtension: "heic")) }
    }

    // MARK: DNG

    enum DNGLayout { case linearRGB, bayerRGGB }

    static func dng(width: Int, height: Int, layout: DNGLayout, sample: String = "lake-autumn") throws -> URL {
        let name = "dng-\(layout == .linearRGB ? "linear" : "bayer")-\(sample)-\(width)x\(height).dng"
        return try cached(name) { url in
            try DNGWriter.write(photo(sample, size: CGSize(width: width, height: height), noise: 0.015),
                                width: width, height: height, layout: layout, to: url)
        }
    }

    static func megapixels(of url: URL) -> Double {
        guard let size = pixelSize(of: url) else { return 0 }
        return Double(size.width * size.height) / 1_000_000
    }

    static func properties(of url: URL) -> [String: Any] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return [:] }
        return props
    }

    static func pixelSize(of url: URL) -> CGSize? {
        let p = properties(of: url)
        guard let w = p[kCGImagePropertyPixelWidth as String] as? Int, let h = p[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    static func typeIdentifier(of url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceGetType(src) as String?
    }

    /// Fully decodes the file (every pixel) and returns its mean sRGB value, or nil when it doesn't decode.
    static func decodedMean(of url: URL, maxSide: Int = 512) -> Double? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxSide,
              ] as CFDictionary),
              let px = RGBAPixels(cg, maxSide: maxSide) else { return nil }
        var sum = 0.0
        for y in 0..<px.height { for x in 0..<px.width { sum += px.luma(x, y) } }
        return sum / Double(px.width * px.height)
    }
}

final class QAFixtureBundleToken {}

/// Writes uncompressed 16-bit DNG files: LinearRaw (what Apple ProRAW stores) or a Bayer RGGB mosaic (what most camera
/// RAW files store). The "camera" is linear sRGB, described to the decoder by an XYZ to RGB colour matrix.
enum DNGWriter {
    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let bytes: Data
    }

    static func write(_ image: CIImage, width: Int, height: Int, layout: QAFixtures.DNGLayout, to url: URL) throws {
        let spp = layout == .linearRGB ? 3 : 1
        let dataBytes = width * height * spp * 2
        var entries: [Entry] = []
        func le<T: FixedWidthInteger>(_ values: [T]) -> Data {
            var d = Data()
            for v in values { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            return d
        }
        func short(_ tag: UInt16, _ v: [UInt16]) { entries.append(Entry(tag: tag, type: 3, count: UInt32(v.count), bytes: le(v))) }
        func long(_ tag: UInt16, _ v: [UInt32]) { entries.append(Entry(tag: tag, type: 4, count: UInt32(v.count), bytes: le(v))) }
        func byte(_ tag: UInt16, _ v: [UInt8]) { entries.append(Entry(tag: tag, type: 1, count: UInt32(v.count), bytes: Data(v))) }
        func ascii(_ tag: UInt16, _ s: String) {
            let d = Data(s.utf8) + Data([0])
            entries.append(Entry(tag: tag, type: 2, count: UInt32(d.count), bytes: d))
        }
        func rational(_ tag: UInt16, _ v: [Double], signed: Bool) {
            var d = Data()
            for x in v {
                if signed { d += le([Int32((x * 10000).rounded()), Int32(10000)]) } else { d += le([UInt32((x * 10000).rounded()), UInt32(10000)]) }
            }
            entries.append(Entry(tag: tag, type: signed ? 10 : 5, count: UInt32(v.count), bytes: d))
        }

        long(254, [0])
        long(256, [UInt32(width)])
        long(257, [UInt32(height)])
        short(258, Array(repeating: 16, count: spp))
        short(259, [1])
        short(262, [layout == .linearRGB ? 34892 : 32803])
        ascii(271, "Ecom Swift LLC")
        ascii(272, "Kelvara QA camera")
        long(273, [0]) // strip offset, set below
        short(274, [1])
        short(277, [UInt16(spp)])
        long(278, [UInt32(height)])
        long(279, [UInt32(dataBytes)])
        short(284, [1])
        if layout == .bayerRGGB {
            short(33421, [2, 2])
            byte(33422, [0, 1, 1, 2])
        }
        byte(50706, [1, 4, 0, 0])
        byte(50707, [1, 1, 0, 0])
        ascii(50708, "Kelvara QA camera")
        if layout == .bayerRGGB {
            byte(50710, [0, 1, 2])
            short(50711, [1])
        }
        long(50714, Array(repeating: 0, count: spp))
        long(50717, Array(repeating: 65535, count: spp))
        rational(50721, [3.2406, -1.5372, -0.4986, -0.9689, 1.8758, 0.0415, 0.0557, -0.2040, 1.0570], signed: true)
        rational(50728, [1, 1, 1], signed: false)
        rational(50730, [0], signed: true)
        short(50778, [21])
        entries.sort { $0.tag < $1.tag }

        let ifdSize = 2 + entries.count * 12 + 4
        let extraStart = 8 + ifdSize
        var extra = Data()
        var offsets: [UInt16: Int] = [:]
        for e in entries where e.bytes.count > 4 {
            offsets[e.tag] = extraStart + extra.count
            extra += e.bytes
            if e.bytes.count % 2 == 1 { extra.append(0) }
        }
        let dataOffset = extraStart + extra.count
        var header = Data([0x49, 0x49, 0x2A, 0x00]) + le([UInt32(8)])
        header += le([UInt16(entries.count)])
        for e in entries {
            header += le([e.tag, e.type]) + le([e.count])
            if e.tag == 273 {
                header += le([UInt32(dataOffset)])
            } else if let off = offsets[e.tag] {
                header += le([UInt32(off)])
            } else {
                var b = e.bytes
                while b.count < 4 { b.append(0) }
                header += b
            }
        }
        header += le([UInt32(0)])
        header += extra
        precondition(header.count == dataOffset)

        FileManager.default.createFile(atPath: url.path, contents: header)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()

        // Pixels in bands of rows, rendered in linear light, so even 70 MP never needs one big bitmap.
        let band = 256
        var rng: UInt64 = 0x9E3779B97F4A7C15
        var y0 = 0
        while y0 < height {
            let rows = min(band, height - y0)
            var rgba = [UInt16](repeating: 0, count: width * rows * 4)
            let bounds = CGRect(x: 0, y: CGFloat(height - y0 - rows), width: CGFloat(width), height: CGFloat(rows))
            rgba.withUnsafeMutableBytes { raw in
                QAFixtures.context.render(image, toBitmap: raw.baseAddress!, rowBytes: width * 8, bounds: bounds,
                                          format: .RGBA16, colorSpace: QAFixtures.linearSRGB)
            }
            var out = [UInt16](repeating: 0, count: width * rows * spp)
            for r in 0..<rows {
                for x in 0..<width {
                    let i = (r * width + x) * 4
                    if spp == 3 {
                        let o = (r * width + x) * 3
                        out[o] = rgba[i]; out[o + 1] = rgba[i + 1]; out[o + 2] = rgba[i + 2]
                    } else {
                        let y = y0 + r
                        let channel = (y % 2 == 0) ? (x % 2 == 0 ? 0 : 1) : (x % 2 == 0 ? 1 : 2)
                        // Sensor-like noise (xorshift), a little stronger in the shadows' relative terms.
                        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
                        let n = Int(rng % 801) - 400
                        out[r * width + x] = UInt16(clamping: Int(rgba[i + channel]) + n)
                    }
                }
            }
            let data = out.withUnsafeBufferPointer { Data(buffer: $0) }
            try handle.write(contentsOf: data)
            y0 += rows
        }
    }
}

/// Samples this process's physical memory footprint (what iOS uses to decide when to end an app) in the background.
final class MemorySampler {
    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    private let lock = NSLock()
    private var peak: UInt64
    private var running = true
    let base: UInt64
    private let thread: Thread

    init() {
        let start = MemorySampler.footprint()
        base = start
        peak = start
        var weakSelf: MemorySampler?
        thread = Thread { while let s = weakSelf, s.isRunning { s.sample(); usleep(15_000) } }
        weakSelf = self
        thread.start()
    }

    private var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    private func sample() {
        let now = MemorySampler.footprint()
        lock.lock()
        if now > peak { peak = now }
        lock.unlock()
    }

    /// Stops sampling. Returns the peak above the starting footprint, in MB.
    @discardableResult
    func stop(_ label: String) -> Double {
        sample()
        lock.lock()
        running = false
        let p = peak
        lock.unlock()
        let deltaMB = Double(p > base ? p - base : 0) / 1_048_576
        let line = String(format: "MEMORY %@: start %.0f MB, peak %.0f MB, peak above start %.0f MB, os_proc_available_memory %.0f MB",
                          label, Double(base) / 1_048_576, Double(p) / 1_048_576, deltaMB, Double(os_proc_available_memory()) / 1_048_576)
        print(line)
        QAReport.add(line)
        return deltaMB
    }
}

/// Lines collected for the QA report artifact (memory, timings, simulator limits).
enum QAReport {
    private static let lock = NSLock()
    static let url = FileManager.default.temporaryDirectory.appendingPathComponent("kelvara-qa-report.txt")

    static func add(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        let text = line + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            h.closeFile()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func time<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let t0 = Date()
        let v = try work()
        let line = String(format: "TIME %@: %.2f s", label, Date().timeIntervalSince(t0))
        print(line)
        add(line)
        return v
    }
}
