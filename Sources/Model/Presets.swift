import Foundation

/// A look: the color and tone groups of a recipe, applied on top of a photo's own light and geometry.
struct Preset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var family: String
    var recipe: EditRecipe
    var groups: Set<EditGroup>
    var isBuiltIn: Bool = false

    /// The groups a look sets. Exposure, highlights and shadows stay as the person made them.
    static let lookGroups: Set<EditGroup> = [.color, .curves, .hsl, .grading, .effects]

    func apply(to base: EditRecipe) -> EditRecipe {
        var out = base
        out.paste(recipe, groups: groups)
        // Looks bring their contrast, texture and clarity, but never touch the photo's exposure and recovery.
        if groups.contains(.light) {
            out.light.exposure = base.light.exposure
            out.light.highlights = base.light.highlights
            out.light.shadows = base.light.shadows
        }
        let lut = base.look
        out.look = lut
        if groups.contains(.color) && isBuiltIn {
            // Built-in looks shift the photo's own white balance instead of replacing it. The previous look's shift is
            // taken out first, so switching looks never stacks their shifts.
            let ownTemperature = base.color.temperature - base.look.presetTemperature
            let ownTint = base.color.tint - base.look.presetTint
            out.color.temperature = min(100, max(-100, ownTemperature + recipe.color.temperature))
            out.color.tint = min(100, max(-100, ownTint + recipe.color.tint))
            out.look.presetTemperature = out.color.temperature - ownTemperature
            out.look.presetTint = out.color.tint - ownTint
        } else {
            out.look.presetTemperature = 0
            out.look.presetTint = 0
        }
        out.look.presetName = name
        return out
    }
}

/// The looks that ship with Kelvara. All are original recipes made for this app (no copied presets or film profiles).
enum BuiltInPresets {
    private static func make(_ id: String, _ name: String, _ family: String, _ build: (inout EditRecipe) -> Void) -> Preset {
        var r = EditRecipe()
        build(&r)
        return Preset(id: "kv." + id, name: name, family: family, recipe: r,
                      groups: Preset.lookGroups.union([.light]), isBuiltIn: true)
    }

    private static func curve(_ pts: [(Double, Double)]) -> [CurvePoint] { pts.map { CurvePoint($0.0, $0.1) } }

    static let all: [Preset] = [
        // Clean
        make("ivory", "Ivory", "Clean") { r in
            r.light.contrast = 8; r.light.whites = 10; r.light.blacks = -4
            r.color.vibrance = 12; r.color.temperature = 4
            r.curves.rgb = curve([(0, 0.02), (0.5, 0.52), (1, 1)])
        },
        make("linen", "Linen", "Clean") { r in
            r.light.contrast = -6; r.color.vibrance = -8; r.color.temperature = 6
            r.curves.rgb = curve([(0, 0.06), (0.25, 0.27), (0.75, 0.77), (1, 0.97)])
            r.grading.highlights = GradeWheel(hue: 45, saturation: 10, luminance: 0)
        },
        make("crisp", "Crisp", "Clean") { r in
            r.light.contrast = 18; r.light.clarity = 14; r.light.texture = 10
            r.color.vibrance = 18; r.light.dehaze = 6
        },
        make("pearl", "Pearl", "Clean") { r in
            r.light.contrast = -10; r.light.whites = 12; r.color.saturation = -12
            r.curves.rgb = curve([(0, 0.05), (0.5, 0.55), (1, 1)])
            r.grading.shadows = GradeWheel(hue: 210, saturation: 8, luminance: 0)
        },
        // Warm
        make("honey", "Honey", "Warm") { r in
            r.color.temperature = 14; r.color.vibrance = 10; r.light.contrast = 6
            r.grading.highlights = GradeWheel(hue: 40, saturation: 22, luminance: 2)
            r.grading.shadows = GradeWheel(hue: 25, saturation: 12, luminance: 0)
            r.hsl[.orange] = HSLBand(hue: -4, saturation: 6, luminance: 6)
        },
        make("ember", "Ember", "Warm") { r in
            r.color.temperature = 18; r.light.contrast = 16
            r.curves.rgb = curve([(0, 0), (0.25, 0.22), (0.75, 0.8), (1, 1)])
            r.grading.shadows = GradeWheel(hue: 15, saturation: 18, luminance: -4)
            r.effects.vignetteAmount = -18
        },
        make("dune", "Dune", "Warm") { r in
            r.color.temperature = 10; r.color.saturation = -10; r.light.contrast = -4
            r.hsl[.blue] = HSLBand(hue: -10, saturation: -30, luminance: 8)
            r.hsl[.green] = HSLBand(hue: -25, saturation: -35, luminance: 0)
            r.curves.rgb = curve([(0, 0.05), (0.5, 0.5), (1, 0.96)])
            r.effects.grainAmount = 12
        },
        make("terracotta", "Terracotta", "Warm") { r in
            r.color.temperature = 8; r.light.contrast = 10
            r.hsl[.red] = HSLBand(hue: 6, saturation: 10, luminance: 0)
            r.hsl[.orange] = HSLBand(hue: -6, saturation: 14, luminance: -4)
            r.hsl[.yellow] = HSLBand(hue: -12, saturation: -10, luminance: 0)
            r.grading.midtones = GradeWheel(hue: 22, saturation: 10, luminance: 0)
        },
        // Cool
        make("fjord", "Fjord", "Cool") { r in
            r.color.temperature = -12; r.light.contrast = 10; r.light.clarity = 10
            r.hsl[.blue] = HSLBand(hue: -6, saturation: 12, luminance: -8)
            r.hsl[.aqua] = HSLBand(hue: 0, saturation: 10, luminance: -4)
            r.grading.shadows = GradeWheel(hue: 205, saturation: 16, luminance: -2)
        },
        make("tide", "Tide", "Cool") { r in
            r.color.temperature = -6; r.color.vibrance = 8
            r.grading.shadows = GradeWheel(hue: 190, saturation: 20, luminance: 0)
            r.grading.highlights = GradeWheel(hue: 40, saturation: 10, luminance: 0)
            r.curves.rgb = curve([(0, 0.04), (0.5, 0.5), (1, 1)])
        },
        make("slate", "Slate", "Cool") { r in
            r.color.saturation = -24; r.color.temperature = -8; r.light.contrast = 12
            r.grading.midtones = GradeWheel(hue: 215, saturation: 10, luminance: 0)
            r.curves.rgb = curve([(0, 0.06), (0.25, 0.24), (0.75, 0.76), (1, 0.97)])
        },
        make("cobalt", "Cobalt night", "Cool") { r in
            r.color.temperature = -16; r.light.contrast = 14
            r.hsl[.orange] = HSLBand(hue: 8, saturation: 8, luminance: 4)
            r.grading.shadows = GradeWheel(hue: 225, saturation: 24, luminance: -6)
            r.effects.vignetteAmount = -14
        },
        // Moody
        make("velvet", "Velvet", "Moody") { r in
            r.light.contrast = 14; r.color.saturation = -14
            r.curves.rgb = curve([(0, 0.07), (0.3, 0.25), (0.7, 0.72), (1, 0.94)])
            r.grading.shadows = GradeWheel(hue: 300, saturation: 10, luminance: -6)
            r.grading.highlights = GradeWheel(hue: 35, saturation: 12, luminance: 0)
            r.effects.vignetteAmount = -20
        },
        make("moss", "Moss", "Moody") { r in
            r.color.saturation = -10; r.light.contrast = 8
            r.hsl[.green] = HSLBand(hue: -20, saturation: -25, luminance: -15)
            r.hsl[.yellow] = HSLBand(hue: -20, saturation: -10, luminance: -6)
            r.grading.shadows = GradeWheel(hue: 150, saturation: 10, luminance: -4)
            r.effects.grainAmount = 10
        },
        make("harbor", "Harbor", "Moody") { r in
            r.light.contrast = 20; r.light.clarity = 12; r.color.saturation = -18; r.light.dehaze = 8
            r.grading.shadows = GradeWheel(hue: 200, saturation: 14, luminance: -6)
            r.grading.highlights = GradeWheel(hue: 30, saturation: 8, luminance: 0)
        },
        make("sodium", "Sodium", "Moody") { r in
            r.color.temperature = 6; r.light.contrast = 18
            r.hsl[.orange] = HSLBand(hue: -6, saturation: 18, luminance: 6)
            r.hsl[.blue] = HSLBand(hue: 8, saturation: 10, luminance: -12)
            r.grading.shadows = GradeWheel(hue: 195, saturation: 18, luminance: -4)
            r.grading.highlights = GradeWheel(hue: 35, saturation: 18, luminance: 0)
        },
        // Film-inspired (original recipes, not emulations of any product)
        make("faded", "Faded summer", "Film-inspired") { r in
            r.light.contrast = -8; r.color.temperature = 6; r.color.vibrance = -6
            r.curves.rgb = curve([(0, 0.1), (0.3, 0.32), (0.7, 0.72), (1, 0.95)])
            r.curves.blue = curve([(0, 0.08), (1, 0.94)])
            r.effects.grainAmount = 18; r.effects.grainSize = 30
        },
        make("matterose", "Matte rose", "Film-inspired") { r in
            r.curves.rgb = curve([(0, 0.09), (0.5, 0.5), (1, 0.96)])
            r.grading.shadows = GradeWheel(hue: 340, saturation: 12, luminance: 0)
            r.grading.highlights = GradeWheel(hue: 30, saturation: 10, luminance: 0)
            r.color.saturation = -8; r.effects.grainAmount = 14
        },
        make("atlas", "Atlas", "Film-inspired") { r in
            r.light.contrast = 12; r.color.saturation = 6
            r.curves.red = curve([(0, 0.02), (0.5, 0.52), (1, 1)])
            r.curves.blue = curve([(0, 0.06), (0.5, 0.48), (1, 0.95)])
            r.hsl[.green] = HSLBand(hue: 12, saturation: -15, luminance: 0)
            r.effects.grainAmount = 16; r.effects.vignetteAmount = -10
        },
        make("juniper", "Juniper", "Film-inspired") { r in
            r.color.temperature = -4; r.light.contrast = 6
            r.curves.green = curve([(0, 0.03), (0.5, 0.51), (1, 0.98)])
            r.hsl[.green] = HSLBand(hue: 15, saturation: -10, luminance: -6)
            r.hsl[.orange] = HSLBand(hue: 0, saturation: -6, luminance: 4)
            r.effects.grainAmount = 20; r.effects.grainSize = 20
        },
        // Black and white
        make("noir", "Noir", "Black and white") { r in
            r.color.saturation = -100; r.light.contrast = 30; r.light.clarity = 14
            r.hsl[.red] = HSLBand(hue: 0, saturation: 0, luminance: -10)
            r.hsl[.blue] = HSLBand(hue: 0, saturation: 0, luminance: -30)
            r.curves.rgb = curve([(0, 0), (0.25, 0.18), (0.75, 0.82), (1, 1)])
            r.effects.vignetteAmount = -22
        },
        make("silver", "Silver", "Black and white") { r in
            r.color.saturation = -100; r.light.contrast = 6
            r.curves.rgb = curve([(0, 0.05), (0.5, 0.54), (1, 0.98)])
            r.effects.grainAmount = 22; r.effects.grainSize = 22
        },
        make("graphite", "Graphite", "Black and white") { r in
            r.color.saturation = -100; r.light.contrast = 16
            r.hsl[.orange] = HSLBand(hue: 0, saturation: 0, luminance: 18)
            r.hsl[.blue] = HSLBand(hue: 0, saturation: 0, luminance: -18)
            r.grading.shadows = GradeWheel(hue: 215, saturation: 6, luminance: 0)
        },
        make("sepia", "Warm tone", "Black and white") { r in
            r.color.saturation = -100; r.light.contrast = 10
            r.grading.shadows = GradeWheel(hue: 30, saturation: 18, luminance: 0)
            r.grading.highlights = GradeWheel(hue: 45, saturation: 14, luminance: 0)
            r.curves.rgb = curve([(0, 0.05), (1, 0.97)])
        },
    ]

    static var families: [String] {
        var seen: [String] = []
        for p in all where !seen.contains(p.family) { seen.append(p.family) }
        return seen
    }
}

/// Presets saved by the person, in Application Support/Kelvara/presets.json.
final class UserPresets: ObservableObject {
    static let shared = UserPresets()

    @Published private(set) var presets: [Preset] = []
    let url: URL

    init(url: URL? = nil) {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Kelvara", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.url = url ?? dir.appendingPathComponent("presets.json")
        if let data = try? Data(contentsOf: self.url), let list = try? JSONDecoder().decode([Preset].self, from: data) {
            presets = list
        }
    }

    func add(name: String, recipe: EditRecipe, groups: Set<EditGroup>) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var r = recipe
        // Masks, retouch and crop belong to one photo; a preset never carries them.
        r.masks = []
        r.retouch = RetouchSettings()
        r.geometry = GeometrySettings()
        let preset = Preset(id: "user." + UUID().uuidString, name: trimmed.isEmpty ? "My look" : String(trimmed.prefix(40)),
                            family: "My presets", recipe: r,
                            groups: groups.subtracting([.masks, .retouch, .geometry]))
        presets.insert(preset, at: 0)
        persist()
    }

    func remove(_ id: String) {
        presets.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: url, options: .atomic) }
    }
}
