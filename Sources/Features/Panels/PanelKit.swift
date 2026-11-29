import SwiftUI

/// A slider bound to one value of the recipe. Moving it re-renders live; releasing it records one history step.
struct RecipeSlider: View {
    @ObservedObject var model: EditorModel
    let title: String
    let keyPath: WritableKeyPath<EditRecipe, Double>
    var range: ClosedRange<Double> = -100...100
    var neutral: Double = 0
    var step: Double = 1
    var format: ((Double) -> String)? = nil
    var gradient: LinearGradient? = nil

    var body: some View {
        KVSlider(title: title, value: model.binding(keyPath), range: range, neutral: neutral, step: step,
                 format: format ?? Formats.signed, gradient: gradient,
                 onEditingChanged: { model.editing($0, label: title) })
    }
}

/// A slider bound to a value of the selected mask.
struct MaskSlider: View {
    @ObservedObject var model: EditorModel
    let title: String
    let keyPath: WritableKeyPath<MaskLayer, Double>
    var range: ClosedRange<Double> = -100...100
    var neutral: Double = 0
    var step: Double = 1
    var format: ((Double) -> String)? = nil

    var body: some View {
        KVSlider(title: title, value: model.maskBinding(keyPath), range: range, neutral: neutral, step: step,
                 format: format ?? Formats.signed,
                 onEditingChanged: { model.editing($0, label: "Mask \(title.lowercased())") })
    }
}

enum Formats {
    static func signed(_ v: Double) -> String {
        let r = Int(v.rounded())
        return r > 0 ? "+\(r)" : "\(r)"
    }
    static func plain(_ v: Double) -> String { "\(Int(v.rounded()))" }
    static func ev(_ v: Double) -> String {
        let s = String(format: "%.2f", abs(v))
        return v > 0.004 ? "+\(s) EV" : (v < -0.004 ? "−\(s) EV" : "0.00 EV")
    }
    static func degrees(_ v: Double) -> String { String(format: "%.1f°", v) }
    static func hue(_ v: Double) -> String { "\(Int(v.rounded()))°" }
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    static func one(_ v: Double) -> String { String(format: "%.1f", v) }
}

/// Panel frame: title row with an optional reset, then the controls.
struct PanelSection<Content: View>: View {
    let title: String
    var reset: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            HStack {
                Text(title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let reset {
                    Button("Reset", action: reset)
                        .font(KV.Font.label)
                        .foregroundStyle(KV.Palette.tungsten)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(Text("Reset \(title.lowercased())"))
                }
            }
            content()
        }
    }
}

extension LinearGradient {
    static func across(_ colors: [Color]) -> LinearGradient {
        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

extension HSLBandKind {
    var swatch: Color {
        let (r, g, b) = ColorMath.hslToRGB(hue, 0.75, 0.55)
        return Color(.sRGB, red: r, green: g, blue: b)
    }
}
