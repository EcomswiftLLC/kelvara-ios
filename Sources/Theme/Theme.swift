import SwiftUI
import UIKit

/// Kelvara design tokens (docs/DESIGN.md). Every color, size and font of the app lives here.
///
/// A neutral darkroom: the greys carry no tint at all, so the interface never shifts how a photo's color is judged.
/// One warm accent ("tungsten") marks selection and the primary action; the cool "daylight" partner appears only
/// inside the Kelvin gradient of the brand mark and the temperature slider.
enum KV {
    enum Palette {
        /// App background. Pure neutral, no blue or warm cast.
        static let graphite = Color(hex: 0x111111)
        /// Panels, sheets, inspector.
        static let slate = Color(hex: 0x1B1B1C)
        /// Raised controls: chips, slider tracks, pressed rows.
        static let raised = Color(hex: 0x262628)
        static let raisedStrong = Color(hex: 0x323235)
        static let line = Color.white.opacity(0.08)
        static let lineStrong = Color.white.opacity(0.16)
        /// Primary text (16.9:1 on graphite).
        static let paper = Color(hex: 0xECEBE8)
        /// Secondary text (8.0:1 on graphite, 6.9:1 on raised).
        static let ash = Color(hex: 0xA6A5A2)
        /// Tertiary: large text and icons only.
        static let smoke = Color(hex: 0x76757A)
        /// The accent: selection, primary button, active slider fill (10.6:1 on graphite).
        static let tungsten = Color(hex: 0xE9B872)
        static let tungstenDeep = Color(hex: 0xC99550)
        /// Text and icons on tungsten (10.2:1).
        static let onTungsten = Color(hex: 0x231705)
        /// Cool partner of the Kelvin gradient. Never used alone as an accent.
        static let daylight = Color(hex: 0x8FB8E8)
        static let success = Color(hex: 0x7ACB8F)
        static let warning = Color(hex: 0xF0C35A)
        static let danger = Color(hex: 0xFF8B7E)
        /// Clipping overlay colors on the canvas.
        static let clipHigh = Color(hex: 0xFF4D4D)
        static let clipLow = Color(hex: 0x3D7BFF)

        /// Warm-to-cool, as color temperature runs: 2700 K to 9000 K.
        static let kelvin = LinearGradient(
            colors: [Color(hex: 0xF0A45A), Color(hex: 0xE9B872), Color(hex: 0xEDE6D6), Color(hex: 0xB9D0EC), Color(hex: 0x8FB8E8)],
            startPoint: .leading, endPoint: .trailing
        )
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
    }

    enum Radius {
        static let chip: CGFloat = 10
        static let control: CGFloat = 12
        static let tile: CGFloat = 16
        static let panel: CGFloat = 22
    }

    enum Layout {
        static let readable: CGFloat = 760
        static let inspector: CGFloat = 360
        static let sidebar: CGFloat = 260
    }

    enum Font {
        private static func scaled(_ size: CGFloat, _ style: UIFont.TextStyle, cap: CGFloat) -> CGFloat {
            min(UIFontMetrics(forTextStyle: style).scaledValue(for: size), size * cap)
        }
        /// New York (the system serif), for screen titles only: the editorial voice of the brand.
        static func display(_ size: CGFloat = 34) -> SwiftUI.Font {
            .system(size: scaled(size, .largeTitle, cap: 1.5), weight: .medium, design: .serif)
        }
        static func title(_ size: CGFloat = 20) -> SwiftUI.Font {
            .system(size: scaled(size, .title3, cap: 1.6), weight: .semibold)
        }
        static let headline = SwiftUI.Font.system(.headline).weight(.semibold)
        static let body = SwiftUI.Font.system(.body)
        static let callout = SwiftUI.Font.system(.callout)
        static let label = SwiftUI.Font.system(.subheadline).weight(.medium)
        static let caption = SwiftUI.Font.system(.caption)
        /// Slider readouts: tabular figures so values do not jitter while dragging.
        static let readout = SwiftUI.Font.system(.subheadline).monospacedDigit().weight(.medium)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension View {
    func kvScreen() -> some View {
        background(KV.Palette.graphite.ignoresSafeArea())
    }

    func kvDisplay(_ size: CGFloat = 34) -> some View {
        font(KV.Font.display(size)).foregroundStyle(KV.Palette.paper)
    }

    func kvTitle(_ size: CGFloat = 20) -> some View {
        font(KV.Font.title(size)).foregroundStyle(KV.Palette.paper)
    }

    func kvPanel(radius: CGFloat = KV.Radius.panel) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(KV.Palette.slate).overlay(shape.strokeBorder(KV.Palette.line, lineWidth: 1))
        }
    }

    func readableWidth(_ width: CGFloat = KV.Layout.readable) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }
}

enum KVAppearance {
    static func configure() {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(hex: 0x111111)
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor(hex: 0xECEBE8)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(hex: 0xECEBE8)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(hex: 0xE9B872)
    }
}
