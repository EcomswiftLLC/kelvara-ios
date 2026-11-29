import CoreGraphics
import Foundation

/// An 8-bit RGBA copy of a small image, for analysis on the CPU (histogram, sky detection, retouch source search).
struct RGBAPixels {
    let width: Int
    let height: Int
    var data: [UInt8]

    init(width: Int, height: Int, data: [UInt8]) {
        self.width = width
        self.height = height
        self.data = data
    }

    /// Draws `image` into a bitmap whose long side is at most `maxSide`.
    init?(_ image: CGImage, maxSide: Int) {
        let long = max(image.width, image.height)
        let scale = min(1, Double(maxSide) / Double(max(long, 1)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        width = w
        height = h
        data = buffer
    }

    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let i = (y * width + x) * 4
        return (Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255)
    }

    @inline(__always) func luma(_ x: Int, _ y: Int) -> Double {
        let (r, g, b) = rgb(x, y)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

/// Histogram of the rendered preview with clipping figures.
struct Histogram: Equatable {
    var red = [Int](repeating: 0, count: 256)
    var green = [Int](repeating: 0, count: 256)
    var blue = [Int](repeating: 0, count: 256)
    var luminance = [Int](repeating: 0, count: 256)
    var total = 0
    /// Share of pixels with any channel at 255 / all channels at 0.
    var clippedHighlights: Double = 0
    var clippedShadows: Double = 0

    init() {}

    init(_ px: RGBAPixels) {
        var hi = 0, lo = 0
        let d = px.data
        var i = 0
        let count = px.width * px.height
        for _ in 0..<count {
            let r = Int(d[i]), g = Int(d[i + 1]), b = Int(d[i + 2])
            red[r] += 1
            green[g] += 1
            blue[b] += 1
            let l = min(255, (54 * r + 183 * g + 19 * b) >> 8)
            luminance[l] += 1
            if r >= 255 || g >= 255 || b >= 255 { hi += 1 }
            if r == 0 && g == 0 && b == 0 { lo += 1 }
            i += 4
        }
        total = count
        clippedHighlights = count > 0 ? Double(hi) / Double(count) : 0
        clippedShadows = count > 0 ? Double(lo) / Double(count) : 0
    }

    /// Normalised bar heights (0...1) with a square-root scale so small populations stay visible.
    func normalized(_ channel: [Int]) -> [Double] {
        let peak = Double(channel.dropFirst().dropLast().max() ?? 1)
        guard peak > 0 else { return channel.map { _ in 0 } }
        return channel.map { min(1, (Double($0) / peak).squareRoot()) }
    }
}

/// Finds a good source patch for the Remove tool: the nearby place whose surroundings best match the spot's
/// surroundings (sum of squared differences over a ring), searched on a small copy of the photo.
enum RetouchSearch {
    static func bestSource(in px: RGBAPixels, center: NormPoint, radius: Double) -> NormPoint {
        let W = Double(px.width), H = Double(px.height)
        let long = max(W, H)
        let r = max(2, radius * long)
        let cx = center.x * W, cy = center.y * H
        // Ring samples just outside the spot, plus a few inside for texture.
        var offsets: [(Double, Double)] = []
        for i in 0..<24 {
            let a = Double(i) / 24 * 2 * .pi
            offsets.append((cos(a) * r * 1.25, sin(a) * r * 1.25))
            offsets.append((cos(a) * r * 1.6, sin(a) * r * 1.6))
        }
        func sample(_ x: Double, _ y: Double) -> (Double, Double, Double)? {
            let xi = Int(x.rounded()), yi = Int(y.rounded())
            guard xi >= 0, yi >= 0, xi < px.width, yi < px.height else { return nil }
            return px.rgb(xi, yi)
        }
        let target = offsets.map { sample(cx + $0.0, cy + $0.1) }
        var best: (score: Double, x: Double, y: Double)?
        for dist in [2.4, 3.2, 4.2] {
            for i in 0..<16 {
                let a = Double(i) / 16 * 2 * .pi
                let sx = cx + cos(a) * r * dist, sy = cy + sin(a) * r * dist
                // The whole candidate patch must be inside the photo.
                guard sx - r * 1.7 >= 0, sy - r * 1.7 >= 0, sx + r * 1.7 < W, sy + r * 1.7 < H else { continue }
                var score = 0.0, n = 0.0
                for (k, o) in offsets.enumerated() {
                    guard let t = target[k], let s = sample(sx + o.0, sy + o.1) else { continue }
                    score += (t.0 - s.0) * (t.0 - s.0) + (t.1 - s.1) * (t.1 - s.1) + (t.2 - s.2) * (t.2 - s.2)
                    n += 1
                }
                guard n > 8 else { continue }
                // Prefer nearer candidates a little: lighting usually matches better.
                let total = score / n * (1 + dist * 0.04)
                if best == nil || total < best!.score { best = (total, sx, sy) }
            }
        }
        if let best { return NormPoint(best.x / W, best.y / H) }
        // Nothing fits inside the photo (spot near an edge): mirror towards the centre.
        let fx = cx < W / 2 ? cx + r * 2.6 : cx - r * 2.6
        return NormPoint(min(max(fx / W, 0), 1), center.y)
    }
}

/// Finds open sky that touches the top of the frame: bright, low-texture, blue or overcast-grey regions grown from the
/// top edge. Returns a soft grey mask (white = sky) or nil when no sky is found.
enum SkyDetector {
    static func mask(_ px: RGBAPixels) -> (mask: [UInt8], coverage: Double)? {
        let w = px.width, h = px.height
        guard w > 8, h > 8 else { return nil }
        var skyLike = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let (r, g, b) = px.rgb(x, y)
                let maxV = max(r, g, b), minV = min(r, g, b)
                let l = (maxV + minV) / 2
                let s = maxV > 0 ? (maxV - minV) / maxV : 0
                // Local texture: difference to right and lower neighbours.
                let xr = min(x + 1, w - 1), yd = min(y + 1, h - 1)
                let tex = abs(px.luma(x, y) - px.luma(xr, y)) + abs(px.luma(x, y) - px.luma(x, yd))
                let blue = b >= r * 0.95 && b >= g * 0.85 && l > 0.3
                let overcast = l > 0.62 && s < 0.22
                let dusk = l > 0.35 && r > b && s < 0.65 && Double(y) < Double(h) * 0.5
                skyLike[y * w + x] = (blue || overcast || dusk) && tex < 0.09
            }
        }
        var filled = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        for x in 0..<w where skyLike[x] {
            filled[x] = true
            stack.append(x)
        }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            let (r0, g0, b0) = px.rgb(x, y)
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                let j = ny * w + nx
                guard !filled[j], skyLike[j] else { continue }
                let (r1, g1, b1) = px.rgb(nx, ny)
                if abs(r1 - r0) + abs(g1 - g0) + abs(b1 - b0) < 0.12 {
                    filled[j] = true
                    stack.append(j)
                }
            }
        }
        let count = filled.filter { $0 }.count
        let coverage = Double(count) / Double(w * h)
        guard coverage > 0.01 else { return nil }
        // Soften the edge with two box-blur passes.
        var values = filled.map { $0 ? 255.0 : 0.0 }
        for _ in 0..<2 { values = boxBlur(values, w: w, h: h, radius: 2) }
        return (values.map { UInt8(min(255, max(0, $0))) }, coverage)
    }

    static func boxBlur(_ v: [Double], w: Int, h: Int, radius: Int) -> [Double] {
        var tmp = v, out = v
        for y in 0..<h {
            for x in 0..<w {
                var s = 0.0, n = 0.0
                for k in -radius...radius {
                    let xx = min(max(x + k, 0), w - 1)
                    s += v[y * w + xx]; n += 1
                }
                tmp[y * w + x] = s / n
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var s = 0.0, n = 0.0
                for k in -radius...radius {
                    let yy = min(max(y + k, 0), h - 1)
                    s += tmp[yy * w + x]; n += 1
                }
                out[y * w + x] = s / n
            }
        }
        return out
    }

    /// Grey CGImage from mask bytes.
    static func image(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
