import SwiftUI

/// One of the six accent presets from `design/tokens.json`, or a custom colour.
enum AccentChoice: Hashable, Sendable {
    case preset(AccentPreset)
    case custom(RGB)

    static let `default` = AccentChoice.preset(.cyan)

    var rgb: RGB {
        switch self {
        case .preset(let preset): preset.rgb
        case .custom(let rgb): rgb
        }
    }

    var name: String {
        switch self {
        case .preset(let preset): preset.name
        case .custom: "Custom"
        }
    }

    /// Stored as a preset name or a `#RRGGBB` string.
    var storageValue: String {
        switch self {
        case .preset(let preset): preset.name
        case .custom(let rgb): rgb.hexString
        }
    }

    init(storageValue: String) {
        if let preset = AccentPreset.allCases.first(where: { $0.name == storageValue }) {
            self = .preset(preset)
        } else if let rgb = RGB(hexString: storageValue) {
            self = .custom(rgb)
        } else {
            self = .default
        }
    }
}

enum AccentPreset: String, CaseIterable, Sendable {
    case cyan, safelight, crimson, garnet, marigold, aster

    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    var rgb: RGB {
        switch self {
        case .cyan: RGB(hex: 0x19C3D9)
        case .safelight: RGB(hex: 0xF0532D)
        case .crimson: RGB(hex: 0xDC143C)
        case .garnet: RGB(hex: 0x8E1B2E)
        case .marigold: RGB(hex: 0xF2B91D)
        case .aster: RGB(hex: 0x8E6FF7)
        }
    }
}

/// The accent and the colours derived from it by the rules in tokens.json.
struct AccentColors: Hashable, Sendable {
    let rgb: RGB

    /// Headlines, the selected statistic, main buttons, the largest series.
    var accent: Color { rgb.color }

    /// Text on an accent fill: dark when the accent's luminance is above 0.3.
    var onAccent: Color { rgb.luminance > 0.3 ? Theme.panelInk : Theme.ink }

    /// The second series of the same brand: the accent mixed 45% with the panel.
    var tint: RGB { rgb.mixed(with: RGB(hex: 0xF3F1EC), fraction: 0.45) }
}

/// The user's appearance choice, stored on this Mac and shared by every view.
@MainActor @Observable
final class Appearance {
    static let storageKey = "accent"

    var accentChoice: AccentChoice {
        didSet { if !reloading { defaults.set(accentChoice.storageValue, forKey: Self.storageKey) } }
    }
    private var reloading = false

    /// Reads the stored choice again without writing it back: after a reset the default.
    func reload() {
        reloading = true
        accentChoice = AccentChoice(storageValue: defaults.string(forKey: Self.storageKey) ?? "")
        reloading = false
    }

    var colors: AccentColors { AccentColors(rgb: accentChoice.rgb) }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accentChoice = AccentChoice(storageValue: defaults.string(forKey: Self.storageKey) ?? "")
    }
}

extension EnvironmentValues {
    @Entry var accentColors = AccentColors(rgb: AccentChoice.default.rgb)
}
