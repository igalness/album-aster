import Testing
@testable import AsterCore

/// M26-00b: the shades of the split by Focal range. Nine shades of the accent equally
/// spaced in lightness on the CIE L* scale, 86 down to 22: lighter than the accent is the
/// accent mixed with the panel colour, darker is the accent mixed with the ink
/// (`orderedRamp` in design/tokens.json).
@Suite struct OrderedRampTests {
    /// tokens.json `orderedRamp`: the two ends and the two colours it mixes with.
    static let panel = SRGBColor(hex: 0xF3F1EC)
    static let ink = SRGBColor(hex: 0x111111)

    /// tokens.json `accentPresets`: Cyan, Safelight, Crimson, Garnet, Marigold, Aster.
    static let presets: [UInt32] = [0x19C3D9, 0xF0532D, 0xDC143C, 0x8E1B2E, 0xF2B91D, 0x8E6FF7]

    static func shades(_ accent: UInt32, steps: Int = 9) -> [SRGBColor] {
        (0..<steps).map { OrderedRamp.shade(step: $0, of: steps, accent: SRGBColor(hex: accent), light: panel, dark: ink, lightest: 86, darkest: 22) }
    }

    /// The share of `a` in `mix` if `mix` lies on the line from `b` to `a`, else `nil`.
    static func fraction(of mix: SRGBColor, between a: SRGBColor, and b: SRGBColor) -> Double? {
        let pairs = [(mix.red, a.red, b.red), (mix.green, a.green, b.green), (mix.blue, a.blue, b.blue)]
        let fractions = pairs.filter { abs($0.1 - $0.2) > 0.02 }.map { ($0.0 - $0.2) / ($0.1 - $0.2) }
        guard let first = fractions.first, fractions.allSatisfy({ abs($0 - first) < 1e-6 }) else { return nil }
        return first
    }

    @Test func lightnessIsCIELStar() {
        // White is 100, black 0, and mid grey #777777 about 50.
        #expect(abs(OrderedRamp.lightness(SRGBColor(hex: 0xFFFFFF)) - 100) < 0.01)
        #expect(abs(OrderedRamp.lightness(SRGBColor(hex: 0x000000))) < 0.01)
        #expect(abs(OrderedRamp.lightness(SRGBColor(hex: 0x777777)) - 50.0) < 0.5)
        // The default Cyan, as the spec gives it.
        #expect(abs(OrderedRamp.lightness(SRGBColor(hex: 0x19C3D9)) - 72.4) < 0.05)
    }

    @Test(arguments: presets) func everyPresetFallsByEightFromEachRangeToTheNext(accent: UInt32) {
        let lightness = Self.shades(accent).map(OrderedRamp.lightness)
        #expect(Set(Self.shades(accent).map(\.hexString)).count == 9, "the nine shades are all different")
        #expect(abs(lightness[0] - 86) < 0.5)
        for (lighter, darker) in zip(lightness, lightness.dropFirst()) {
            #expect(abs((lighter - darker) - 8) < 0.5)
        }
    }

    @Test(arguments: presets) func lighterIsTowardThePanelDarkerTowardTheInk(accent: UInt32) {
        let rgb = SRGBColor(hex: accent)
        let own = OrderedRamp.lightness(rgb)
        for (index, shade) in Self.shades(accent).enumerated() {
            let target = 86 - 8 * Double(index)
            let toward = target > own ? Self.panel : Self.ink
            // On the line from the accent to the colour it is mixed with.
            let fraction = Self.fraction(of: shade, between: rgb, and: toward)
            #expect(fraction != nil && (0...1).contains(fraction!))
        }
    }

    @Test func theDefaultCyanGivesTheSpecsShades() {
        #expect(Self.shades(0x19C3D9).map(\.hexString)
                == ["#A8E1E5", "#5CD1DF", "#19BCD1", "#18A5B7", "#178E9D", "#167885", "#15636D", "#144E55", "#133A3F"])
        #expect(Self.shades(0xF0532D).map(\.hexString)
                == ["#F2D0C4", "#F2B2A0", "#F19279", "#F16E4E", "#E24F2B", "#BE4427", "#9B3A22", "#79301E", "#58261A"])
    }

    @Test func aTargetAtTheAccentsOwnLightnessIsTheAccent() {
        // A colour whose L* is 54, the fifth target, made from the Cyan.
        let accent = OrderedRamp.shade(step: 4, of: 9, accent: SRGBColor(hex: 0x19C3D9), light: Self.panel, dark: Self.ink,
                                       lightest: 86, darkest: 22)
        let again = OrderedRamp.shade(step: 4, of: 9, accent: accent, light: Self.panel, dark: Self.ink, lightest: 86, darkest: 22)
        #expect(again.hexString == accent.hexString)
    }

    @Test func aShadeDependsOnItsPlaceNotOnTheOthers() {
        // The same step of the same number of steps is the same colour every time.
        #expect(Self.shades(0x19C3D9)[3] == Self.shades(0x19C3D9)[3])
        // One step alone is the lightest end.
        let single = OrderedRamp.shade(step: 0, of: 1, accent: SRGBColor(hex: 0x19C3D9), light: Self.panel, dark: Self.ink,
                                       lightest: 86, darkest: 22)
        #expect(abs(OrderedRamp.lightness(single) - 86) < 0.5)
    }

    @Test func aCustomAccentOutsideTheRangeStillGivesNineShades() {
        // Lighter than every target, and darker than every target.
        for accent: UInt32 in [0xFAF8F0, 0x1A1010] {
            let lightness = Self.shades(accent).map(OrderedRamp.lightness)
            for (lighter, darker) in zip(lightness, lightness.dropFirst()) { #expect(abs((lighter - darker) - 8) < 0.5) }
        }
    }
}
