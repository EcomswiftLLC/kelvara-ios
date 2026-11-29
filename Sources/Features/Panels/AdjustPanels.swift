import SwiftUI

struct LightPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Light", reset: {
                model.apply("Reset light") { r in
                    let presence = (r.light.texture, r.light.clarity, r.light.dehaze)
                    r.light = LightSettings()
                    (r.light.texture, r.light.clarity, r.light.dehaze) = presence
                }
            }) {
                Button {
                    model.autoTone()
                } label: {
                    Label("Auto tone", systemImage: "wand.and.stars")
                }
                .buttonStyle(.kvSecondary)
                .accessibilityHint(Text("Sets exposure, whites and blacks from the histogram."))
                RecipeSlider(model: model, title: "Exposure", keyPath: \.light.exposure, range: -5...5, step: 0.05, format: Formats.ev)
                RecipeSlider(model: model, title: "Contrast", keyPath: \.light.contrast)
                RecipeSlider(model: model, title: "Highlights", keyPath: \.light.highlights)
                RecipeSlider(model: model, title: "Shadows", keyPath: \.light.shadows)
                RecipeSlider(model: model, title: "Whites", keyPath: \.light.whites)
                RecipeSlider(model: model, title: "Blacks", keyPath: \.light.blacks)
            }
            PanelSection(title: "Presence", reset: {
                model.apply("Reset presence") { $0.light.texture = 0; $0.light.clarity = 0; $0.light.dehaze = 0 }
            }) {
                RecipeSlider(model: model, title: "Texture", keyPath: \.light.texture)
                RecipeSlider(model: model, title: "Clarity", keyPath: \.light.clarity)
                RecipeSlider(model: model, title: "Dehaze", keyPath: \.light.dehaze)
            }
        }
    }
}

struct ColorPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "White balance", reset: {
                model.apply("Reset white balance") { $0.color.temperature = 0; $0.color.tint = 0 }
            }) {
                RecipeSlider(model: model, title: "Temperature", keyPath: \.color.temperature, format: temperatureFormat,
                             gradient: .across([Color(hex: 0x6E9BDC), Color(hex: 0xD9D6CF), Color(hex: 0xE6A24E)]))
                RecipeSlider(model: model, title: "Tint", keyPath: \.color.tint,
                             gradient: .across([Color(hex: 0x5FA65A), Color(hex: 0xD9D6CF), Color(hex: 0xC160B8)]))
                if model.project.isRAW {
                    Text("RAW white balance is set in the RAW decoder, starting from the camera's as-shot value.")
                        .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            PanelSection(title: "Color", reset: {
                model.apply("Reset color") { $0.color.vibrance = 0; $0.color.saturation = 0 }
            }) {
                RecipeSlider(model: model, title: "Vibrance", keyPath: \.color.vibrance)
                RecipeSlider(model: model, title: "Saturation", keyPath: \.color.saturation)
            }
        }
    }

    private var temperatureFormat: (Double) -> String {
        if model.project.isRAW, let asShot = model.source.asShotTemperature {
            return { v in "\(Int(PhotoSource.rawTemperature(asShot: asShot, adjust: v).rounded())) K" }
        }
        return Formats.signed
    }
}

struct MixerPanel: View {
    @ObservedObject var model: EditorModel
    @State private var mode = 0

    var body: some View {
        PanelSection(title: "Color mixer", reset: {
            model.apply("Reset mixer") { $0.hsl = HSLSettings() }
        }) {
            Picker("Adjust", selection: $mode) {
                Text("Hue").tag(0)
                Text("Saturation").tag(1)
                Text("Luminance").tag(2)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            ForEach(HSLBandKind.allCases) { band in
                RecipeSlider(model: model, title: band.title, keyPath: keyPath(band), gradient: gradient(band))
            }
            Text("Tip: with Saturation at −100 in Color, the Luminance sliders work as a black-and-white mixer.")
                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func keyPath(_ band: HSLBandKind) -> WritableKeyPath<EditRecipe, Double> {
        let i = band.rawValue
        switch mode {
        case 0: return \EditRecipe.hsl.bands[i].hue
        case 1: return \EditRecipe.hsl.bands[i].saturation
        default: return \EditRecipe.hsl.bands[i].luminance
        }
    }

    private func gradient(_ band: HSLBandKind) -> LinearGradient {
        switch mode {
        case 0:
            func c(_ h: Double) -> Color {
                let (r, g, b) = ColorMath.hslToRGB(h, 0.7, 0.55)
                return Color(.sRGB, red: r, green: g, blue: b)
            }
            return .across([c(band.hue - 30), c(band.hue), c(band.hue + 30)])
        case 1:
            return .across([Color(hex: 0x8A8A8A), band.swatch])
        default:
            return .across([Color(hex: 0x1E1E1E), band.swatch, Color(hex: 0xF4F4F4)])
        }
    }
}

struct DetailPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Sharpening", reset: {
                model.apply("Reset sharpening") { $0.detail.sharpenAmount = 0; $0.detail.sharpenRadius = 1 }
            }) {
                RecipeSlider(model: model, title: "Amount", keyPath: \.detail.sharpenAmount, range: 0...150, format: Formats.plain)
                RecipeSlider(model: model, title: "Radius", keyPath: \.detail.sharpenRadius, range: 0.5...3, neutral: 1,
                             step: 0.1, format: Formats.one)
            }
            PanelSection(title: "Noise reduction", reset: {
                model.apply("Reset noise reduction") { $0.detail.noiseLuminance = 0; $0.detail.noiseColor = 0 }
            }) {
                RecipeSlider(model: model, title: "Luminance", keyPath: \.detail.noiseLuminance, range: 0...100, format: Formats.plain)
                RecipeSlider(model: model, title: "Color", keyPath: \.detail.noiseColor, range: 0...100, format: Formats.plain)
                Text(model.project.isRAW
                     ? "RAW files use the RAW decoder's noise reduction. At 0 it keeps the decoder's own setting for this camera."
                     : "Zoom in with two fingers to judge noise and sharpening at full detail.")
                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct LensPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        PanelSection(title: "Lens corrections", reset: {
            model.apply("Reset lens") { $0.lens = LensSettings() }
        }) {
            if model.project.isRAW {
                Toggle(isOn: Binding(get: { model.recipe.lens.profileCorrection },
                                     set: { v in model.apply("Lens profile") { $0.lens.profileCorrection = v } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Camera lens profile").font(KV.Font.body).foregroundStyle(KV.Palette.paper)
                        Text(model.source.lensCorrectionSupported
                             ? "Applied by the RAW decoder for this camera."
                             : "This camera's RAW files have no lens profile in iOS.")
                            .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                    }
                }
                .tint(KV.Palette.tungsten)
                .disabled(!model.source.lensCorrectionSupported)
                .frame(minHeight: 44)
            }
            RecipeSlider(model: model, title: "Distortion", keyPath: \.lens.distortion)
            RecipeSlider(model: model, title: "Chromatic aberration", keyPath: \.lens.chromaticAberration)
            RecipeSlider(model: model, title: "Vignetting", keyPath: \.lens.vignetteCorrection, range: 0...100, format: Formats.plain)
        }
    }
}

struct EffectsPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.l) {
            PanelSection(title: "Vignette", reset: {
                model.apply("Reset vignette") { $0.effects.vignetteAmount = 0; $0.effects.vignetteMidpoint = 50; $0.effects.vignetteFeather = 50 }
            }) {
                RecipeSlider(model: model, title: "Amount", keyPath: \.effects.vignetteAmount)
                RecipeSlider(model: model, title: "Midpoint", keyPath: \.effects.vignetteMidpoint, range: 0...100, neutral: 50, format: Formats.plain)
                RecipeSlider(model: model, title: "Feather", keyPath: \.effects.vignetteFeather, range: 0...100, neutral: 50, format: Formats.plain)
            }
            PanelSection(title: "Grain", reset: {
                model.apply("Reset grain") { $0.effects.grainAmount = 0; $0.effects.grainSize = 25 }
            }) {
                RecipeSlider(model: model, title: "Amount", keyPath: \.effects.grainAmount, range: 0...100, format: Formats.plain)
                RecipeSlider(model: model, title: "Size", keyPath: \.effects.grainSize, range: 0...100, neutral: 25, format: Formats.plain)
            }
            PanelSection(title: "Texture overlay", reset: {
                model.apply("Remove texture") { $0.overlay = OverlaySettings() }
            }) {
                FlowLayout(spacing: KV.Space.s) {
                    KVChip(title: "None", selected: model.recipe.overlay.texture == nil) {
                        model.apply("Remove texture") { $0.overlay.texture = nil }
                    }
                    ForEach(TextureKind.allCases) { kind in
                        KVChip(title: kind.title, selected: model.recipe.overlay.texture == kind) {
                            model.apply("Texture \(kind.title.lowercased())") { r in
                                r.overlay.texture = kind
                                r.overlay.blend = kind == .paper ? .softLight : .screen
                            }
                        }
                    }
                }
                if model.recipe.overlay.texture != nil {
                    Text("Blend").font(KV.Font.label).foregroundStyle(KV.Palette.ash)
                    FlowLayout(spacing: KV.Space.s) {
                        ForEach(BlendMode.allCases) { mode in
                            KVChip(title: mode.title, selected: model.recipe.overlay.blend == mode) {
                                model.apply("Blend \(mode.title.lowercased())") { $0.overlay.blend = mode }
                            }
                        }
                    }
                    RecipeSlider(model: model, title: "Opacity", keyPath: \.overlay.opacity, range: 0...100, neutral: 60, format: Formats.plain)
                    FlowLayout(spacing: KV.Space.s) {
                        Button {
                            model.apply("Shuffle texture") { $0.overlay.seed += 1 }
                        } label: { Label("Shuffle", systemImage: "shuffle") }
                        .buttonStyle(.kvSecondary)
                        Button {
                            model.apply("Flip texture") { $0.overlay.flipped.toggle() }
                        } label: { Label("Flip", systemImage: "arrow.triangle.2.circlepath") }
                        .buttonStyle(.kvSecondary)
                    }
                    Text("Textures are generated on your device from gradients and noise.")
                        .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                }
            }
        }
    }
}

struct CropPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        PanelSection(title: "Crop and rotate", reset: { model.resetGeometry() }) {
            FlowLayout(spacing: KV.Space.s) {
                ForEach(AspectKind.allCases) { aspect in
                    KVChip(title: aspect.title, selected: model.recipe.geometry.aspect == aspect) { model.setAspect(aspect) }
                }
            }
            FlowLayout(spacing: KV.Space.s) {
                Button { model.rotateLeft() } label: { Label("Rotate", systemImage: "rotate.left") }
                    .buttonStyle(.kvSecondary)
                    .accessibilityLabel(Text("Rotate 90 degrees left"))
                Button { model.flipHorizontal() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                    .buttonStyle(.kvSecondary)
                    .accessibilityLabel(Text("Flip horizontally"))
            }
            RecipeSlider(model: model, title: "Straighten", keyPath: \.geometry.straighten, range: -45...45, step: 0.1, format: Formats.degrees)
            Text("Drag the corners to crop. The frame keeps the chosen ratio.")
                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
        }
    }
}
