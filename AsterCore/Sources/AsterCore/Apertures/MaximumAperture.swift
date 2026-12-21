import Foundation

/// M33-01: each photo's maximum aperture and its lens's specification, as read from the files on
/// a scan, kept in the open attributes table (no schema change).
public enum MaximumAperture {
    /// The photo's own maximum aperture, as an f-number (the EXIF maximum aperture value, which
    /// files store in stops, converted). Every photo a 1.5.0 scan reads has this row: a number, or
    /// 0 when its file gives none, so a source read under 1.5.0 can be told from one that is not.
    public static let fileKey = "maxAperture"
    /// The lens specification: "18,55,2.8,4" (shortest and longest focal length, the maximum
    /// aperture at each end), where the file has one.
    public static let specificationKey = "lensSpecification"
}

extension MaximumAperture {
    /// An f-number from an APEX aperture value, as EXIF and Lightroom store the maximum
    /// aperture: f = 2^(v/2). `nil` for none, zero or less (some cameras write 0 for unknown)
    /// or beyond f/0.7 to f/32.
    public static func fNumber(apex: Double?) -> Double? {
        guard let apex, apex.isFinite, apex > 0 else { return nil }
        let f = pow(2, apex / 2)
        return (0.7...32).contains(f) ? (f * 100).rounded() / 100 : nil
    }

    /// A lens specification read from a file: shortest and longest focal length, and the
    /// maximum aperture at each end (EXIF's LensSpecification).
    public struct Specification: Sendable, Hashable {
        public let shortest: Double
        public let longest: Double
        public let wide: Double
        public let long: Double

        public init(shortest: Double, longest: Double, wide: Double, long: Double) {
            self.shortest = shortest
            self.longest = longest
            self.wide = wide
            self.long = long
        }

        /// From EXIF's four numbers; `nil` when any is missing or not plausible. A long-end
        /// aperture of 0 (written by some primes) is the wide one.
        public init?(_ numbers: [Double]) {
            guard numbers.count == 4, numbers[0] > 0, numbers[1] >= numbers[0], numbers[2] >= 0.7, numbers[2] <= 32 else { return nil }
            shortest = numbers[0]
            longest = numbers[1]
            wide = numbers[2]
            long = numbers[3] >= numbers[2] && numbers[3] <= 32 ? numbers[3] : numbers[2]
        }

        /// As stored: "18,55,2.8,4".
        public var text: String { [shortest, longest, wide, long].map { $0.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }.joined(separator: ",") }

        public init?(text: String) {
            let numbers = text.split(separator: ",").compactMap { Double($0) }
            self.init(numbers)
        }

        public var isPrime: Bool { shortest == longest || wide == long }
    }

    /// The two attribute rows a 1.5.0 scan writes for a photo: the maximum aperture (0 when the
    /// file gives none) and, where there is one, the lens specification.
    public static func attributes(maximum: Double?, specification: Specification?) -> [String: AttributeValue] {
        var attributes: [String: AttributeValue] = [fileKey: .double(maximum ?? 0)]
        if let specification { attributes[specificationKey] = .text(specification.text) }
        return attributes
    }

    /// A photo read under 1.5.0 has the maximum aperture row, whatever its value.
    public static func wasRead(_ item: MediaItem) -> Bool { item.attributes[fileKey] != nil }
}

extension MediaStore {
    /// M33-03: whether a source was last scanned before 1.5.0, so its photos' maximum apertures
    /// are not read yet: a photo whose header was read has no maximum aperture row. Apple Photos'
    /// photos whose header was never read (still to read, in iCloud only, unreadable, or from the
    /// Photos library's database) do not count. The sample is made from code and never needs it.
    public func needsRescanForMaximums(_ sourceId: Int64) throws -> Bool {
        // An Apple Photos photo with no header state is still to be read: not a photo of before 1.5.0.
        let isPhotos = try sources().first { $0.id == sourceId }?.kind == ApplePhotosSource.kind
        return try writer.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM media_item m
                  WHERE m.source_id = ? AND m.media_kind = 'photo'
                    AND NOT EXISTS (SELECT 1 FROM item_attribute a WHERE a.item_id = m.id AND a.key = ?)
                    AND COALESCE((SELECT h.value FROM item_attribute h WHERE h.item_id = m.id AND h.key = ?), ?) = 'read')
                """, arguments: [sourceId, MaximumAperture.fileKey, ApplePhotosHeader.stateKey, isPhotos ? "pending" : "read"]) ?? false
        }
    }
}
