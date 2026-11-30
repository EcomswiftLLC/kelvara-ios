import Foundation

/// A parsed 3D LUT in the Adobe/Resolve `.cube` text format.
struct CubeLUT: Equatable {
    var title: String
    var dimension: Int
    /// RGBA float32, red fastest, ready for CIColorCubeWithColorSpace.
    var data: Data

    enum ParseError: LocalizedError, Equatable {
        case notText
        case missingSize
        case oneDimensional
        case unsupportedSize(Int)
        case wrongCount(expected: Int, found: Int)
        case badNumber(line: Int)

        var errorDescription: String? {
            switch self {
            case .notText: return "This file isn't a text .cube LUT."
            case .missingSize: return "The file has no LUT_3D_SIZE line, so it isn't a 3D LUT."
            case .oneDimensional: return "1D LUTs aren't supported. Export the look as a 3D .cube LUT."
            case .unsupportedSize(let n): return "LUT size \(n) isn't supported. Use a size from 2 to 65."
            case .wrongCount(let e, let f): return "The LUT should have \(e) color rows but has \(f)."
            case .badNumber(let line): return "Line \(line) has a value that isn't a number."
            }
        }
    }

    static func parse(_ data: Data, fallbackTitle: String) throws -> CubeLUT {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ParseError.notText
        }
        return try parse(text: text, fallbackTitle: fallbackTitle)
    }

    static func parse(text: String, fallbackTitle: String) throws -> CubeLUT {
        var size: Int?
        var title = fallbackTitle
        var domainMin: [Float] = [0, 0, 0]
        var domainMax: [Float] = [1, 1, 1]
        var values: [Float] = []
        var lineNumber = 0
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            lineNumber += 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let key = parts.first else { continue }
            switch key.uppercased() {
            case "TITLE":
                let t = line.dropFirst(5).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !t.isEmpty { title = String(t.prefix(60)) }
            case "LUT_3D_SIZE":
                guard parts.count >= 2, let n = Int(parts[1]) else { throw ParseError.badNumber(line: lineNumber) }
                guard (2...65).contains(n) else { throw ParseError.unsupportedSize(n) }
                size = n
            case "LUT_1D_SIZE":
                throw ParseError.oneDimensional
            case "DOMAIN_MIN":
                domainMin = parts.dropFirst().prefix(3).compactMap { Float($0) }.filter(\.isFinite)
                if domainMin.count != 3 { throw ParseError.badNumber(line: lineNumber) }
            case "DOMAIN_MAX":
                domainMax = parts.dropFirst().prefix(3).compactMap { Float($0) }.filter(\.isFinite)
                if domainMax.count != 3 { throw ParseError.badNumber(line: lineNumber) }
            case "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE":
                continue
            default:
                guard parts.count >= 3 else { continue }
                guard let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) else {
                    // Unknown keyword lines (some tools add their own) are skipped; numbers that fail are errors.
                    if Float(parts[0]) != nil { throw ParseError.badNumber(line: lineNumber) }
                    continue
                }
                // "nan" and "inf" parse as numbers but would paint garbage pixels.
                guard r.isFinite, g.isFinite, b.isFinite else { throw ParseError.badNumber(line: lineNumber) }
                values.append(r); values.append(g); values.append(b)
            }
        }
        guard let n = size else { throw ParseError.missingSize }
        let expected = n * n * n
        guard values.count / 3 == expected else { throw ParseError.wrongCount(expected: expected, found: values.count / 3) }
        var rgba = [Float](repeating: 1, count: expected * 4)
        for i in 0..<expected {
            for c in 0..<3 {
                let span = max(domainMax[c] - domainMin[c], 1e-6)
                rgba[i * 4 + c] = min(max((values[i * 3 + c] - domainMin[c]) / span, 0), 1)
            }
        }
        return CubeLUT(title: title, dimension: n, data: rgba.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// Writes a LUT back out (used to bake presets into a .cube that other apps can open).
    static func serialize(title: String, dimension n: Int, data: Data) -> String {
        var out = "TITLE \"\(title)\"\nLUT_3D_SIZE \(n)\n"
        data.withUnsafeBytes { raw in
            let floats = raw.bindMemory(to: Float.self)
            for i in 0..<(n * n * n) {
                out += String(format: "%.6f %.6f %.6f\n", floats[i * 4], floats[i * 4 + 1], floats[i * 4 + 2])
            }
        }
        return out
    }
}
