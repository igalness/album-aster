import Foundation

/// An sRGB colour as numbers from 0 to 1, for the colour rules the core computes.
public struct SRGBColor: Hashable, Sendable {
    public var red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    public var hexString: String {
        let bytes = [red, green, blue].map { min(max(Int(($0 * 255).rounded()), 0), 255) }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }

    /// This colour mixed with `other`, `fraction` of this one (CSS color-mix in sRGB).
    public func mixed(with other: SRGBColor, fraction: Double) -> SRGBColor {
        SRGBColor(red: red * fraction + other.red * (1 - fraction),
                  green: green * fraction + other.green * (1 - fraction),
                  blue: blue * fraction + other.blue * (1 - fraction))
    }
}

/// M26-00b: the shades of an ordered split (Focal range), `orderedRamp` in tokens.json.
/// Each value's shade is equally spaced in lightness on the CIE L* scale, from `lightest`
/// for the first to `darkest` for the last. A shade lighter than the accent is the accent
/// mixed with `light` (the panel colour), a darker one the accent mixed with `dark` (the
/// ink); a target equal to the accent's own lightness is the accent.
public enum OrderedRamp {
    /// CIE L*, from the sRGB values through linear light and relative luminance, with the
    /// linearisation the accent rule uses for luminance.
    public static func lightness(_ color: SRGBColor) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
        let delta = 6.0 / 29
        let f = y > delta * delta * delta ? cbrt(y) : y / (3 * delta * delta) + 4.0 / 29
        return 116 * f - 16
    }

    /// The target lightness of step `step` of `steps`, evenly from `lightest` to `darkest`.
    public static func targetLightness(step: Int, of steps: Int, lightest: Double, darkest: Double) -> Double {
        guard steps > 1 else { return lightest }
        return lightest + (darkest - lightest) * Double(min(max(step, 0), steps - 1)) / Double(steps - 1)
    }

    /// The shade of step `step` of `steps`: the mix of the accent whose L* is the step's target.
    public static func shade(step: Int, of steps: Int, accent: SRGBColor, light: SRGBColor, dark: SRGBColor,
                             lightest: Double, darkest: Double) -> SRGBColor {
        let target = targetLightness(step: step, of: steps, lightest: lightest, darkest: darkest)
        let own = lightness(accent)
        guard abs(target - own) > 1e-9 else { return accent }
        let other = target > own ? light : dark
        // The mix's lightness moves steadily from the other colour's (no accent) to the
        // accent's own (all accent); find the share of the accent that gives the target.
        var low = 0.0, high = 1.0
        let otherLightness = lightness(other)
        for _ in 0..<60 {
            let middle = (low + high) / 2
            let l = lightness(accent.mixed(with: other, fraction: middle))
            // Toward the other colour's lightness means too little accent.
            if abs(l - otherLightness) < abs(target - otherLightness) { low = middle } else { high = middle }
        }
        return accent.mixed(with: other, fraction: (low + high) / 2)
    }
}
