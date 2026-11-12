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
        guard deviceClass(make: make, model: model).isPhone, let lens = nonBlank(lens)?.lowercased() else { return nil }
        if lens.contains("front") { return .front }
        guard lens.contains("back") else { return nil }
        if lens.contains("telephoto") { return .backTelephoto }
        if lens.contains("ultra wide") { return .backUltraWide }
        guard let millimetres = lensMillimetres(lens) ?? focalLength, millimetres > 0 else { return .backMain }
        if millimetres < ultraWideBelowMillimetres { return .backUltraWide }
        if millimetres >= telephotoFromMillimetres { return .backTelephoto }
        let camera = camera(make: make, model: model) ?? ""
        if shortTelephotos.contains(where: { camera.hasPrefix($0.modelPrefix) && abs($0.millimetres - millimetres) < 0.05 }) {
            return .backTelephoto
        }
        return .backMain
    }

    /// The actual focal length written in a lens name: "… 5.1mm f/1.6" → 5.1.
    static func lensMillimetres(_ lens: String) -> Double? {
        guard let match = lens.range(of: #"(\d+(\.\d+)?) ?mm"#, options: .regularExpression) else { return nil }
        return Double(lens[match].filter { $0.isNumber || $0 == "." })
    }
}
