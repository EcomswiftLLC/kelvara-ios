import SwiftUI

/// Every tool outside the photo editor. The Tools screen lists them all, in these groups.
enum AppTool: String, CaseIterable, Identifiable {
    case enhance, cutout, design, collage, idPhoto, watermark, resize, compress, convert, details

    var id: String { rawValue }

    enum Group: String, CaseIterable, Identifiable {
        case improve, create, files
        var id: String { rawValue }
        var title: String {
            switch self {
            case .improve: return "Improve a photo"
            case .create: return "Make something"
            case .files: return "Size, format and privacy"
            }
        }
        var tools: [AppTool] { AppTool.allCases.filter { $0.group == self } }
    }

    var group: Group {
        switch self {
        case .enhance, .cutout: return .improve
        case .design, .collage, .idPhoto, .watermark: return .create
        case .resize, .compress, .convert, .details: return .files
        }
    }

    var title: String {
        switch self {
        case .enhance: return "Enhance"
        case .cutout: return "Remove background"
        case .design: return "Text, stickers and blur"
        case .collage: return "Collage"
        case .idPhoto: return "ID photo"
        case .watermark: return "Watermark"
        case .resize: return "Resize"
        case .compress: return "Compress"
        case .convert: return "Convert"
        case .details: return "Photo details"
        }
    }

    var blurb: String {
        switch self {
        case .enhance:
            return ModelKind.supportedBySystem
                ? "Upscale, unblur, remove noise, colorize and repair old photos"
                : "Unblur, sharpen faces and repair old photos"
        case .cutout: return "Lift the subject onto a color, a blur or a clear background"
        case .design: return "Add words, stickers, drawings and frames, or blur a detail"
        case .collage: return "Two to nine photos in one layout"
        case .idPhoto: return "Passport and visa sizes, with a print sheet"
        case .watermark: return "Your name or logo on many photos at once"
        case .resize: return "Exact pixel sizes and social network presets"
        case .compress: return "Smaller files, by quality or by size"
        case .convert: return "HEIC, JPEG, PNG and TIFF, or photos into one PDF"
        case .details: return "See photo details, remove location and identifying details"
        }
    }

    var symbol: String {
        switch self {
        case .enhance: return "wand.and.stars"
        case .cutout: return "person.crop.circle.dashed"
        case .design: return "textformat"
        case .collage: return "square.grid.2x2"
        case .idPhoto: return "person.text.rectangle"
        case .watermark: return "drop.degreesign"
        case .resize: return "aspectratio"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .convert: return "arrow.triangle.2.circlepath"
        case .details: return "location.slash"
        }
    }
}

/// A photo handed to a tool from somewhere other than the Photos picker: the library, Files or a sample.
struct ToolPhoto: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
}

/// Opening a tool, with the photos it should start with (none: the tool asks).
struct ToolRequest: Identifiable {
    let id = UUID()
    let tool: AppTool
    var photos: [ToolPhoto] = []
}
