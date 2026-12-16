import SwiftUI
import UIKit

// The finishing tools that sit on top of a developed photo: text, stickers, drawing, blur, cut-out and frame.
// Colors are stored as plain 0xRRGGBB values so states stay Equatable and cheap.

extension Color {
    /// 0xRRGGBB of a SwiftUI color (alpha ignored).
    var hexValue: UInt32 {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

extension UInt32 {
    /// Perceived brightness 0...1 of a 0xRRGGBB color.
    var luminance: Double {
        let r = Double((self >> 16) & 0xFF) / 255
        let g = Double((self >> 8) & 0xFF) / 255
        let b = Double(self & 0xFF) / 255
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

/// Colors offered by text, stickers, drawing, backgrounds and frames.
enum Swatches {
    static let colors: [UInt32] = [
        0xFFFFFF, 0x111111, 0xE9B872, 0xE5534B, 0xF2A33A, 0xF6D860, 0x5CB85C, 0x3FA7D6, 0x7A5CFA, 0xF08FC0,
    ]

    /// Spoken name of a swatch, so VoiceOver says "Amber" and not a hex code.
    static func name(for hex: UInt32) -> String {
        switch hex {
        case 0xFFFFFF: return "White"
        case 0x111111: return "Black"
        case 0xE9B872: return "Amber"
        case 0xE5534B: return "Red"
        case 0xF2A33A: return "Orange"
        case 0xF6D860: return "Yellow"
        case 0x5CB85C: return "Green"
        case 0x3FA7D6: return "Blue"
        case 0x7A5CFA: return "Purple"
        case 0xF08FC0: return "Pink"
        default: return "Custom color"
        }
    }
}

// MARK: - Background (cut-out) and frame

enum BackgroundMode: String, CaseIterable, Identifiable {
    case original, transparent, color, blur, mono
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .transparent: return "Transparent"
        case .color: return "Color"
        case .blur: return "Blur"
        case .mono: return "Black and white"
        }
    }
}

struct BackgroundState: Equatable {
    var mode: BackgroundMode = .original
    var colorHex: UInt32 = 0xFFFFFF
}

enum FrameFit: String, CaseIterable, Identifiable {
    case off, square, portrait45, story, landscape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "No canvas"
        case .square: return "1:1"
        case .portrait45: return "4:5"
        case .story: return "9:16"
        case .landscape: return "16:9"
        }
    }

    var aspect: CGFloat? {
        switch self {
        case .off: return nil
        case .square: return 1
        case .portrait45: return 4.0 / 5.0
        case .story: return 9.0 / 16.0
        case .landscape: return 16.0 / 9.0
        }
    }
}

struct FrameState: Equatable {
    var fit: FrameFit = .off
    var blurFill: Bool = true
    var fillHex: UInt32 = 0x111111
    /// Border thickness, percent of the shorter side.
    var border: Double = 0
    var borderHex: UInt32 = 0xFFFFFF

    var isIdentity: Bool { self == FrameState() }
}

// MARK: - Overlays

enum FontChoice: String, CaseIterable, Identifiable {
    case serif, sans, rounded, mono, didot, futura, copperplate, script, georgia, marker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .serif: return "Serif"
        case .sans: return "Sans"
        case .rounded: return "Rounded"
        case .mono: return "Mono"
        case .didot: return "Didot"
        case .futura: return "Futura"
        case .copperplate: return "Copperplate"
        case .script: return "Script"
        case .georgia: return "Georgia"
        case .marker: return "Marker"
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        func system(_ design: UIFontDescriptor.SystemDesign, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let descriptor = base.fontDescriptor.withDesign(design) { return UIFont(descriptor: descriptor, size: size) }
            return base
        }
        switch self {
        case .serif: return system(.serif, .semibold)
        case .sans: return UIFont.systemFont(ofSize: size, weight: .bold)
        case .rounded: return system(.rounded, .bold)
        case .mono: return system(.monospaced, .semibold)
        case .didot: return UIFont(name: "Didot-Bold", size: size) ?? system(.serif, .bold)
        case .futura: return UIFont(name: "Futura-Medium", size: size) ?? UIFont.systemFont(ofSize: size, weight: .medium)
        case .copperplate: return UIFont(name: "Copperplate-Bold", size: size) ?? system(.serif, .bold)
        case .script: return UIFont(name: "SnellRoundhand-Bold", size: size) ?? system(.serif, .semibold)
        case .georgia: return UIFont(name: "Georgia-Bold", size: size) ?? system(.serif, .bold)
        case .marker: return UIFont(name: "MarkerFelt-Wide", size: size) ?? system(.rounded, .heavy)
        }
    }
}

enum TextBackground: String, CaseIterable, Identifiable {
    case none, box, pill
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "No plate"
        case .box: return "Box"
        case .pill: return "Pill"
        }
    }
}

struct TextStyle: Equatable {
    var text: String = "Your text"
    var font: FontChoice = .serif
    var colorHex: UInt32 = 0xFFFFFF
    /// Fraction of the canvas width.
    var size: Double = 0.09
    var background: TextBackground = .none
    var shadow: Bool = true
}

struct SymbolStyle: Equatable {
    var name: String
    var colorHex: UInt32 = 0xFFFFFF
}

enum OverlayContent: Equatable {
    case text(TextStyle)
    case emoji(String)
    case symbol(SymbolStyle)
}

struct Overlay: Identifiable, Equatable {
    var id = UUID()
    var content: OverlayContent
    /// Center in unit coordinates of the canvas (origin top left).
    var center: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var scale: CGFloat = 1
    /// Radians, clockwise.
    var rotation: Double = 0
}

// MARK: - Strokes

enum PenKind: String, CaseIterable, Identifiable {
    case pen, marker, neon
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pen: return "Pen"
        case .marker: return "Marker"
        case .neon: return "Neon"
        }
    }
}

struct DrawStroke: Identifiable, Equatable {
    var id = UUID()
    var points: [CGPoint]
    var colorHex: UInt32
    /// Fraction of the canvas width.
    var width: Double
    var kind: PenKind
}

enum BlurMode: String, CaseIterable, Identifiable {
    case blur, pixelate, smooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .blur: return "Blur"
        case .pixelate: return "Pixelate"
        case .smooth: return "Smooth"
        }
    }
}

struct BlurStroke: Identifiable, Equatable {
    var id = UUID()
    /// Fractions of the SOURCE picture (before the frame), origin top left. See `StrokeSpace`.
    var points: [CGPoint]
    /// Fraction of the shorter side of the source picture.
    var width: Double
    var mode: BlurMode
}

// MARK: - The whole design

struct DesignState: Equatable {
    var background = BackgroundState()
    var frame = FrameState()
    var blurStrength: Double = 60
    var blurs: [BlurStroke] = []
    var overlays: [Overlay] = []
    var strokes: [DrawStroke] = []

    var hasOverlays: Bool { !overlays.isEmpty || !strokes.isEmpty }
}

enum DesignTool: String, CaseIterable, Identifiable {
    case text, stickers, draw, blur, cutout, frame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "Text"
        case .stickers: return "Stickers"
        case .draw: return "Draw"
        case .blur: return "Blur"
        case .cutout: return "Cut out"
        case .frame: return "Frame"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "textformat"
        case .stickers: return "face.smiling"
        case .draw: return "pencil.tip"
        case .blur: return symbolCompat("circle.dotted.and.circle", else: "circle.dotted")
        case .cutout: return "person.crop.circle.dashed"
        case .frame: return "square.dashed"
        }
    }
}
