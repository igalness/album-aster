/// What kind of media an item is. Charts in 1.0.0 count photos only.
public enum MediaKind: String, Sendable, Hashable, CaseIterable, Codable {
    case photo
    case video
    case screenshot
}

/// A value in the open attributes table. Booleans are stored as `.int(0)` or `.int(1)`.
public enum AttributeValue: Sendable, Hashable {
    case text(String)
    case int(Int64)
    case double(Double)
}

/// One photo, video or screenshot from any source. Every importer writes this
/// same record, so statistics never need to know which library an item came from.
///
/// Raw values are kept exactly as found; clean-up (brands, 35mm-equivalent
/// derivation) is a separate layer. `nil` means the source did not supply the field.
public struct MediaItem: Sendable, Hashable {
    /// The source library's own identifier for this item.
    public var sourceItemId: String
    public var kind: MediaKind

    /// Local time as recorded by the camera, `YYYY-MM-DDTHH:MM:SS`, as found.
    /// May be invalid (for example `0000-00-00T00:00:00`).
    public var captureDate: String?

    public var makeRaw: String?
    public var modelRaw: String?
    /// As found, trimmed. Empty names are stored as `nil`.
    public var lens: String?

    /// Millimetres, as shot.
    public var focalLength: Double?
    /// 35mm-equivalent millimetres, only when the file states it.
    public var focalLength35: Double?
    /// F-number.
    public var aperture: Double?
    /// Seconds.
    public var exposureTime: Double?
    public var iso: Int?
    public var flashFired: Bool?

    public var latitude: Double?
    public var longitude: Double?
    /// ISO 3166-1 alpha-2, upper case.
    public var countryCode: String?
    public var countryName: String?
    public var state: String?
    public var city: String?

    public var width: Int?
    public var height: Int?
    public var orientation: String?

    public var fileName: String?
    /// The file name's extension, upper case.
    public var fileFormat: String?
    public var fileSize: Int64?

    /// Seconds, videos only.
    public var duration: Double?
    /// Frames per second, videos only.
    public var frameRate: Double?

    public var rating: Int?
    /// As found, for example `pick`, `reject`, `unflagged`.
    public var pickFlag: String?
    public var isEdited: Bool?

    /// Many-valued attributes, sorted.
    public var albums: [String] = []
    public var keywords: [String] = []
    public var people: [String] = []

    /// Extras with no typed column. Keys shared across sources are plain
    /// (`focusDistance`); source-specific keys are prefixed (`lightroom.autoTags`).
    public var attributes: [String: AttributeValue] = [:]

    public init(sourceItemId: String, kind: MediaKind) {
        self.sourceItemId = sourceItemId
        self.kind = kind
    }
}
