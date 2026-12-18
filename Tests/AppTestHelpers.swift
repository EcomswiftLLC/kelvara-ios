import Foundation
import ImageIO
@testable import Kelvara

// Helpers that only the tests use. They live here, not in the app.

extension RGBAImage {
    /// Nearest-neighbour enlargement by an integer factor.
    func nearestUpscaled(_ factor: Int) -> RGBAImage {
        guard factor > 1 else { return self }
        let w = width * factor, h = height * factor
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let sy = y / factor
            for x in 0..<w {
                let sx = x / factor
                let s = (sy * width + sx) * 4, d = (y * w + x) * 4
                out[d] = pixels[s]; out[d + 1] = pixels[s + 1]; out[d + 2] = pixels[s + 2]; out[d + 3] = pixels[s + 3]
            }
        }
        return RGBAImage(width: w, height: h, pixels: out)
    }
}

extension ImageCodec {
    /// True when the metadata still names a place: a GPS position or an IPTC place name.
    static func containsLocation(_ properties: [String: Any]) -> Bool {
        if let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any], !gps.isEmpty { return true }
        if let iptc = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
            return iptcLocationKeys.contains { iptc[$0] != nil }
        }
        return false
    }
}
