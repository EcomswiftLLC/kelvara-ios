import SwiftUI

/// The sticker drawings. All of them are Kelvara's own paths on a 100 x 100 board, so they stay sharp at any size and
/// take any color. No emoji and no system symbols end up in a picture.
enum StickerShape: String, CaseIterable, Identifiable {
    // Marks: what a photographer draws on a contact sheet.
    case arrow, risingArrow, curvedArrow, tick, cross, loop, underline, corners, target
    case disc, ring, square, block, triangle, diamond, hexagon, heart, star
    case sparkle, burst, bolt, crown, bubble, banner, pin
    case sun, moon, leaf, flower, cloud, drop, peaks, waves

    enum Category: String, CaseIterable, Identifiable {
        case marks = "Marks", shapes = "Shapes", accents = "Accents", nature = "Nature"
        var id: String { rawValue }
    }

    var id: String { rawValue }

    var category: Category {
        switch self {
        case .arrow, .risingArrow, .curvedArrow, .tick, .cross, .loop, .underline, .corners, .target: return .marks
        case .disc, .ring, .square, .block, .triangle, .diamond, .hexagon, .heart, .star: return .shapes
        case .sparkle, .burst, .bolt, .crown, .bubble, .banner, .pin: return .accents
        case .sun, .moon, .leaf, .flower, .cloud, .drop, .peaks, .waves: return .nature
        }
    }

    /// Read out by VoiceOver.
    var title: String {
        switch self {
        case .arrow: return "Arrow"
        case .risingArrow: return "Rising arrow"
        case .curvedArrow: return "Curved arrow"
        case .tick: return "Tick"
        case .cross: return "Cross"
        case .loop: return "Hand-drawn circle"
        case .underline: return "Underline"
        case .corners: return "Frame corners"
        case .target: return "Target mark"
        case .disc: return "Filled circle"
        case .ring: return "Ring"
        case .square: return "Square outline"
        case .block: return "Filled square"
        case .triangle: return "Triangle"
        case .diamond: return "Diamond"
        case .hexagon: return "Hexagon"
        case .heart: return "Heart"
        case .star: return "Star"
        case .sparkle: return "Sparkle"
        case .burst: return "Burst"
        case .bolt: return "Lightning bolt"
        case .crown: return "Crown"
        case .bubble: return "Speech bubble"
        case .banner: return "Banner"
        case .pin: return "Map pin"
        case .sun: return "Sun"
        case .moon: return "Crescent moon"
        case .leaf: return "Leaf"
        case .flower: return "Flower"
        case .cloud: return "Cloud"
        case .drop: return "Water drop"
        case .peaks: return "Mountains"
        case .waves: return "Waves"
        }
    }

    /// Line drawings are stroked, the rest are filled.
    var isLine: Bool {
        switch self {
        case .arrow, .risingArrow, .curvedArrow, .tick, .cross, .loop, .underline, .corners, .target,
             .ring, .square, .triangle, .hexagon, .sun, .waves:
            return true
        default:
            return false
        }
    }

    /// The drawing on the 100 x 100 board.
    var drawing: Path {
        var path = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ points: [CGPoint], closed: Bool = false) {
            path.addLines(points)
            if closed { path.closeSubpath() }
        }
        /// A point on a circle round the middle of the board; 0 degrees is up.
        func around(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
            let angle = degrees * .pi / 180
            return point(50 + radius * sin(angle), 50 - radius * cos(angle))
        }
        func curve(to end: CGPoint, _ first: CGPoint, _ second: CGPoint) {
            path.addCurve(to: end, control1: first, control2: second)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }

        switch self {
        case .arrow:
            line([point(12, 50), point(86, 50)])
            line([point(62, 26), point(86, 50), point(62, 74)])
        case .risingArrow:
            line([point(18, 82), point(80, 20)])
            line([point(46, 20), point(80, 20), point(80, 54)])
        case .curvedArrow:
            path.move(to: point(16, 82))
            path.addQuadCurve(to: point(82, 34), control: point(20, 22))
            line([point(66, 16), point(82, 34), point(61, 47)])
        case .tick:
            line([point(14, 54), point(39, 78), point(86, 24)])
        case .cross:
            line([point(22, 22), point(78, 78)])
            line([point(78, 22), point(22, 78)])
        case .loop:
            path.move(to: point(62, 20))
            curve(to: point(9, 52), point(32, 12), point(9, 30))
            curve(to: point(50, 84), point(9, 72), point(27, 84))
            curve(to: point(92, 50), point(76, 84), point(92, 69))
            curve(to: point(42, 14), point(92, 27), point(70, 12))
        case .underline:
            path.move(to: point(8, 58))
            curve(to: point(92, 44), point(32, 47), point(64, 42))
            path.move(to: point(22, 74))
            path.addQuadCurve(to: point(80, 66), control: point(50, 63))
        case .corners:
            line([point(12, 36), point(12, 12), point(36, 12)])
            line([point(64, 12), point(88, 12), point(88, 36)])
            line([point(88, 64), point(88, 88), point(64, 88)])
            line([point(36, 88), point(12, 88), point(12, 64)])
        case .target:
            circle(50, 50, 26)
            line([point(50, 8), point(50, 92)])
            line([point(8, 50), point(92, 50)])
        case .disc:
            circle(50, 50, 42)
        case .ring:
            circle(50, 50, 40)
        case .square:
            path.addRoundedRect(in: CGRect(x: 12, y: 12, width: 76, height: 76), cornerSize: CGSize(width: 4, height: 4))
        case .block:
            path.addRoundedRect(in: CGRect(x: 12, y: 12, width: 76, height: 76), cornerSize: CGSize(width: 8, height: 8))
        case .triangle:
            line([point(50, 14), point(90, 82), point(10, 82)], closed: true)
        case .diamond:
            line([point(50, 6), point(84, 50), point(50, 94), point(16, 50)], closed: true)
        case .hexagon:
            line((0..<6).map { around(42, CGFloat($0) * 60) }, closed: true)
        case .heart:
            path.move(to: point(50, 88))
            curve(to: point(6, 36), point(22, 70), point(6, 54))
            curve(to: point(50, 28), point(6, 10), point(40, 8))
            curve(to: point(94, 36), point(60, 8), point(94, 10))
            curve(to: point(50, 88), point(94, 54), point(78, 70))
            path.closeSubpath()
        case .star:
            line((0..<10).map { around($0 % 2 == 0 ? 48 : 20, CGFloat($0) * 36) }, closed: true)
        case .sparkle:
            path.move(to: point(50, 4))
            path.addQuadCurve(to: point(96, 50), control: point(56, 44))
            path.addQuadCurve(to: point(50, 96), control: point(56, 56))
            path.addQuadCurve(to: point(4, 50), control: point(44, 56))
            path.addQuadCurve(to: point(50, 4), control: point(44, 44))
            path.closeSubpath()
        case .burst:
            line((0..<28).map { around($0 % 2 == 0 ? 47 : 36, CGFloat($0) * 360 / 28) }, closed: true)
        case .bolt:
            line([point(58, 4), point(18, 56), point(45, 56), point(36, 96), point(82, 40), point(54, 40)], closed: true)
        case .crown:
            line([point(14, 72), point(8, 26), point(32, 47), point(50, 16), point(68, 47), point(92, 26), point(86, 72)],
                 closed: true)
            path.addRoundedRect(in: CGRect(x: 14, y: 78, width: 72, height: 10), cornerSize: CGSize(width: 3, height: 3))
        case .bubble:
            path.move(to: point(22, 12))
            path.addLine(to: point(78, 12))
            path.addQuadCurve(to: point(94, 28), control: point(94, 12))
            path.addLine(to: point(94, 56))
            path.addQuadCurve(to: point(78, 72), control: point(94, 72))
            path.addLine(to: point(46, 72))
            path.addLine(to: point(24, 92))
            path.addLine(to: point(28, 72))
            path.addLine(to: point(22, 72))
            path.addQuadCurve(to: point(6, 56), control: point(6, 72))
            path.addLine(to: point(6, 28))
            path.addQuadCurve(to: point(22, 12), control: point(6, 12))
            path.closeSubpath()
        case .banner:
            line([point(4, 30), point(96, 30), point(82, 50), point(96, 70), point(4, 70), point(18, 50)], closed: true)
        case .pin:
            path.move(to: point(50, 96))
            curve(to: point(16, 38), point(34, 76), point(16, 58))
            curve(to: point(50, 4), point(16, 19), point(31, 4))
            curve(to: point(84, 38), point(69, 4), point(84, 19))
            curve(to: point(50, 96), point(84, 58), point(66, 76))
            path.closeSubpath()
            circle(50, 37, 13)
        case .sun:
            circle(50, 50, 20)
            for index in 0..<8 {
                let degrees = CGFloat(index) * 45
                line([around(33, degrees), around(44, degrees)])
            }
        case .moon:
            path.move(to: point(66, 8))
            curve(to: point(10, 52), point(34, 8), point(10, 26))
            curve(to: point(54, 94), point(10, 76), point(29, 94))
            curve(to: point(90, 74), point(70, 94), point(82, 86))
            curve(to: point(44, 40), point(64, 76), point(44, 62))
            curve(to: point(66, 8), point(44, 26), point(52, 14))
            path.closeSubpath()
        case .leaf:
            path.move(to: point(22, 78))
            curve(to: point(90, 10), point(14, 36), point(46, 12))
            curve(to: point(22, 78), point(88, 56), point(64, 86))
            path.closeSubpath()
            line([point(20, 71), point(29, 80), point(13, 95), point(6, 88)], closed: true)
        case .flower:
            path.move(to: around(24, -30))
            for index in 0..<6 {
                let degrees = CGFloat(index) * 60
                curve(to: around(24, degrees + 30), around(54, degrees - 24), around(54, degrees + 24))
            }
            path.closeSubpath()
            circle(50, 50, 11)
        case .cloud:
            circle(30, 58, 22)
            circle(52, 42, 26)
            circle(70, 58, 22)
            path.addRect(CGRect(x: 30, y: 56, width: 40, height: 24))
        case .drop:
            path.move(to: point(50, 4))
            curve(to: point(82, 64), point(62, 26), point(82, 44))
            curve(to: point(50, 96), point(82, 82), point(68, 96))
            curve(to: point(18, 64), point(32, 96), point(18, 82))
            curve(to: point(50, 4), point(18, 44), point(38, 26))
            path.closeSubpath()
        case .peaks:
            line([point(4, 84), point(36, 24), point(53, 55), point(67, 38), point(96, 84)], closed: true)
        case .waves:
            for y in [CGFloat(38), 64] {
                path.move(to: point(8, y))
                path.addQuadCurve(to: point(36, y), control: point(22, y - 18))
                path.addQuadCurve(to: point(64, y), control: point(50, y + 18))
                path.addQuadCurve(to: point(92, y), control: point(78, y - 18))
            }
        }
        return path
    }
}

/// One sticker drawing in one color, filling the square it is given.
struct StickerArt: View {
    let shape: StickerShape
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let path = shape.drawing.applying(CGAffineTransform(scaleX: side / 100, y: side / 100))
            if shape.isLine {
                path.stroke(color, style: StrokeStyle(lineWidth: side * 0.09, lineCap: .round, lineJoin: .round))
            } else {
                // Even-odd fill cuts the holes of the pin and the flower; the cloud is several overlapping parts.
                path.fill(color, style: FillStyle(eoFill: shape == .pin || shape == .flower))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
