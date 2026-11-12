import Foundation

/// The kind of device a photo was taken with. The app draws one glyph per
/// class (from `design/icons.json`); iPhones and iPads use system symbols.
public enum DeviceClass: String, Sendable, Hashable, CaseIterable {
    case dslr, mirrorless, rangefinder, compact, superzoom
    case phoneModern, phoneHomeButton, phoneClassic
    case tablet, drone, actionCamera, unknown

    public var isPhone: Bool {
        switch self {
        case .phoneModern, .phoneHomeButton, .phoneClassic: true
        default: false
        }
    }

    /// Lower-case words for the line under a camera name: "Nikon · DSLR".
    public var displayName: String {
        switch self {
        case .dslr: "DSLR"
        case .mirrorless: "mirrorless"
        case .rangefinder: "rangefinder style"
        case .compact: "compact"
        case .superzoom: "superzoom"
        case .phoneModern, .phoneHomeButton, .phoneClassic: "phone"
        case .tablet: "tablet"
        case .drone: "drone"
        case .actionCamera: "action camera"
        case .unknown: "camera"
        }
    }
}

extension CleanUp {
    /// One rule: models of `brand` whose clean camera name matches `pattern`
    /// (a regular expression anchored at the start, case-insensitive) are `deviceClass`.
    /// The first matching rule wins, so specific rules come before general ones.
    static let deviceRules: [(brand: String, pattern: String, deviceClass: DeviceClass)] = [
        ("Nikon", #"D\d"#, .dslr),
        ("Nikon", #"Z ?\d|Zf"#, .mirrorless),
        ("Nikon", #"COOLPIX|E\d"#, .compact),
        ("Canon", #"EOS R|EOS M"#, .mirrorless),
        ("Canon", #"EOS"#, .dslr),
        ("Canon", #"PowerShot SX"#, .superzoom),
        ("Canon", #"PowerShot|IXUS|DIGITAL IXUS|IXY"#, .compact),
        ("Fujifilm", #"X-T|X-S|X-H|X-A|X-M"#, .mirrorless),
        ("Fujifilm", #"X-E|X-Pro|X100"#, .rangefinder),
        ("Fujifilm", #"GFX"#, .mirrorless),
        ("Fujifilm", #"FinePix S|FinePix HS"#, .superzoom),
        ("Fujifilm", #"FinePix|XF\d|X\d\d"#, .compact),
        ("Sony", #"ILCE-6"#, .rangefinder),
        ("Sony", #"ILCE|NEX"#, .mirrorless),
        ("Sony", #"SLT|DSLR"#, .dslr),
        ("Sony", #"DSC-H|DSC-HX|DSC-RX10|DSC-F828"#, .superzoom),
        ("Sony", #"DSC"#, .compact),
        ("Sony", #"Xperia|SO-|SOV|[A-Z]{1,2}\d{2,4}[a-z]?$"#, .phoneModern),
        ("Panasonic", #"DMC-FZ|DC-FZ"#, .superzoom),
        ("Panasonic", #"DMC-G|DC-G|DC-S|DMC-GX|DC-GH"#, .mirrorless),
        ("Panasonic", #"DMC|DC-"#, .compact),
        ("Olympus", #".*UZ"#, .superzoom),
        ("Olympus", #"E-M|E-P|PEN"#, .mirrorless),
        ("Olympus", #"E-\d"#, .dslr),
        ("Olympus", #"."#, .compact),
        ("Apple", #"iPad"#, .tablet),
        ("Apple", #"iPhone (SE|[3-8](s| Plus|s Plus)?)( \(.*\))?$"#, .phoneHomeButton),
        ("Apple", #"iPhone"#, .phoneModern),
        ("Nokia", #"Lumia|[1-9]\.\d|X\d|G\d"#, .phoneModern),
        ("Nokia", #"."#, .phoneClassic),
        ("Sony Ericsson", #"."#, .phoneClassic),
        ("DJI", #"FC\d|L\d|Mavic|Mini|Air"#, .drone),
        ("DJI", #"OT|Osmo|Pocket|Action"#, .actionCamera),
        ("GoPro", #"."#, .actionCamera),
        ("Insta360", #"."#, .actionCamera),
        ("Xiaomi", #"."#, .phoneModern),
        ("Motorola", #"."#, .phoneModern),
        ("Samsung", #"SM-|Galaxy|GT-"#, .phoneModern),
        ("Google", #"Pixel"#, .phoneModern),
        ("Huawei", #"."#, .phoneModern),
        ("OnePlus", #"."#, .phoneModern),
        ("HP", #"PhotoSmart"#, .compact),
        ("Leica", #"M\d|M "#, .rangefinder),
        ("Pentax", #"K"#, .dslr),
        ("Ricoh", #"GR"#, .compact),
        ("Kodak", #"."#, .compact),
        ("Casio", #"."#, .compact),
    ]

    private static let compiledDeviceRules: [(brand: String, regex: NSRegularExpression, deviceClass: DeviceClass)] =
        deviceRules.map { rule in
            (rule.brand, try! NSRegularExpression(pattern: "^(?:" + rule.pattern + ")", options: [.caseInsensitive]), rule.deviceClass)
        }

    /// The device class for a camera group key (`Brand · Camera`).
    public static func deviceClass(cameraKey: String) -> DeviceClass {
        let parts = splitCameraKey(cameraKey)
        return deviceClass(make: parts.brand, model: parts.camera)
    }

    /// The device class for a raw make and model, from the built-in rules.
    public static func deviceClass(make: String?, model: String?) -> DeviceClass {
        guard let brand = brand(make: make, model: model), let camera = camera(make: make, model: model) else { return .unknown }
        let range = NSRange(camera.startIndex..., in: camera)
        for rule in compiledDeviceRules where rule.brand == brand {
            if rule.regex.firstMatch(in: camera, range: range) != nil { return rule.deviceClass }
        }
        return .unknown
    }
}
