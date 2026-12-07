import Foundation

/// Which of a phone's cameras took a photo.
public enum PhoneCamera: String, Sendable, Hashable, CaseIterable {
    case front
    case backUltraWide
    case backMain
    case backTelephoto

    public var displayName: String {
        switch self {
        case .front: "Front"
        case .backUltraWide: "Back ultra wide"
        case .backMain: "Back main"
        case .backTelephoto: "Back telephoto"
        }
    }
}

extension CleanUp {
    /// Below this actual focal length a back lens is the ultra wide. iPhone
    /// ultra wides are 1.54 to 2.22 mm; main cameras start near 4 mm.
    static let ultraWideBelowMillimetres = 3.0
    /// From this actual focal length a back lens is a telephoto. Main
    /// cameras reach 6.86 mm (iPhone 14 Pro); later telephotos are 9 mm and up.
    static let telephotoFromMillimetres = 7.5
    /// Earlier telephotos are shorter than the newest main cameras, so they are
    /// listed by model and actual focal length.
    static let shortTelephotos: [(modelPrefix: String, millimetres: Double)] = [
        ("iPhone 7 Plus", 6.6), ("iPhone 8 Plus", 6.6), ("iPhone X", 6.0),
        ("iPhone 11 Pro", 6.0), ("iPhone 12 Pro", 6.0),
    ]

    /// Which camera of a phone took the photo, read from the lens name and its
    /// actual focal length, never from the 35mm equivalent: digital zoom
    /// raises the equivalent without changing the lens. `nil` for a phone
    /// photo with no lens name, and for anything that is not a phone.
    public static func phoneCamera(make: String?, model: String?, lens: String?, focalLength: Double?) -> PhoneCamera? {
        guard deviceClass(make: make, model: model).isPhone, let lens = nonBlank(lens) else { return nil }
        return classifyPhoneLens(lens, focalLength: focalLength, camera: camera(make: make, model: model) ?? "")
    }

    /// The rule shared by `phoneCamera` and `phoneLensLabel`.
    static func classifyPhoneLens(_ lensName: String, focalLength: Double?, camera: String) -> PhoneCamera? {
        let lens = lensName.lowercased()
        if lens.contains("front") { return .front }
        guard lens.contains("back") else { return nil }
        if lens.contains("telephoto") { return .backTelephoto }
        if lens.contains("ultra wide") { return .backUltraWide }
        guard let millimetres = lensMillimetres(lens) ?? focalLength, millimetres > 0 else { return .backMain }
        if millimetres < ultraWideBelowMillimetres { return .backUltraWide }
        if millimetres >= telephotoFromMillimetres { return .backTelephoto }
        if shortTelephotos.contains(where: { camera.hasPrefix($0.modelPrefix) && abs($0.millimetres - millimetres) < 0.05 }) {
            return .backTelephoto
        }
        return .backMain
    }

    /// M28-03: a phone's or tablet's own lens, by its clean name ("iPhone 13 · main"): the
    /// device and which of its cameras. My gear leaves these out (they come with the phone),
    /// and the Lenses list draws a phone for them.
    public static func isDeviceLens(_ lensKey: String) -> Bool {
        (lensKey.hasPrefix("iPhone") || lensKey.hasPrefix("iPad")) && lensKey.contains(cameraKeySeparator)
    }

    /// A short name for an Apple phone or tablet lens: the device, then which
    /// camera. "iPhone 13 back dual wide camera 1.54mm f/2.4" → "iPhone 13 · ultra wide".
    /// `nil` for any other lens.
    public static func phoneLensLabel(_ lens: String) -> String? {
        guard lens.hasPrefix("iPhone") || lens.hasPrefix("iPad"),
              let side = lens.range(of: #" (front|back) "#, options: .regularExpression) else { return nil }
        let device = String(lens[..<side.lowerBound])
        guard let kind = classifyPhoneLens(lens, focalLength: nil, camera: device) else { return nil }
        return device + cameraKeySeparator + phoneLensWords[kind]!
    }

    /// The word for each of a phone's cameras in a clean lens name.
    static let phoneLensWords: [PhoneCamera: String] = [
        .front: "front", .backUltraWide: "ultra wide", .backMain: "main", .backTelephoto: "telephoto",
    ]

    /// The two parts of a clean phone lens name (M21-00a): "iPhone 13 · ultra wide" →
    /// ("iPhone 13", "ultra wide"). `nil` for any other lens.
    public static func phoneLensParts(_ name: String) -> (device: String, camera: String)? {
        guard name.hasPrefix("iPhone") || name.hasPrefix("iPad"),
              let separator = name.range(of: cameraKeySeparator, options: .backwards) else { return nil }
        let word = String(name[separator.upperBound...])
        guard phoneLensWords.values.contains(word) else { return nil }
        return (String(name[..<separator.lowerBound]), word)
    }

    /// The actual focal length written in a lens name: "… 5.1mm f/1.6" → 5.1.
    static func lensMillimetres(_ lens: String) -> Double? {
        guard let match = lens.range(of: #"(\d+(\.\d+)?) ?mm"#, options: .regularExpression) else { return nil }
        return Double(lens[match].filter { $0.isNumber || $0 == "." })
    }
}
