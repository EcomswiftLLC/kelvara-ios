import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
import PhotosUI

// MARK: - Formats

enum OutputFormat: String, CaseIterable, Identifiable {
    case jpeg, heic, png, tiff

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tif"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        }
    }

    /// PNG and TIFF are lossless, so a quality value does nothing for them.
    var usesQuality: Bool { self == .jpeg || self == .heic }

    var detail: String {
        switch self {
        case .jpeg: return "Opens everywhere."
        case .png: return "Lossless, larger files."
        case .heic: return "Small files with fine quality."
        case .tiff: return "Lossless, for print and further editing."
        }
    }

    /// HEIC encoding is available on every supported device, but the check keeps the picker honest.
    static var available: [OutputFormat] { exportFormats.filter { $0 != .tiff } }

    /// The export sheets offer the same formats as the photo editor's, TIFF included.
    static var exportFormats: [OutputFormat] {
        let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return allCases.filter { supported.contains($0.utType.identifier) }
    }
}

// MARK: - A photo that has been read from the library

struct LoadedPhoto: Identifiable {
    let id = UUID()
    /// Decoded pixels when the photo was loaded eagerly (single-photo screens). Batch tools leave this empty and decode on demand,
    /// so twenty photos never sit in memory as twenty large bitmaps at once.
    private let storedImage: CGImage?
    /// The bytes the person picked, untouched.
    let originalData: Data
    /// Metadata dictionary of the original file (EXIF, GPS, TIFF ...).
    let properties: [String: Any]
    let name: String
    /// Upright pixel size of `image` (EXIF orientation applied, capped to the size the caller asked for).
    let pixelSize: CGSize
    /// Upright pixel size of the file as it was picked, before any cap. Equal to `pixelSize` unless the photo was scaled down.
    let fullPixelSize: CGSize
    private let maxPixel: Int

    init(image: CGImage, originalData: Data, properties: [String: Any], name: String, fullPixelSize: CGSize? = nil) {
        storedImage = image
        self.originalData = originalData
        self.properties = properties
        self.name = name
        pixelSize = CGSize(width: image.width, height: image.height)
        self.fullPixelSize = fullPixelSize ?? CGSize(width: image.width, height: image.height)
        maxPixel = max(image.width, image.height)
    }

    init(lazyData: Data, properties: [String: Any], name: String, pixelSize: CGSize, maxPixel: Int, fullPixelSize: CGSize? = nil) {
        storedImage = nil
        originalData = lazyData
        self.properties = properties
        self.name = name
        self.pixelSize = pixelSize
        self.fullPixelSize = fullPixelSize ?? pixelSize
        self.maxPixel = maxPixel
    }

    /// Upright pixels (EXIF orientation already applied), or nil when a lazily loaded file can no longer be decoded.
    /// For lazily loaded photos this decodes the file each time it is read, so call it once per job, off the main thread,
    /// and treat nil as a failed photo. It must never turn into an empty picture that gets exported.
    var decodedImage: CGImage? {
        if let storedImage { return storedImage }
        return PhotoLoader.decode(originalData, maxPixel: maxPixel)
    }

    /// Upright pixels for photos that were loaded eagerly (single-photo screens). Prefer `decodedImage` anywhere a failure
    /// must be reported; this one falls back to a single transparent pixel, which is only safe for on-screen drawing.
    var image: CGImage { decodedImage ?? PhotoLoader.blank }

    /// A small copy for lists, decoded straight from the file data at the small size (cheap, no full-size bitmap).
    func thumbnail(maxPixel limit: Int) -> CGImage? {
        if let storedImage { return ImageCodec.scaled(storedImage, maxPixel: limit) }
        return PhotoLoader.decode(originalData, maxPixel: min(limit, maxPixel))
    }

    var originalBytes: Int { originalData.count }
    var uiImage: UIImage { UIImage(cgImage: image) }

    /// True when the pixels this app works with are fewer than the pixels in the picked file.
    var isDownscaled: Bool {
        max(fullPixelSize.width, fullPixelSize.height) > max(pixelSize.width, pixelSize.height) + 0.5
    }

    /// "4096 × 3072", or "4096 × 3072, scaled down from 8064 × 6048" when the app works on a smaller copy.
    var sizeText: String {
        let now = "\(Int(pixelSize.width.rounded())) \u{00D7} \(Int(pixelSize.height.rounded()))"
        guard isDownscaled else { return now }
        return "\(now), scaled down from \(Int(fullPixelSize.width.rounded())) \u{00D7} \(Int(fullPixelSize.height.rounded()))"
    }

    /// Label for the editor's top export size, which never claims "original" for a scaled-down copy.
    var fullSizeChipTitle: String {
        guard isDownscaled else { return "Full size" }
        return "Up to \(Int(max(pixelSize.width, pixelSize.height).rounded())) px"
    }
}

enum PhotoLoader {
    /// Longest side the batch tools (Compress, Convert, Resize, Watermark) work on. Larger photos are scaled down to this.
    static let batchMaxPixel = 4096
    /// Longest side the collage works on.
    static let collageMaxPixel = 3072
    /// Longest side the text, sticker and cut-out editor opens.
    static let editorMaxPixel = 6144

    /// Upright pixel size from a file's property dictionary (EXIF orientation applied), before any cap.
    static func uprightSize(from props: [String: Any]) -> CGSize? {
        guard let width = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 && orientation <= 8 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// A single transparent pixel, only used by `LoadedPhoto.image` for on-screen drawing. Never exported.
    static let blank: CGImage = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }()

    /// Reads a picked item. Returns nil if the data cannot be decoded as an image.
    static func load(_ item: PhotosPickerItem, maxPixel: Int = 4096, name: String? = nil, lazy: Bool = false) async -> LoadedPhoto? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        if lazy { return loadLazy(data: data, maxPixel: maxPixel, name: name ?? "Photo") }
        return load(data: data, maxPixel: maxPixel, name: name ?? "Photo")
    }

    static func decode(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func load(data: Data, maxPixel: Int = 4096, name: String = "Photo") -> LoadedPhoto? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = decode(data, maxPixel: maxPixel) else { return nil }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        return LoadedPhoto(image: image, originalData: data, properties: props, name: name, fullPixelSize: uprightSize(from: props))
    }

    /// Reads only the header: the pixels are decoded later, one photo at a time, when a tool processes it.
    static func loadLazy(data: Data, maxPixel: Int = 4096, name: String = "Photo") -> LoadedPhoto? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let full = uprightSize(from: props) else { return nil }
        var size = full
        let longest = max(size.width, size.height)
        if longest > Double(maxPixel) {
            let ratio = Double(maxPixel) / longest
            size = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        }
        return LoadedPhoto(lazyData: data, properties: props, name: name, pixelSize: size, maxPixel: maxPixel, fullPixelSize: full)
    }
}

/// Holds the photos a tool is working on and loads picker items in the background.
@MainActor
final class PhotoSelection: ObservableObject {
    @Published var photos: [LoadedPhoto] = []
    @Published var isLoading = false
    @Published var failedCount = 0

    func load(_ items: [PhotosPickerItem], maxPixel: Int = 4096, append: Bool = false, lazy: Bool = true) async {
        guard !items.isEmpty else { return }
        isLoading = true
        failedCount = 0
        var result: [LoadedPhoto] = append ? photos : []
        for item in items {
            if let photo = await PhotoLoader.load(item, maxPixel: maxPixel, name: "Photo \(result.count + 1)", lazy: lazy) {
                result.append(photo)
            } else {
                failedCount += 1
            }
        }
        photos = result
        isLoading = false
    }

    /// Photos from the Kelvara library, from Files or the bundled samples.
    func add(_ inputs: [ToolPhoto], maxPixel: Int = 4096, lazy: Bool = true) {
        failedCount = 0
        var result: [LoadedPhoto] = []
        for input in inputs {
            let photo = lazy ? PhotoLoader.loadLazy(data: input.data, maxPixel: maxPixel, name: input.name)
                : PhotoLoader.load(data: input.data, maxPixel: maxPixel, name: input.name)
            if let photo { result.append(photo) } else { failedCount += 1 }
        }
        photos = result
    }

    func remove(_ id: UUID) { photos.removeAll { $0.id == id } }
    func clear() { photos = []; failedCount = 0 }
}

// MARK: - Encoding and resizing

enum ImageCodec {
    /// Encodes pixels as a file. `properties` are copied into the file (without orientation, because pixels are already upright).
    static func encode(
        _ image: CGImage,
        format: OutputFormat,
        quality: Double = 0.9,
        properties: [String: Any]? = nil
    ) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            return nil
        }
        // JPEG has no transparency, so transparent pixels would turn black. Put them on white instead.
        let image = format == .jpeg ? flattenedOnWhite(image) : image
        var options: [CFString: Any] = [:]
        if let properties {
            for (key, value) in sanitized(properties) { options[key as CFString] = value }
        }
        if format.usesQuality {
            options[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.01, quality))
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// Draws a picture with transparency onto an opaque white background. Opaque pictures are returned unchanged.
    static func flattenedOnWhite(_ image: CGImage) -> CGImage {
        guard hasAlpha(image) else { return image }
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        guard let ctx = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage() ?? image
    }

    /// Removes keys that no longer describe the exported pixels.
    static func sanitized(_ properties: [String: Any]) -> [String: Any] {
        var result = properties
        for key in [
            kCGImagePropertyOrientation as String,
            kCGImagePropertyPixelWidth as String,
            kCGImagePropertyPixelHeight as String,
            kCGImagePropertyDepth as String,
            kCGImagePropertyHasAlpha as String,
            kCGImagePropertyColorModel as String,
            kCGImagePropertyProfileName as String,
        ] {
            result.removeValue(forKey: key)
        }
        for dictionaryKey in [kCGImagePropertyTIFFDictionary as String, kCGImagePropertyExifDictionary as String] {
            if var inner = result[dictionaryKey] as? [String: Any] {
                inner.removeValue(forKey: kCGImagePropertyTIFFOrientation as String)
                inner.removeValue(forKey: kCGImagePropertyExifPixelXDimension as String)
                inner.removeValue(forKey: kCGImagePropertyExifPixelYDimension as String)
                result[dictionaryKey] = inner
            }
        }
        return result
    }

    /// The camera makers' private "maker note" dictionaries. They can hold serial numbers, owner names and positions.
    static let makerNoteDictionaryKeys: [String] = {
        let keys: [CFString] = [
            kCGImagePropertyMakerAppleDictionary, kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary,
            kCGImagePropertyMakerMinoltaDictionary, kCGImagePropertyMakerFujiDictionary, kCGImagePropertyMakerOlympusDictionary,
            kCGImagePropertyMakerPentaxDictionary,
        ]
        return keys.map { $0 as String }
    }()

    /// Fields of the IPTC dictionary that name a place (city, region, country, sub-location).
    static let iptcLocationKeys: [String] = {
        let keys: [CFString] = [
            kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
            kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName,
            kCGImagePropertyIPTCContentLocationCode, kCGImagePropertyIPTCContentLocationName,
        ]
        return keys.map { $0 as String }
    }()

    /// What travels with a saved file. Every save screen offers these two choices, both on to start with.
    static func outgoing(_ properties: [String: Any], keepDetails: Bool, removePrivate: Bool) -> [String: Any] {
        guard keepDetails else { return [:] }
        return removePrivate ? privacySafe(properties) : sanitized(properties)
    }

    /// Metadata without any place: the GPS dictionary and the place names inside IPTC. Everything else is kept.
    static func removingLocation(_ properties: [String: Any]) -> [String: Any] {
        var result = properties
        result.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        let iptcKey = kCGImagePropertyIPTCDictionary as String
        if var iptc = result[iptcKey] as? [String: Any] {
            for key in iptcLocationKeys { iptc.removeValue(forKey: key) }
            result[iptcKey] = iptc
        }
        return result
    }

    /// Metadata with the details that identify a person, a device or a place removed: GPS and IPTC places, the whole IPTC and
    /// maker-note dictionaries, the extra EXIF block (camera and lens serial numbers, owner), the unique image id, comments,
    /// and artist, copyright, description and computer names. The date, camera model and exposure settings stay.
    /// XMP is never copied, because files are written again from their pixels.
    static func privacySafe(_ properties: [String: Any]) -> [String: Any] {
        var result = removingLocation(sanitized(properties))
        for key in makerNoteDictionaryKeys { result.removeValue(forKey: key) }
        result.removeValue(forKey: kCGImagePropertyIPTCDictionary as String)
        result.removeValue(forKey: kCGImagePropertyExifAuxDictionary as String)
        if var exif = result[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            let keys: [CFString] = [
                kCGImagePropertyExifBodySerialNumber, kCGImagePropertyExifLensSerialNumber,
                kCGImagePropertyExifCameraOwnerName, kCGImagePropertyExifUserComment, kCGImagePropertyExifImageUniqueID,
            ]
            for key in keys { exif.removeValue(forKey: key as String) }
            result[kCGImagePropertyExifDictionary as String] = exif
        }
        if var tiff = result[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            let keys: [CFString] = [
                kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFHostComputer,
                kCGImagePropertyTIFFCopyright, kCGImagePropertyTIFFImageDescription,
            ]
            for key in keys { tiff.removeValue(forKey: key as String) }
            result[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var png = result[kCGImagePropertyPNGDictionary as String] as? [String: Any] {
            let keys: [CFString] = [kCGImagePropertyPNGAuthor, kCGImagePropertyPNGDescription, kCGImagePropertyPNGCopyright]
            for key in keys { png.removeValue(forKey: key as String) }
            result[kCGImagePropertyPNGDictionary as String] = png
        }
        return result
    }

    #if DEBUG
    /// True when the metadata still names a place: a GPS position or an IPTC place name. Used by the unit tests.
    static func containsLocation(_ properties: [String: Any]) -> Bool {
        if let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any], !gps.isEmpty { return true }
        if let iptc = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
            return iptcLocationKeys.contains { iptc[$0] != nil }
        }
        return false
    }
    #endif

    static func scaled(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        if width == image.width && height == image.height { return image }
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        let info = hasAlpha(image) ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info
            )
        guard let ctx = context else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Scales so the longer side is at most `maxPixel`. Never enlarges.
    static func scaled(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxPixel, maxPixel > 0 else { return image }
        let ratio = CGFloat(maxPixel) / CGFloat(longest)
        return scaled(image, to: CGSize(width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio))
    }

    /// Finds the best JPEG or HEIC quality whose file is at most `targetBytes`. If even the lowest quality is too large,
    /// the image is scaled down in steps until it fits. Returns the data and the pixel size that was used.
    static func encode(
        _ image: CGImage,
        format: OutputFormat,
        targetBytes: Int,
        properties: [String: Any]? = nil
    ) -> (data: Data, size: CGSize)? {
        guard format.usesQuality else {
            return encode(image, format: format, properties: properties).map { ($0, CGSize(width: image.width, height: image.height)) }
        }
        var current = image
        for _ in 0..<8 {
            var low = 0.05, high = 0.95
            var best: Data?
            for _ in 0..<7 {
                let mid = (low + high) / 2
                guard let data = encode(current, format: format, quality: mid, properties: properties) else { return nil }
                if data.count <= targetBytes { best = data; low = mid } else { high = mid }
            }
            if let best { return (best, CGSize(width: current.width, height: current.height)) }
            guard let smaller = scaled(
                current,
                to: CGSize(width: CGFloat(current.width) * 0.8, height: CGFloat(current.height) * 0.8)
            ), smaller.width > 64 else { break }
            current = smaller
        }
        guard let data = encode(current, format: format, quality: 0.05, properties: properties) else { return nil }
        return (data, CGSize(width: current.width, height: current.height))
    }
}

// MARK: - Sizes for display

enum ByteText {
    static func string(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

// MARK: - Output files

struct ExportItem: Identifiable {
    let id = UUID()
    let data: Data
    let filename: String

    /// Folder for files that are written only so they can be handed to the share sheet.
    static var shareFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ToolShare", isDirectory: true)
    }

    /// Deletes files left over from earlier shares. Call before writing new ones and when the app starts.
    static func clearShareFolder() {
        try? FileManager.default.removeItem(at: shareFolder)
    }

    /// Writes the file to the temporary share folder so it can be shared. Writing a large file takes time, so call this
    /// off the main thread. Old share files are removed by `clearShareFolder()`.
    func temporaryURL() -> URL? {
        do {
            try FileManager.default.createDirectory(at: ExportItem.shareFolder, withIntermediateDirectories: true)
            let url = ExportItem.shareFolder.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func uniqueName(_ base: String, format: OutputFormat) -> String {
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 100_000_000
        return "\(base)-\(stamp).\(format.fileExtension)"
    }
}
