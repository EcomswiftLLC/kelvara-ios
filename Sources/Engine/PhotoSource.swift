import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

/// The untouched original of a project and how to read it at any size.
///
/// RAW and ProRAW (DNG) files are developed by Core Image's RAW decoder (`CIRAWFilter`): exposure, white balance, the
/// camera's lens profile and noise reduction run in the decoder on the raw data. Other files are read with Image I/O.
/// Large photos are never decoded at full size for editing: the editor works on a proxy, only export reads every pixel.
final class PhotoSource {
    let url: URL
    let isRAW: Bool
    /// Pixel size after orientation.
    let size: CGSize
    /// As-shot white balance of a RAW file, if the decoder reports one.
    let asShotTemperature: Double?
    let asShotTint: Double?
    let lensCorrectionSupported: Bool
    let properties: [String: Any]

    private let lock = NSLock()
    private var proxyCache: [Int: CIImage] = [:]
    /// Developed RAW previews, keyed by the decoder settings and size. A slider that does not change the decoder
    /// (curves, masks, colour grading...) reuses the developed bitmap instead of decoding the raw data again.
    private var rawCache: [RawKey: CIImage] = [:]
    private var rawOrder: [RawKey] = []

    struct RawKey: Hashable {
        var long: Int
        var draft: Bool
        var exposure: Double
        var temperature: Double
        var tint: Double
        var lens: Bool
        var noiseLuminance: Double
        var noiseColor: Double
    }

    /// Renders developed RAW previews to half-float bitmaps (keeps highlight headroom).
    private static let developContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
        .cacheIntermediates: false,
    ])

    enum LoadError: LocalizedError {
        case unreadable
        var errorDescription: String? { "This file can't be opened as a photo." }
    }

    init(url: URL) throws {
        self.url = url
        let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
        properties = props
        let typeID = source.flatMap { CGImageSourceGetType($0) as String? } ?? ""
        let type = UTType(typeID) ?? UTType(filenameExtension: url.pathExtension)
        let rawByType = type?.conforms(to: .rawImage) ?? false
        // A file named .dng that isn't one can still give CIRAWFilter an "image": only a real, finite picture counts.
        if rawByType, let raw = CIRAWFilter(imageURL: url), let out = raw.outputImage,
           !out.extent.isInfinite, !out.extent.isNull, out.extent.width >= 16, out.extent.height >= 16 {
            isRAW = true
            size = out.extent.size
            asShotTemperature = Double(raw.neutralTemperature)
            asShotTint = Double(raw.neutralTint)
            lensCorrectionSupported = raw.isLensCorrectionSupported
        } else {
            isRAW = false
            asShotTemperature = nil
            asShotTint = nil
            lensCorrectionSupported = false
            guard source != nil, let w = props[kCGImagePropertyPixelWidth as String] as? Int,
                  let h = props[kCGImagePropertyPixelHeight as String] as? Int, w > 0, h > 0 else {
                throw LoadError.unreadable
            }
            let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
            size = orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        }
    }

    var megapixels: Double { Double(size.width * size.height) / 1_000_000 }

    /// Developed (RAW) or decoded image with its long side at most `maxLongSide` (nil = full size).
    /// For RAW files the recipe's exposure, white balance, lens profile and noise reduction are applied here.
    /// `cache: false` (export) develops lazily instead of keeping a half-float bitmap of the whole picture: at 60 MP that
    /// bitmap alone would be about 480 MB.
    func image(maxLongSide: CGFloat?, recipe: EditRecipe, draft: Bool = false, cache: Bool = true) -> CIImage? {
        let long = max(size.width, size.height)
        let scale = maxLongSide.map { min(1, $0 / long) } ?? 1
        if isRAW, let maxLongSide, cache {
            let key = RawKey(long: Int(maxLongSide), draft: draft, exposure: recipe.light.exposure, temperature: recipe.color.temperature,
                             tint: recipe.color.tint, lens: recipe.lens.profileCorrection, noiseLuminance: recipe.detail.noiseLuminance,
                             noiseColor: recipe.detail.noiseColor)
            lock.lock()
            if let cached = rawCache[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()
            guard let developed = developRAW(scale: scale, recipe: recipe, draft: draft) else { return nil }
            let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let cg = Self.developContext.createCGImage(developed, from: developed.extent.integral, format: .RGBAh, colorSpace: space) else {
                return developed
            }
            let image = CIImage(cgImage: cg)
            lock.lock()
            rawCache[key] = image
            rawOrder.append(key)
            while rawOrder.count > 2 { rawCache[rawOrder.removeFirst()] = nil }
            lock.unlock()
            return image
        }
        if isRAW {
            return developRAW(scale: scale, recipe: recipe, draft: draft)
        }
        if scale >= 1 {
            return CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        return proxy(maxLongSide: Int(maxLongSide ?? long))
    }

    /// Runs Core Image's RAW decoder with the recipe's exposure, white balance, lens profile and noise reduction.
    private func developRAW(scale: CGFloat, recipe: EditRecipe, draft: Bool) -> CIImage? {
        do {
            guard let raw = CIRAWFilter(imageURL: url) else { return nil }
            raw.scaleFactor = Float(scale)
            raw.isDraftModeEnabled = draft
            raw.exposure = Float(recipe.light.exposure)
            if let t = asShotTemperature {
                raw.neutralTemperature = Float(Self.rawTemperature(asShot: t, adjust: recipe.color.temperature))
            }
            if let tint = asShotTint {
                raw.neutralTint = Float(min(150, max(-150, tint + recipe.color.tint * 1.2)))
            }
            raw.isLensCorrectionEnabled = lensCorrectionSupported && recipe.lens.profileCorrection
            // At 0 the decoder keeps its own camera-tuned noise reduction; the sliders take over above 0.
            if recipe.detail.noiseLuminance > 0 { raw.luminanceNoiseReductionAmount = Float(recipe.detail.noiseLuminance / 100) }
            if recipe.detail.noiseColor > 0 { raw.colorNoiseReductionAmount = Float(recipe.detail.noiseColor / 100) }
            guard let out = raw.outputImage else { return nil }
            return out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
        }
    }

    /// A downsampled, oriented decode (cached). Image I/O decodes straight to the small size, so a 48 MP photo never
    /// needs its full bitmap in memory for editing.
    func proxy(maxLongSide: Int) -> CIImage? {
        lock.lock()
        if let cached = proxyCache[maxLongSide] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxLongSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let image = CIImage(cgImage: cg)
        lock.lock()
        proxyCache[maxLongSide] = image
        if proxyCache.count > 3, let drop = proxyCache.keys.sorted().first(where: { $0 != maxLongSide }) {
            proxyCache[drop] = nil
        }
        lock.unlock()
        return image
    }

    func dropCaches() {
        lock.lock()
        proxyCache.removeAll()
        rawCache.removeAll()
        rawOrder.removeAll()
        lock.unlock()
    }

    /// White balance moves in mireds (even steps to the eye): -100...+100 is about -/+ 120 mired from the as-shot value.
    static func rawTemperature(asShot: Double, adjust: Double) -> Double {
        let mired = 1_000_000 / max(asShot, 1000) - adjust * 1.2
        return min(50_000, max(2000, 1_000_000 / max(mired, 20)))
    }

    /// Short camera line for the info panel, from EXIF/TIFF only ("iPhone 15 Pro, 24 mm, f/1.8, 1/120 s, ISO 80").
    var cameraSummary: String? {
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        var parts: [String] = []
        if let model = tiff?[kCGImagePropertyTIFFModel as String] as? String { parts.append(model) }
        if let focal = exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Double { parts.append("\(Int(focal)) mm") }
        if let f = exif?[kCGImagePropertyExifFNumber as String] as? Double { parts.append(String(format: "f/%.1f", f)) }
        if let t = exif?[kCGImagePropertyExifExposureTime as String] as? Double, t > 0 {
            parts.append(t >= 1 ? String(format: "%.1f s", t) : "1/\(Int((1 / t).rounded())) s")
        }
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first { parts.append("ISO \(iso)") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
