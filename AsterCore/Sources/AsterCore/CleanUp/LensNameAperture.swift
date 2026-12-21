import Foundation

/// The maximum aperture a lens's name gives (1.5.0, M32-00): the f-number at its widest, and
/// for a zoom whose widest changes along its range, the f-number at its long end too.
public struct NamedAperture: Sendable, Hashable {
    /// At the short end, or at every focal length of a prime or a constant zoom: 1.4 for "F1.4".
    public let wide: Double
    /// At the long end of a variable zoom: 4 for "F2.8-4"; `nil` when constant.
    public let long: Double?

    public init(wide: Double, long: Double? = nil) {
        self.wide = wide
        self.long = long
    }
}

extension CleanUp {
    /// The spec's name rule: the maximum aperture written in a lens's name, as makers and
    /// Lightroom write it: "XF23mmF1.4 R LM WR", "85.0 mm f/1.8", "F/2.8", "F2.8-4", "1:1.8",
    /// "12-32/F3.5-5.6". The first such mention counts. `nil` when the name has none, and for
    /// a name that mentions a teleconverter or an extender, whose widest the name does not give.
    ///
    /// An "F" counts only at the start of a word or straight after "mm" ("23mmF1.4"), so the
    /// F of "XF", "EF" or "AF" never does; and its number cannot start with a 0 unless it is
    /// below 1 ("F0.95"), so a model code such as Tamron's "F012N" is not an aperture.
    /// Anything wider than f/0.7 or narrower than f/32 is not a lens's widest and is not used.
    public static func maximumAperture(fromLensName name: String) -> NamedAperture? {
        let range = NSRange(name.startIndex..., in: name)
        guard teleconverter.firstMatch(in: name, range: range) == nil else { return nil }
        for pattern in [fNumber, ratio] {
            guard let match = pattern.firstMatch(in: name, range: range),
                  let wideRange = Range(match.range(at: 1), in: name), let wide = Double(name[wideRange]) else { continue }
            let long = Range(match.range(at: 2), in: name).flatMap { Double(name[$0]) }
            guard (0.7...32).contains(wide) else { return nil }
            return NamedAperture(wide: wide, long: long.flatMap { $0 > wide && $0 <= 32 ? $0 : nil })
        }
        // M33-00e: "75/1.2", a focal length and the maximum with no "F".
        return focalSlashAperture(name, in: range).map { NamedAperture(wide: $0) }
    }

    /// M33-00e: "75/1.2" with no "F": a whole focal length of 8 to 1,200 mm, a slash, and an f-number
    /// lenses are made with at their widest (`slashedMaximums`), standing as words of their own.
    private static func focalSlashAperture(_ name: String, in range: NSRange) -> Double? {
        guard let match = focalSlash.firstMatch(in: name, range: range),
              let focalRange = Range(match.range(at: 1), in: name), let focal = Int(name[focalRange]),
              let apertureRange = Range(match.range(at: 2), in: name), let aperture = Double(name[apertureRange]),
              (8...1200).contains(focal), slashedMaximums.contains(aperture) else { return nil }
        return aperture
    }

    /// The widest apertures lenses are made with: what "75/1.2" may end in.
    static let slashedMaximums: Set<Double> = [0.95, 1.1, 1.2, 1.4, 1.5, 1.7, 1.8, 1.9, 2, 2.2, 2.5, 2.8, 3.5, 4, 4.5, 5.6]
    private static let focalSlash = try! NSRegularExpression(pattern: #"(?<![\d.,/])(\d{1,4})\s?/\s?(\d(?:\.\d{1,2})?)(?![\d./])"#)

    /// An f-number: below 1 written "0.95", else not starting with 0; never followed by a digit.
    private static let number = #"(0\.\d+|[1-9]\d?(?:\.\d+)?)(?!\d)"#
    /// "F1.4", "f/1.8", "F/2.8", "F2.8-4", "F 4", at the start of a word or after "mm".
    private static let fNumber = try! NSRegularExpression(
        pattern: #"(?:(?<![A-Za-z0-9])|(?<=mm))f\s?/?\s?"# + number + #"(?:\s?[-–]\s?"# + number + ")?",
        options: [.caseInsensitive])
    /// "1:1.8", "1:2.8-4", as Leica and older lenses write it.
    private static let ratio = try! NSRegularExpression(
        pattern: #"(?<![\d.])1\s?:\s?"# + number + #"(?:\s?[-–]\s?"# + number + ")?")
    /// A teleconverter or an extender, by word or by its factor: "1.4x", "2X", "2.0×".
    private static let teleconverter = try! NSRegularExpression(
        pattern: #"tele\s?converter|extender|converter|(?<![\d.])(?:1\.4|1\.7|2(?:\.0)?|3)\s?[x×](?![a-z])"#,
        options: [.caseInsensitive])
}
