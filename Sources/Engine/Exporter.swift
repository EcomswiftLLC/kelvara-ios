import CoreImage
import ImageIO
import Photos
import UniformTypeIdentifiers

enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case jpeg, heic, png, tiff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .png: return "PNG"
        case .tiff: return "TIFF"
        }
    }
    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        case .tiff: return "tif"
        }
    }
    var isLossy: Bool { self == .jpeg || self == .heic }
    var supportsSixteenBit: Bool { self == .png || self == .tiff }
}

enum ExportColorSpace: String, Codable, CaseIterable, Identifiable {
    case sRGB, displayP3
    var id: String { rawValue }
    var title: String { self == .sRGB ? "sRGB" : "Display P3" }
    var cgSpace: CGColorSpace {
        CGColorSpace(name: self == .sRGB ? CGColorSpace.sRGB : CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    }
}

struct ExportSettings: Codable, Equatable {
    var format: ExportFormat = .jpeg
    /// 0.5...1 for JPEG and HEIC.
    var quality: Double = 0.92
    /// Long edge in pixels; nil keeps the full size.
    var longEdge: Int? = nil
    var keepMetadata = true
    var removeLocation = true
    var colorSpace: ExportColorSpace = .displayP3
    var sixteenBit = false

    static let sizeOptions: [Int?] = [nil, 4096, 2048, 1080]

    static func sizeTitle(_ edge: Int?) -> String {
        guard let edge else { return "Full size" }
        return "\(edge) px"
    }

    private static let key = "kv.exportSettings"

    static func load() -> ExportSettings {
        guard let data = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(ExportSettings.self, from: data) else {
            return ExportSettings()
        }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// Renders projects at export size and writes them with the chosen format and metadata.
enum Exporter {
    enum ExportError: LocalizedError {
        case unreadable
        case encodeFailed(ExportFormat)
        case photosDenied
        case photosFailed
        case cancelled

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The original photo couldn't be read. It may have been removed."
            case .encodeFailed(let f): return "This device couldn't write a \(f.title) file. Choose another format and try again."
            case .photosDenied: return "Kelvara isn't allowed to add photos. Allow it in Settings > Privacy > Photos, or use Share."
            case .photosFailed: return "The photo couldn't be added to your library. Try Share or Save to Files instead."
            case .cancelled: return "Export cancelled."
            }
        }
    }

    static var exportFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    static func clearExports() {
        try? FileManager.default.removeItem(at: exportFolder)
    }

    /// Largest export in pixels. Bigger photos are exported scaled down to this, so a full-size export of a very large
    /// file can't run the device out of memory.
    static let maxPixels: CGFloat = 60_000_000

    /// Output pixel size for the settings (after crop and straightening).
    static func outputSize(for project: Project, settings: ExportSettings) -> CGSize {
        var full = GeometryMath(sourceSize: CGSize(width: project.pixelWidth, height: project.pixelHeight),
                                settings: project.recipe.geometry).outputSize
        if full.width * full.height > maxPixels {
            let s = (maxPixels / (full.width * full.height)).squareRoot()
            full = CGSize(width: (full.width * s).rounded(.down), height: (full.height * s).rounded(.down))
        }
        guard let edge = settings.longEdge else { return full }
        let long = max(full.width, full.height)
        guard CGFloat(edge) < long else { return full }
        let s = CGFloat(edge) / long
        return CGSize(width: (full.width * s).rounded(), height: (full.height * s).rounded())
    }

    /// Metadata to write: the original's camera data without orientation, size or (optionally) location.
    static func metadata(from properties: [String: Any], settings: ExportSettings) -> [String: Any] {
        guard settings.keepMetadata else {
            return [kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFSoftware as String: "Kelvara"]]
        }
        var p = properties
        for key in [kCGImagePropertyOrientation, kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight,
                    kCGImagePropertyDepth, kCGImagePropertyColorModel, kCGImagePropertyProfileName,
                    kCGImagePropertyDNGDictionary, kCGImagePropertyMakerAppleDictionary] {
            p[key as String] = nil
        }
        if settings.removeLocation {
            p[kCGImagePropertyGPSDictionary as String] = nil
            // Place names written by photo software (IPTC) are location too.
            if var iptc = p[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
                for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                            kCGImagePropertyIPTCCountryPrimaryLocationName, kCGImagePropertyIPTCCountryPrimaryLocationCode] {
                    iptc[key as String] = nil
                }
                p[kCGImagePropertyIPTCDictionary as String] = iptc
            }
        }
        var tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation as String] = nil
        tiff[kCGImagePropertyTIFFSoftware as String] = "Kelvara"
        p[kCGImagePropertyTIFFDictionary as String] = tiff
        if var exif = p[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = nil
            exif[kCGImagePropertyExifPixelYDimension as String] = nil
            p[kCGImagePropertyExifDictionary as String] = exif
        }
        return p
    }

    static func fileName(for project: Project, settings: ExportSettings) -> String {
        let base = project.displayName.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        return (base.isEmpty ? "Kelvara" : String(base.prefix(60))) + "." + settings.format.fileExtension
    }

    /// Writes one project to a new file in the export folder and returns its URL.
    static func export(_ project: Project, settings: ExportSettings, store: ProjectStore = .shared,
                       renderer: Renderer = .shared) throws -> URL {
        let source: PhotoSource
        do { source = try PhotoSource(url: store.originalURL(project)) } catch { throw ExportError.unreadable }
        let target = outputSize(for: project, settings: settings)
        let full = GeometryMath(sourceSize: source.size, settings: project.recipe.geometry).outputSize
        let scale = min(1, max(target.width, target.height) / max(full.width, full.height, 1))
        let decodeLong: CGFloat? = scale >= 0.999 ? nil : max(source.size.width, source.size.height) * scale
        guard let input = source.image(maxLongSide: decodeLong, recipe: project.recipe, cache: false) else { throw ExportError.unreadable }
        var out = RenderPipeline.shared.render(source: input, recipe: project.recipe, isRAW: source.isRAW,
                                               resources: renderer.resources(for: project, store: store))
        out = out.cropped(to: out.extent.integral)
        out = out.settingProperties(metadata(from: source.properties, settings: settings))

        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
        let folder = exportFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(for: project, settings: settings))
        try write(out, to: url, settings: settings, context: renderer.context)
        return url
    }

    /// Above this many pixels the export renders in bands of rows from the start.
    static let bandedAbovePixels: CGFloat = 24_000_000

    static func write(_ image: CIImage, to url: URL, settings: ExportSettings, context: CIContext) throws {
        let ext = image.extent
        if ext.width * ext.height <= bandedAbovePixels {
            do {
                try writeWhole(image, to: url, settings: settings, context: context)
                return
            } catch {
                try? FileManager.default.removeItem(at: url)
            }
        }
        // A large photo with many edits can need more GPU memory in one pass than the device has (seen with a fully
        // edited 48 MP RAW): bands of rows each need only their own share.
        do {
            try writeBanded(image, to: url, settings: settings, context: context)
        } catch {
            // Last resort, Core Image's CPU renderer: slow, but it needs no GPU memory at all.
            try? FileManager.default.removeItem(at: url)
            try writeBanded(image, to: url, settings: settings, context: cpuContext)
        }
    }

    /// Core Image's CPU renderer with the same working space as the main renderer, for the export fallback.
    static let cpuContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
        .cacheIntermediates: false,
        .useSoftwareRenderer: true,
        .name: "Kelvara export fallback",
    ])

    /// Whether 16-bit output applies: offered for PNG and TIFF up to 50 MP (it doubles the memory).
    static func usesSixteenBit(_ settings: ExportSettings, extent: CGRect) -> Bool {
        settings.sixteenBit && settings.format.supportsSixteenBit && extent.width * extent.height <= 50_000_000
    }

    static func writeWhole(_ image: CIImage, to url: URL, settings: ExportSettings, context: CIContext) throws {
        let space = settings.colorSpace.cgSpace
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options: [CIImageRepresentationOption: Any] = [qualityKey: min(max(settings.quality, 0.3), 1)]
        let deep = usesSixteenBit(settings, extent: image.extent)
        do {
            switch settings.format {
            case .jpeg:
                try context.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: options)
            case .heic:
                try context.writeHEIFRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space, options: options)
            case .png:
                try context.writePNGRepresentation(of: image, to: url, format: deep ? .RGBA16 : .RGBA8, colorSpace: space, options: [:])
            case .tiff:
                try context.writeTIFFRepresentation(of: image, to: url, format: deep ? .RGBA16 : .RGBA8, colorSpace: space, options: [:])
            }
        } catch {
            throw ExportError.encodeFailed(settings.format)
        }
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 > 0 }) == true else {
            throw ExportError.encodeFailed(settings.format)
        }
    }

    /// Renders the picture 256 rows at a time into one bitmap, then encodes it with Image I/O (same metadata and quality).
    static func writeBanded(_ image: CIImage, to url: URL, settings: ExportSettings, context: CIContext) throws {
        let ext = image.extent.integral
        let width = Int(ext.width), height = Int(ext.height)
        guard width > 0, height > 0 else { throw ExportError.encodeFailed(settings.format) }
        let deep = usesSixteenBit(settings, extent: ext)
        let bytesPerPixel = deep ? 8 : 4
        let rowBytes = width * bytesPerPixel
        let space = settings.colorSpace.cgSpace
        guard let data = NSMutableData(length: rowBytes * height) else { throw ExportError.encodeFailed(settings.format) }
        let base = data.mutableBytes
        // About 12 MP per band: each pass re-reads a margin around its rows for the large blurs (clarity, dehaze), so
        // few big bands are much faster than many small ones, and a quarter of a 48 MP photo fits comfortably.
        let band = max(256, min(2048, 12_000_000 / max(width, 1)))
        var top = 0
        while top < height {
            let rows = min(band, height - top)
            // Core Image's origin is the bottom left; the bitmap's first row is the top of the picture.
            let bounds = CGRect(x: ext.minX, y: ext.maxY - CGFloat(top + rows), width: ext.width, height: CGFloat(rows))
            // Core Image does not report a failed render (it only logs it), so a few pixels of each band are first set
            // to a value a premultiplied render can never produce (white with zero alpha). Any of them still there
            // afterwards means the band was not drawn, and the export fails instead of saving a blank picture.
            let probes = bandProbes(width: width, rows: rows)
            for (x, y) in probes { markSentinel(base + (top + y) * rowBytes + x * bytesPerPixel, deep: deep) }
            autoreleasepool {
                context.render(image, toBitmap: base + top * rowBytes, rowBytes: rowBytes, bounds: bounds,
                               format: deep ? .RGBA16 : .RGBA8, colorSpace: space)
            }
            for (x, y) in probes where isSentinel(base + (top + y) * rowBytes + x * bytesPerPixel, deep: deep) {
                throw ExportError.encodeFailed(settings.format)
            }
            top += rows
        }
        let info: CGBitmapInfo = deep
            ? CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
            : CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: data),
              let cg = CGImage(width: width, height: height, bitsPerComponent: deep ? 16 : 8, bitsPerPixel: bytesPerPixel * 8,
                               bytesPerRow: rowBytes, space: space, bitmapInfo: info, provider: provider, decode: nil,
                               shouldInterpolate: false, intent: .defaultIntent) else {
            throw ExportError.encodeFailed(settings.format)
        }
        let type: UTType = [.jpeg: .jpeg, .heic: .heic, .png: .png, .tiff: .tiff][settings.format] ?? .jpeg
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ExportError.encodeFailed(settings.format)
        }
        var props = image.properties
        if settings.format == .jpeg || settings.format == .heic {
            props[kCGImageDestinationLossyCompressionQuality as String] = min(max(settings.quality, 0.3), 1)
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 > 0 }) == true else {
            throw ExportError.encodeFailed(settings.format)
        }
    }

    static func bandProbes(width: Int, rows: Int) -> [(Int, Int)] {
        let xs = Set((0..<9).map { min(width - 1, $0 * (width - 1) / 8) })
        let ys = Set([0, rows / 2, rows - 1])
        return xs.flatMap { x in ys.map { (x, $0) } }
    }

    static func markSentinel(_ p: UnsafeMutableRawPointer, deep: Bool) {
        let n = deep ? 8 : 4
        let alpha = deep ? 6 : 3
        for i in 0..<n { p.storeBytes(of: i >= alpha ? 0 : 0xFF, toByteOffset: i, as: UInt8.self) }
    }

    static func isSentinel(_ p: UnsafeMutableRawPointer, deep: Bool) -> Bool {
        let n = deep ? 8 : 4
        let alpha = deep ? 6 : 3
        for i in 0..<n where p.load(fromByteOffset: i, as: UInt8.self) != (i >= alpha ? 0 : 0xFF) { return false }
        return true
    }

    /// Adds files to the photo library (add-only access: Kelvara never reads the library this way).
    static func saveToPhotos(_ urls: [URL]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosDenied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: url, options: nil)
                }
            }
        } catch {
            throw ExportError.photosFailed
        }
    }
}
