import Foundation

/// The color stage of the pipeline as plain maths, baked into a 3D color cube for Core Image.
///
/// Works on sRGB-encoded values 0...1. Order: white balance, dehaze, contrast, highlights, whites and blacks, tone curves
/// (RGB, then per channel), color mixer (HSL), color grading, vibrance, saturation. Pure Swift, so it is unit tested.
struct CubeSettings: Equatable, Hashable {
    var temperature: Double = 0
    var tint: Double = 0
    var contrast: Double = 0
    var highlights: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    var dehaze: Double = 0
    var vibrance: Double = 0
    var saturation: Double = 0
    var curves = ToneCurves()
    var hsl = HSLSettings()
    var grading = ColorGrading()
    /// False when the RAW decoder already applies white balance.
    var applyWhiteBalance = true

    init() {}

    init(recipe r: EditRecipe, isRAW: Bool) {
        temperature = r.color.temperature
        tint = r.color.tint
        contrast = r.light.contrast
        highlights = r.light.highlights
        whites = r.light.whites
        blacks = r.light.blacks
        dehaze = r.light.dehaze
        vibrance = r.color.vibrance
        saturation = r.color.saturation
        curves = r.curves
        hsl = r.hsl
        grading = r.grading
        applyWhiteBalance = !isRAW
    }

    init(local a: LocalAdjustment) {
        temperature = a.temperature
        tint = a.tint
        contrast = a.contrast
        highlights = a.highlights
        saturation = a.saturation
    }

    var isIdentity: Bool {
        let wb = !applyWhiteBalance || (temperature == 0 && tint == 0)
        return wb && contrast == 0 && highlights == 0 && whites == 0 && blacks == 0 && dehaze == 0 && vibrance == 0
            && saturation == 0 && curves.isIdentity && hsl.isNeutral && grading.isNeutral
    }
}


enum ColorMath {
    // MARK: Transfer functions

    static func srgbToLinear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    static func linearToSRGB(_ v: Double) -> Double {
        let c = max(0, v)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func clamp01(_ v: Double) -> Double { min(max(v, 0), 1) }

    static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = clamp01((x - e0) / (e1 - e0))
        return t * t * (3 - 2 * t)
    }

    // MARK: Tone

    /// S-curve around mid-grey. Fixes 0, 0.5 and 1 and is monotonic for every amount in -100...100.
    static func contrast(_ x: Double, amount: Double) -> Double {
        guard amount != 0 else { return x }
        let a = amount / 100
        let k = a > 0 ? 1 + a * 1.4 : 1 / (1 - a * 0.75)
        let v = clamp01(x)
        return v < 0.5 ? 0.5 * pow(2 * v, k) : 1 - 0.5 * pow(2 * (1 - v), k)
    }

    /// Whites move the top of the range, blacks the bottom. Both stay monotonic.
    static func whitesBlacks(_ x: Double, whites: Double, blacks: Double) -> Double {
        var v = x
        if whites != 0 { v += (whites / 100) * 0.25 * v * v * v }
        if blacks != 0 { v += (blacks / 100) * 0.2 * pow(1 - clamp01(v), 3) }
        return v
    }

    /// Positive highlights brighten the bright half; negative values are handled by the local highlight filter, but a
    /// small global roll-off is added here too so the slider is never dead on flat images.
    static func highlights(_ x: Double, amount: Double) -> Double {
        guard amount != 0 else { return x }
        let a = amount / 100
        let w = smoothstep(0.45, 1.0, x)
        return x + a * 0.18 * w * (1 - x) * 2
    }

    static func dehaze(_ x: Double, amount: Double) -> Double {
        guard amount != 0 else { return x }
        let a = amount / 100
        if a > 0 {
            let lift = a * 0.12
            return (x - lift) / (1 - lift)
        }
        let h = -a * 0.35
        return x * (1 - h) + h * 0.82
    }

    // MARK: Curves (monotone cubic, Fritsch-Carlson)

    /// Evaluates a curve through `points` (sorted by x, both ends inside 0...1). Flat outside the end points.
    static func evaluateCurve(_ points: [CurvePoint], at x: Double) -> Double {
        let p = sanitized(points)
        guard p.count >= 2 else { return x }
        if x <= p[0].x { return p[0].y }
        if x >= p[p.count - 1].x { return p[p.count - 1].y }
        let tangents = monotoneTangents(p)
        var i = 0
        while i < p.count - 2 && x > p[i + 1].x { i += 1 }
        let h = p[i + 1].x - p[i].x
        guard h > 1e-9 else { return p[i].y }
        let t = (x - p[i].x) / h
        let t2 = t * t, t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2
        return h00 * p[i].y + h10 * h * tangents[i] + h01 * p[i + 1].y + h11 * h * tangents[i + 1]
    }

    /// Sorted, clamped and without duplicate x values.
    static func sanitized(_ points: [CurvePoint]) -> [CurvePoint] {
        let sorted = points.map { CurvePoint(clamp01($0.x), clamp01($0.y)) }.sorted { $0.x < $1.x }
        var out: [CurvePoint] = []
        for p in sorted {
            if let last = out.last, abs(last.x - p.x) < 1e-4 { out[out.count - 1] = p } else { out.append(p) }
        }
        return out
    }

    static func monotoneTangents(_ p: [CurvePoint]) -> [Double] {
        let n = p.count
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let h = p[i + 1].x - p[i].x
            d[i] = h > 1e-9 ? (p[i + 1].y - p[i].y) / h : 0
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                m[i] = (d[i - 1] * d[i] <= 0) ? 0 : (d[i - 1] + d[i]) / 2
            }
        }
        for i in 0..<(n - 1) {
            if d[i] == 0 {
                m[i] = 0
                m[i + 1] = 0
                continue
            }
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[i] = t * a * d[i]
                m[i + 1] = t * b * d[i]
            }
        }
        return m
    }

    /// A 256-entry table for one curve, used by the cube builder and the curve editor drawing.
    static func curveTable(_ points: [CurvePoint], size: Int = 256) -> [Double] {
        if ToneCurves.isIdentity(points) { return (0..<size).map { Double($0) / Double(size - 1) } }
        return (0..<size).map { clamp01(evaluateCurve(points, at: Double($0) / Double(size - 1))) }
    }

    // MARK: HSL

    static func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, l: Double) {
        let maxV = max(r, g, b), minV = min(r, g, b)
        let l = (maxV + minV) / 2
        let d = maxV - minV
        guard d > 1e-9 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == r { h = (g - b) / d + (g < b ? 6 : 0) } else if maxV == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return (h, s, l)
    }

    static func hslToRGB(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        guard s > 1e-9 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func hue(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        return (hue(hh + 1.0 / 3), hue(hh), hue(hh - 1.0 / 3))
    }

    /// Smallest signed angle between two hues, degrees.
    static func hueDistance(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// How much each band affects a hue: a cosine window reaching to the neighbouring band centres. Weights sum to 1.
    static func bandWeights(hue: Double) -> [Double] {
        let kinds = HSLBandKind.allCases
        var w = [Double](repeating: 0, count: kinds.count)
        for (i, k) in kinds.enumerated() {
            let prev = kinds[(i - 1 + kinds.count) % kinds.count].hue
            let next = kinds[(i + 1) % kinds.count].hue
            let d = hueDistance(hue, k.hue)
            let reach = d >= 0 ? abs(hueDistance(next, k.hue)) : abs(hueDistance(k.hue, prev))
            if abs(d) < reach {
                w[i] = 0.5 * (1 + cos(Double.pi * d / reach))
            }
        }
        let sum = w.reduce(0, +)
        return sum > 0 ? w.map { $0 / sum } : w
    }

    static func applyHSL(_ rgb: (Double, Double, Double), _ hsl: HSLSettings) -> (Double, Double, Double) {
        var (h, s, l) = rgbToHSL(rgb.0, rgb.1, rgb.2)
        guard s > 0.002 else { return rgb }
        let w = bandWeights(hue: h)
        var dh = 0.0, ds = 0.0, dl = 0.0
        for kind in HSLBandKind.allCases where w[kind.rawValue] > 0 {
            let band = hsl[kind]
            dh += w[kind.rawValue] * band.hue
            ds += w[kind.rawValue] * band.saturation
            dl += w[kind.rawValue] * band.luminance
        }
        h += dh / 100 * 30
        s = clamp01(s * (1 + ds / 100))
        // Luminance changes scale with saturation, so greys and near-greys stay put.
        let strength = min(1, s * 1.6)
        l = clamp01(l + dl / 100 * 0.3 * strength * (dl > 0 ? (1 - l) : l) * 2)
        return hslToRGB(h, s, l)
    }

    // MARK: Color grading

    static func gradeTint(_ wheel: GradeWheel) -> (Double, Double, Double) {
        let (r, g, b) = hslToRGB(wheel.hue, 1, 0.5)
        let amount = wheel.saturation / 100 * 0.22
        return ((r - 0.5) * amount * 2, (g - 0.5) * amount * 2, (b - 0.5) * amount * 2)
    }

    /// Shadow, midtone and highlight weights for a luminance. They sum to 1.
    static func gradeWeights(luma y: Double, blending: Double, balance: Double) -> (Double, Double, Double) {
        let pivot = clamp01(0.5 - balance / 100 * 0.3)
        let soft = 0.12 + blending / 100 * 0.38
        let sh = 1 - smoothstep(pivot - soft, pivot + soft * 0.4, y)
        let hi = smoothstep(pivot - soft * 0.4, pivot + soft, y)
        let shadows = sh * (1 - hi * 0.5)
        let highlights = hi * (1 - sh * 0.5)
        let mids = max(0, 1 - shadows - highlights)
        let total = shadows + mids + highlights
        return (shadows / total, mids / total, highlights / total)
    }

    static func applyGrading(_ rgb: (Double, Double, Double), _ g: ColorGrading) -> (Double, Double, Double) {
        let y = luma(rgb.0, rgb.1, rgb.2)
        let (ws, wm, wh) = gradeWeights(luma: y, blending: g.blending, balance: g.balance)
        var out = [rgb.0, rgb.1, rgb.2]
        for (wheel, weight) in [(g.shadows, ws), (g.midtones, wm), (g.highlights, wh)] where weight > 0 && !wheel.isNeutral {
            let t = gradeTint(wheel)
            let lum = wheel.luminance / 100 * 0.25
            out[0] += (t.0 + lum) * weight
            out[1] += (t.1 + lum) * weight
            out[2] += (t.2 + lum) * weight
        }
        return (out[0], out[1], out[2])
    }

    // MARK: Saturation

    static func applySaturation(_ rgb: (Double, Double, Double), vibrance: Double, saturation: Double) -> (Double, Double, Double) {
        var (r, g, b) = rgb
        let y = luma(r, g, b)
        if vibrance != 0 {
            let maxV = max(r, g, b), minV = min(r, g, b)
            let sat = maxV > 1e-6 ? (maxV - minV) / maxV : 0
            // Muted colors move most; strong colors and warm skin tones are protected.
            let (h, _, _) = rgbToHSL(r, g, b)
            let skin = exp(-pow(hueDistance(h, 25) / 25, 2)) * 0.5
            let k = vibrance / 100 * (1 - sat) * (1 - skin)
            r = y + (r - y) * (1 + k)
            g = y + (g - y) * (1 + k)
            b = y + (b - y) * (1 + k)
        }
        if saturation != 0 {
            let k = 1 + saturation / 100
            r = y + (r - y) * k
            g = y + (g - y) * k
            b = y + (b - y) * k
        }
        return (r, g, b)
    }

    // MARK: White balance (non-RAW)

    static func whiteBalanceGains(temperature: Double, tint: Double) -> (Double, Double, Double) {
        let t = temperature / 100
        let n = tint / 100
        let r = pow(2, t * 0.45)
        let b = pow(2, -t * 0.55)
        let g = pow(2, -n * 0.35)
        // Keep overall brightness about the same.
        let norm = luma(r, g, b)
        return (r / norm, g / norm, b / norm)
    }

    // MARK: Whole transform

    struct Prepared {
        let settings: CubeSettings
        let rgbCurve: [Double]?
        let rCurve: [Double]?
        let gCurve: [Double]?
        let bCurve: [Double]?
        let gains: (Double, Double, Double)?

        init(_ s: CubeSettings) {
            settings = s
            rgbCurve = ToneCurves.isIdentity(s.curves.rgb) ? nil : ColorMath.curveTable(s.curves.rgb, size: 1024)
            rCurve = ToneCurves.isIdentity(s.curves.red) ? nil : ColorMath.curveTable(s.curves.red, size: 1024)
            gCurve = ToneCurves.isIdentity(s.curves.green) ? nil : ColorMath.curveTable(s.curves.green, size: 1024)
            bCurve = ToneCurves.isIdentity(s.curves.blue) ? nil : ColorMath.curveTable(s.curves.blue, size: 1024)
            gains = (s.applyWhiteBalance && (s.temperature != 0 || s.tint != 0))
                ? ColorMath.whiteBalanceGains(temperature: s.temperature, tint: s.tint) : nil
        }
    }

    static func lookup(_ table: [Double]?, _ x: Double) -> Double {
        guard let table else { return x }
        let v = clamp01(x) * Double(table.count - 1)
        let i = Int(v)
        if i >= table.count - 1 { return table[table.count - 1] }
        let f = v - Double(i)
        return table[i] * (1 - f) + table[i + 1] * f
    }

    /// Applies the whole color stage to one sRGB-encoded color.
    static func transform(_ input: (Double, Double, Double), _ p: Prepared) -> (Double, Double, Double) {
        let s = p.settings
        var r = input.0, g = input.1, b = input.2
        if let gains = p.gains {
            r = linearToSRGB(srgbToLinear(r) * gains.0)
            g = linearToSRGB(srgbToLinear(g) * gains.1)
            b = linearToSRGB(srgbToLinear(b) * gains.2)
        }
        if s.dehaze != 0 {
            r = dehaze(r, amount: s.dehaze); g = dehaze(g, amount: s.dehaze); b = dehaze(b, amount: s.dehaze)
            let y = luma(r, g, b)
            let k = 1 + s.dehaze / 100 * 0.25
            r = y + (r - y) * k; g = y + (g - y) * k; b = y + (b - y) * k
        }
        if s.contrast != 0 {
            r = contrast(r, amount: s.contrast); g = contrast(g, amount: s.contrast); b = contrast(b, amount: s.contrast)
        }
        if s.highlights != 0 {
            r = highlights(r, amount: s.highlights); g = highlights(g, amount: s.highlights); b = highlights(b, amount: s.highlights)
        }
        if s.whites != 0 || s.blacks != 0 {
            r = whitesBlacks(r, whites: s.whites, blacks: s.blacks)
            g = whitesBlacks(g, whites: s.whites, blacks: s.blacks)
            b = whitesBlacks(b, whites: s.whites, blacks: s.blacks)
        }
        r = lookup(p.rgbCurve, r); g = lookup(p.rgbCurve, g); b = lookup(p.rgbCurve, b)
        r = lookup(p.rCurve, r); g = lookup(p.gCurve, g); b = lookup(p.bCurve, b)
        var c = (clamp01(r), clamp01(g), clamp01(b))
        if !s.hsl.isNeutral { c = applyHSL(c, s.hsl) }
        if !s.grading.isNeutral { c = applyGrading(c, s.grading) }
        if s.vibrance != 0 || s.saturation != 0 { c = applySaturation(c, vibrance: s.vibrance, saturation: s.saturation) }
        return (clamp01(c.0), clamp01(c.1), clamp01(c.2))
    }

    /// RGBA float cube data for CIColorCubeWithColorSpace (red changes fastest).
    static func cubeData(_ settings: CubeSettings, dimension n: Int = 33) -> Data {
        let prepared = Prepared(settings)
        var values = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        let scale = 1.0 / Double(n - 1)
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let out = transform((Double(ri) * scale, Double(gi) * scale, Double(bi) * scale), prepared)
                    values[i] = Float(out.0)
                    values[i + 1] = Float(out.1)
                    values[i + 2] = Float(out.2)
                    values[i + 3] = 1
                    i += 4
                }
            }
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Skin tones (for skin smoothing): white for warm, moderately saturated colors, black elsewhere.
    static func skinCubeData(dimension n: Int = 24) -> Data {
        var values = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        let scale = 1.0 / Double(n - 1)
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let r = Double(ri) * scale, g = Double(gi) * scale, b = Double(bi) * scale
                    let (h, s, l) = rgbToHSL(r, g, b)
                    let hueW = exp(-pow(hueDistance(h, 22) / 22, 2))
                    let satW = smoothstep(0.08, 0.2, s) * (1 - smoothstep(0.7, 0.9, s))
                    let lumW = smoothstep(0.12, 0.25, l) * (1 - smoothstep(0.9, 0.98, l))
                    let m = Float(clamp01(hueW * satW * lumW * 1.4))
                    values[i] = m; values[i + 1] = m; values[i + 2] = m; values[i + 3] = 1
                    i += 4
                }
            }
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
