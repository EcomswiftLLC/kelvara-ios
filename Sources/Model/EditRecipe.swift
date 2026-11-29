import Foundation
import CoreGraphics

/// A point in normalised image coordinates: (0, 0) is the top-left corner of the oriented source photo, (1, 1) the
/// bottom-right. Retouch spots and masks are stored this way, so they fit the photo at any render size.
struct NormPoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    static let center = NormPoint(0.5, 0.5)

    func distance(to other: NormPoint, aspect: Double) -> Double {
        // Distances are measured in units of the long side, so circles stay circles on any aspect ratio.
        let (sx, sy) = aspect >= 1 ? (1.0, 1.0 / aspect) : (aspect, 1.0)
        let dx = (x - other.x) * sx
        let dy = (y - other.y) * sy
        return (dx * dx + dy * dy).squareRoot()
    }
}

struct NormRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = NormRect(x: 0, y: 0, width: 1, height: 1)

    var isFull: Bool { abs(x) < 1e-6 && abs(y) < 1e-6 && abs(width - 1) < 1e-6 && abs(height - 1) < 1e-6 }

    /// Keeps the rectangle inside the unit square with a minimum size.
    func clamped(minSize: Double = 0.05) -> NormRect {
        var r = self
        r.width = min(max(r.width, minSize), 1)
        r.height = min(max(r.height, minSize), 1)
        r.x = min(max(r.x, 0), 1 - r.width)
        r.y = min(max(r.y, 0), 1 - r.height)
        return r
    }
}

// MARK: - Global adjustment groups

struct LightSettings: Codable, Equatable {
    /// Exposure in stops, -5...+5.
    var exposure: Double = 0
    /// The rest are -100...+100.
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    var texture: Double = 0
    var clarity: Double = 0
    var dehaze: Double = 0
}

struct ColorSettings: Codable, Equatable {
    /// -100 (cooler) ... +100 (warmer). For RAW files this moves the white balance in mireds from the as-shot value.
    var temperature: Double = 0
    /// -100 (green) ... +100 (magenta).
    var tint: Double = 0
    var vibrance: Double = 0
    var saturation: Double = 0
}

struct CurvePoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

enum CurveChannel: String, Codable, CaseIterable, Identifiable {
    case rgb, red, green, blue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rgb: return "RGB"
        case .red: return "Red"
        case .green: return "Green"
        case .blue: return "Blue"
        }
    }
}

struct ToneCurves: Codable, Equatable, Hashable {
    static let identity = [CurvePoint(0, 0), CurvePoint(1, 1)]
    var rgb: [CurvePoint] = ToneCurves.identity
    var red: [CurvePoint] = ToneCurves.identity
    var green: [CurvePoint] = ToneCurves.identity
    var blue: [CurvePoint] = ToneCurves.identity

    subscript(channel: CurveChannel) -> [CurvePoint] {
        get {
            switch channel {
            case .rgb: return rgb
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .rgb: rgb = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    var isIdentity: Bool { CurveChannel.allCases.allSatisfy { ToneCurves.isIdentity(self[$0]) } }

    static func isIdentity(_ points: [CurvePoint]) -> Bool {
        points.allSatisfy { abs($0.x - $0.y) < 1e-6 }
    }
}

enum HSLBandKind: Int, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: Int { rawValue }
    /// Centre hue in degrees.
    var hue: Double {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 225
        case .purple: return 270
        case .magenta: return 315
        }
    }
    var title: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .aqua: return "Aqua"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .magenta: return "Magenta"
        }
    }
}

struct HSLBand: Codable, Equatable, Hashable {
    /// -100...+100 each.
    var hue: Double = 0
    var saturation: Double = 0
    var luminance: Double = 0
    var isNeutral: Bool { hue == 0 && saturation == 0 && luminance == 0 }
}

struct HSLSettings: Codable, Equatable, Hashable {
    var bands: [HSLBand] = Array(repeating: HSLBand(), count: HSLBandKind.allCases.count)

    subscript(kind: HSLBandKind) -> HSLBand {
        get { kind.rawValue < bands.count ? bands[kind.rawValue] : HSLBand() }
        set {
            while bands.count < HSLBandKind.allCases.count { bands.append(HSLBand()) }
            bands[kind.rawValue] = newValue
        }
    }

    var isNeutral: Bool { bands.allSatisfy(\.isNeutral) }
}

struct GradeWheel: Codable, Equatable, Hashable {
    /// 0...360 degrees.
    var hue: Double = 0
    /// 0...100.
    var saturation: Double = 0
    /// -100...+100.
    var luminance: Double = 0
    var isNeutral: Bool { saturation == 0 && luminance == 0 }
}

enum GradeRange: String, Codable, CaseIterable, Identifiable {
    case shadows, midtones, highlights
    var id: String { rawValue }
    var title: String {
        switch self {
        case .shadows: return "Shadows"
        case .midtones: return "Midtones"
        case .highlights: return "Highlights"
        }
    }
}

struct ColorGrading: Codable, Equatable, Hashable {
    var shadows = GradeWheel()
    var midtones = GradeWheel()
    var highlights = GradeWheel()
    /// 0...100: how far each range reaches into its neighbours.
    var blending: Double = 50
    /// -100...+100: moves the split between shadows and highlights.
    var balance: Double = 0

    subscript(range: GradeRange) -> GradeWheel {
        get {
            switch range {
            case .shadows: return shadows
            case .midtones: return midtones
            case .highlights: return highlights
            }
        }
        set {
            switch range {
            case .shadows: shadows = newValue
            case .midtones: midtones = newValue
            case .highlights: highlights = newValue
            }
        }
    }

    var isNeutral: Bool { shadows.isNeutral && midtones.isNeutral && highlights.isNeutral }
}

struct DetailSettings: Codable, Equatable {
    /// 0...150.
    var sharpenAmount: Double = 0
    /// 0.5...3 (relative radius).
    var sharpenRadius: Double = 1
    /// 0...100.
    var noiseLuminance: Double = 0
    var noiseColor: Double = 0
}

struct LensSettings: Codable, Equatable {
    /// RAW only: the camera's own lens profile through the RAW decoder, when the decoder supports the lens.
    var profileCorrection: Bool = true
    /// -100 (fix pincushion) ... +100 (fix barrel).
    var distortion: Double = 0
    /// -100 ... +100: scales the red and blue channels against each other to line up color fringes.
    var chromaticAberration: Double = 0
    /// 0...100: brightens dark corners caused by the lens.
    var vignetteCorrection: Double = 0
}

enum TextureKind: String, Codable, CaseIterable, Identifiable {
    case warmLeak, coolLeak, dust, paper, halation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .warmLeak: return "Warm leak"
        case .coolLeak: return "Cool leak"
        case .dust: return "Dust"
        case .paper: return "Paper"
        case .halation: return "Glow"
        }
    }
}

enum BlendMode: String, Codable, CaseIterable, Identifiable {
    case screen, overlay, softLight, multiply, lighten
    var id: String { rawValue }
    var title: String {
        switch self {
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft light"
        case .multiply: return "Multiply"
        case .lighten: return "Lighten"
        }
    }
}

struct OverlaySettings: Codable, Equatable {
    var texture: TextureKind? = nil
    var blend: BlendMode = .screen
    /// 0...100.
    var opacity: Double = 60
    /// Changes the random layout of generated textures (dust, paper).
    var seed: Int = 7
    var flipped: Bool = false
}

struct EffectsSettings: Codable, Equatable {
    /// -100 (darken edges) ... +100 (lighten edges).
    var vignetteAmount: Double = 0
    /// 0...100: size of the untouched centre.
    var vignetteMidpoint: Double = 50
    /// 0...100.
    var vignetteFeather: Double = 50
    /// 0...100.
    var grainAmount: Double = 0
    var grainSize: Double = 25
}

struct LookSettings: Codable, Equatable {
    /// An imported .cube LUT, by id (see `LUTLibrary`).
    var lutID: String? = nil
    /// 0...100.
    var lutIntensity: Double = 100
    /// The name of the preset applied last, for display only.
    var presetName: String? = nil
    /// White balance shift added by the last built-in look, so the next look replaces it instead of adding to it.
    var presetTemperature: Double = 0
    var presetTint: Double = 0

    init() {}

    enum CodingKeys: String, CodingKey { case lutID, lutIntensity, presetName, presetTemperature, presetTint }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lutID = try c.decodeIfPresent(String.self, forKey: .lutID)
        lutIntensity = try c.decodeIfPresent(Double.self, forKey: .lutIntensity) ?? 100
        presetName = try c.decodeIfPresent(String.self, forKey: .presetName)
        presetTemperature = try c.decodeIfPresent(Double.self, forKey: .presetTemperature) ?? 0
        presetTint = try c.decodeIfPresent(Double.self, forKey: .presetTint) ?? 0
    }
}

enum AspectKind: String, Codable, CaseIterable, Identifiable {
    case free, original, square, fourFive, threeTwo, sixteenNine, nineSixteen
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: return "Free"
        case .original: return "Original"
        case .square: return "1:1"
        case .fourFive: return "4:5"
        case .threeTwo: return "3:2"
        case .sixteenNine: return "16:9"
        case .nineSixteen: return "9:16"
        }
    }
    /// Width / height, nil for free and original (original uses the photo's own ratio).
    var ratio: Double? {
        switch self {
        case .free, .original: return nil
        case .square: return 1
        case .fourFive: return 4.0 / 5.0
        case .threeTwo: return 3.0 / 2.0
        case .sixteenNine: return 16.0 / 9.0
        case .nineSixteen: return 9.0 / 16.0
        }
    }
}

struct GeometrySettings: Codable, Equatable {
    /// Crop in the rotated, straightened frame, normalised.
    var crop: NormRect = .full
    var aspect: AspectKind = .free
    /// Clockwise quarter turns, 0...3.
    var quarterTurns: Int = 0
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false
    /// -45...+45 degrees.
    var straighten: Double = 0

    var isIdentity: Bool {
        crop.isFull && quarterTurns % 4 == 0 && !flipHorizontal && !flipVertical && straighten == 0
    }
}

// MARK: - Retouch

enum RetouchMode: String, Codable, CaseIterable, Identifiable {
    case heal, clone, remove
    var id: String { rawValue }
    var title: String {
        switch self {
        case .heal: return "Heal"
        case .clone: return "Clone"
        case .remove: return "Remove"
        }
    }
    var symbol: String {
        switch self {
        case .heal: return "bandage"
        case .clone: return "square.on.square.dashed"
        case .remove: return "eraser"
        }
    }
}

struct RetouchSpot: Codable, Equatable, Identifiable {
    var id = UUID()
    var mode: RetouchMode
    var center: NormPoint
    /// Where the replacement pixels come from.
    var source: NormPoint
    /// Radius as a fraction of the photo's long side.
    var radius: Double
    /// 0...1: soft edge.
    var feather: Double = 0.5
    /// 0...1.
    var opacity: Double = 1
}

struct RetouchSettings: Codable, Equatable {
    var spots: [RetouchSpot] = []
    /// 0...100: smooths skin inside detected faces only.
    var skinSmoothing: Double = 0
}

// MARK: - Local adjustments

enum MaskKind: String, Codable, CaseIterable, Identifiable {
    case brush, linear, radial, subject, sky, background
    var id: String { rawValue }
    var title: String {
        switch self {
        case .brush: return "Brush"
        case .linear: return "Linear gradient"
        case .radial: return "Radial gradient"
        case .subject: return "Subject"
        case .sky: return "Sky"
        case .background: return "Background"
        }
    }
    var symbol: String {
        switch self {
        case .brush: return "paintbrush.pointed"
        case .linear: return "rectangle.tophalf.inset.filled"
        case .radial: return "circle.dashed.inset.filled"
        case .subject: return "person.crop.rectangle"
        case .sky: return "cloud.sun"
        case .background: return "mountain.2"
        }
    }
    /// Kinds whose base mask is computed from the photo and stored as a file in the project.
    var isAutomatic: Bool { self == .subject || self == .sky || self == .background }
}

struct BrushStroke: Codable, Equatable {
    var points: [NormPoint]
    /// Radius as a fraction of the long side.
    var radius: Double
    /// 0...1.
    var feather: Double = 0.5
    var erase: Bool = false
}

struct LocalAdjustment: Codable, Equatable {
    var exposure: Double = 0       // stops, -4...4
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var temperature: Double = 0
    var tint: Double = 0
    var saturation: Double = 0
    var clarity: Double = 0
    var sharpness: Double = 0      // -100 (soften) ... +100

    var isNeutral: Bool { self == LocalAdjustment() }
}

struct MaskLayer: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var kind: MaskKind
    var inverted: Bool = false
    var visible: Bool = true
    /// 0...1.
    var opacity: Double = 1
    /// Linear: full effect at `start`, none at `end`.
    var start = NormPoint(0.5, 0.15)
    var end = NormPoint(0.5, 0.55)
    /// Radial: centre and radii as fractions of the long side, `feather` 0...1, rotation in degrees.
    var center = NormPoint(0.5, 0.5)
    var radiusX: Double = 0.25
    var radiusY: Double = 0.25
    var rotation: Double = 0
    var feather: Double = 0.5
    /// Added to (or erased from) the base mask; for `.brush` they are the whole mask.
    var strokes: [BrushStroke] = []
    /// File name of the computed mask (subject, sky, background) inside the project's masks folder.
    var autoMaskFile: String? = nil
    var adjust = LocalAdjustment()
}

// MARK: - The recipe

/// Every edit of one photo. Rendering always starts again from the untouched original with this recipe, so editing is
/// non-destructive: nothing is ever baked into the original file.
struct EditRecipe: Codable, Equatable {
    var version: Int = 1
    var light = LightSettings()
    var color = ColorSettings()
    var curves = ToneCurves()
    var hsl = HSLSettings()
    var grading = ColorGrading()
    var detail = DetailSettings()
    var lens = LensSettings()
    var effects = EffectsSettings()
    var look = LookSettings()
    var overlay = OverlaySettings()
    var geometry = GeometrySettings()
    var retouch = RetouchSettings()
    var masks: [MaskLayer] = []

    init() {}

    var isUnedited: Bool { self == EditRecipe() }

    enum CodingKeys: String, CodingKey {
        case version, light, color, curves, hsl, grading, detail, lens, effects, look, overlay, geometry, retouch, masks
    }

    /// Missing groups decode to their defaults, so projects saved by an older version still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        light = try c.decodeIfPresent(LightSettings.self, forKey: .light) ?? LightSettings()
        color = try c.decodeIfPresent(ColorSettings.self, forKey: .color) ?? ColorSettings()
        curves = try c.decodeIfPresent(ToneCurves.self, forKey: .curves) ?? ToneCurves()
        hsl = try c.decodeIfPresent(HSLSettings.self, forKey: .hsl) ?? HSLSettings()
        while hsl.bands.count < HSLBandKind.allCases.count { hsl.bands.append(HSLBand()) }
        grading = try c.decodeIfPresent(ColorGrading.self, forKey: .grading) ?? ColorGrading()
        detail = try c.decodeIfPresent(DetailSettings.self, forKey: .detail) ?? DetailSettings()
        lens = try c.decodeIfPresent(LensSettings.self, forKey: .lens) ?? LensSettings()
        effects = try c.decodeIfPresent(EffectsSettings.self, forKey: .effects) ?? EffectsSettings()
        look = try c.decodeIfPresent(LookSettings.self, forKey: .look) ?? LookSettings()
        overlay = try c.decodeIfPresent(OverlaySettings.self, forKey: .overlay) ?? OverlaySettings()
        geometry = try c.decodeIfPresent(GeometrySettings.self, forKey: .geometry) ?? GeometrySettings()
        retouch = try c.decodeIfPresent(RetouchSettings.self, forKey: .retouch) ?? RetouchSettings()
        masks = try c.decodeIfPresent([MaskLayer].self, forKey: .masks) ?? []
    }
}

// MARK: - Copy and paste

/// The parts of a recipe that can be copied to other photos.
enum EditGroup: String, Codable, CaseIterable, Identifiable {
    case light, color, curves, hsl, grading, detail, lens, effects, look, overlay, geometry, retouch, masks
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: return "Light and presence"
        case .color: return "White balance and color"
        case .curves: return "Tone curves"
        case .hsl: return "Color mixer"
        case .grading: return "Color grading"
        case .detail: return "Sharpening and noise"
        case .lens: return "Lens corrections"
        case .effects: return "Vignette and grain"
        case .look: return "LUT"
        case .overlay: return "Texture overlay"
        case .geometry: return "Crop and rotation"
        case .retouch: return "Retouch"
        case .masks: return "Masks"
        }
    }
    /// Groups that depend on where things are in one particular photo are off by default.
    static let defaultSelection: Set<EditGroup> = [.light, .color, .curves, .hsl, .grading, .detail, .lens, .effects, .look, .overlay]
}

extension EditRecipe {
    /// Copies the selected groups of `other` into this recipe.
    mutating func paste(_ other: EditRecipe, groups: Set<EditGroup>) {
        for group in groups {
            switch group {
            case .light: light = other.light
            case .color: color = other.color
            case .curves: curves = other.curves
            case .hsl: hsl = other.hsl
            case .grading: grading = other.grading
            case .detail: detail = other.detail
            case .lens: lens = other.lens
            case .effects: effects = other.effects
            case .look: look = other.look
            case .overlay: overlay = other.overlay
            case .geometry: geometry = other.geometry
            case .retouch: retouch = other.retouch
            case .masks:
                // Computed masks belong to the photo they were made from; pasted ones are recomputed on the target.
                masks = other.masks.map { mask in
                    var m = mask
                    m.id = UUID()
                    m.autoMaskFile = nil
                    return m
                }
            }
        }
    }

    /// Groups that differ from the defaults (shown when copying).
    var editedGroups: Set<EditGroup> {
        let base = EditRecipe()
        var result = Set<EditGroup>()
        if light != base.light { result.insert(.light) }
        if color != base.color { result.insert(.color) }
        if curves != base.curves { result.insert(.curves) }
        if hsl != base.hsl { result.insert(.hsl) }
        if grading != base.grading { result.insert(.grading) }
        if detail != base.detail { result.insert(.detail) }
        if lens != base.lens { result.insert(.lens) }
        if effects != base.effects { result.insert(.effects) }
        if look.lutID != nil { result.insert(.look) }
        if overlay.texture != nil { result.insert(.overlay) }
        if !geometry.isIdentity { result.insert(.geometry) }
        if retouch != base.retouch { result.insert(.retouch) }
        if !masks.isEmpty { result.insert(.masks) }
        return result
    }
}
