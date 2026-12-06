import SwiftUI

/// Design tokens from `design/tokens.json` (approved canvas "Album Aster
/// macOS screens", 2026-11-12). M2 builds the Dark theme only.
enum Theme {
    // theme.dark
    static let ground = Color(hex: 0x111111)
    static let ink = Color(hex: 0xF3F1EC)
    static let inkSecondary = Color(hex: 0xB5B1A8)
    static let rule = Color(hex: 0x3A3833)
    static let panel = Color(hex: 0xF3F1EC)
    static let panelInk = Color(hex: 0x111111)
    static let panelInkSecondary = Color(hex: 0x4A4741)

    /// Fixed chart colours that stay the same whatever the accent.
    static let chartNeutrals: [RGB] = [0x111111, 0x3D6BE6, 0x8C887F, 0x55524C, 0x9DB4F2, 0xCFCBC2].map(RGB.init(hex:))

    /// `ramp.steps` (M23-05): for ordered values, the accent at these fractions over the
    /// panel colour, lightest first (`ChartPalette.ramp`).
    static let rampSteps: [Double] = [0.25, 0.5, 0.75, 1.0]

    /// `orderedRamp` (M26-00b): the split by Focal range's shades, equally spaced in CIE L*
    /// from `lightest` (the shortest range) to `darkest` (the longest); lighter than the
    /// accent is a mix with `light`, darker a mix with `dark` (`ChartPalette.splitColor`).
    enum OrderedRamp {
        static let lightest = 86.0
        static let darkest = 22.0
        static let light: UInt32 = 0xF3F1EC
        static let dark: UInt32 = 0x111111
    }

    // shape
    static let cornerRadius: CGFloat = 0
    static let ruleWidth: CGFloat = 1.5
    static let minHitTarget: CGFloat = 44

    /// Colours used by the boards that tokens.json does not name: the dashed
    /// "Add folder" border and inactive switch text (Main and StatsBar boards).
    static let dashedBorder = Color(hex: 0x8C887F)
    static let switchInactive = Color(hex: 0x6F6B63)
    static let gridLine = Color(hex: 0xCFCBC2)
    static let mutedBorder = Color(hex: 0x55524C)
}

/// An sRGB colour as numbers, for the accent rules that need arithmetic.
struct RGB: Hashable, Sendable {
    var red: Double, green: Double, blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    /// `#RRGGBB` or `RRGGBB`.
    init?(hexString: String) {
        let digits = hexString.hasPrefix("#") ? String(hexString.dropFirst()) : hexString
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(hex: value)
    }

    var hexString: String {
        let bytes = [red, green, blue].map { Int(($0 * 255).rounded()).clamped(to: 0...255) }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// This colour mixed with `other`, `fraction` of this one (CSS color-mix in sRGB).
    func mixed(with other: RGB, fraction: Double) -> RGB {
        RGB(
            red: red * fraction + other.red * (1 - fraction),
            green: green * fraction + other.green * (1 - fraction),
            blue: blue * fraction + other.blue * (1 - fraction)
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self = RGB(hex: hex).color
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
