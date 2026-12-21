import Foundation

/// What pass one learns about one Apple Photos asset without opening its
/// file. Filled from PhotoKit by `PhotoKitLibrary`, and plain data so the
/// mapping can be tested without a photo library.
public struct PhotoAsset: Sendable, Hashable {
    public enum Flag: String, Sendable, Hashable, CaseIterable {
        case livePhoto, portrait, panorama, hdr, burst, screenshot
    }

    public var id: String
    public var kind: MediaKind
    public var creationDate: Date?
    public var modificationDate: Date?
    public var latitude: Double?
    public var longitude: Double?
    public var width: Int?
    public var height: Int?
    public var duration: Double?
    public var isFavorite: Bool
    public var flags: Set<Flag>

    public init(
        id: String, kind: MediaKind, creationDate: Date?, modificationDate: Date?, latitude: Double?, longitude: Double?,
        width: Int?, height: Int?, duration: Double?, isFavorite: Bool, flags: Set<Flag>
    ) {
        self.id = id
        self.kind = kind
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.latitude = latitude
        self.longitude = longitude
        self.width = width
        self.height = height
        self.duration = duration
        self.isFavorite = isFavorite
        self.flags = flags
    }

    /// Identifies this version of the asset: a rescan reuses the cached header
    /// while the identifier and modification date stay the same.
    var stamp: String { "\(modificationDate?.timeIntervalSince1970 ?? 0)" }

    /// The pass-one item: date, location and country, kind, size, flags. With
    /// a cached item for the same unchanged asset, its header fields carry over.
    public func passOneItem(cached: MediaItem?) -> MediaItem {
        if let cached, cached.attributes[ApplePhotosHeader.stampKey] == .text(stamp),
           let state = ApplePhotosHeader.state(of: cached), state == .read || state == .library {
            return cached
        }
        var item = MediaItem(sourceItemId: id, kind: flags.contains(.screenshot) ? .screenshot : kind)
        item.captureDate = creationDate.map(Self.localTime)
        item.latitude = latitude
        item.longitude = longitude
        item.width = width
        item.height = height
        item.duration = duration
        // Photos has favourites only; a favourite is stored as a five-star rating.
        item.rating = isFavorite ? 5 : nil
        for flag in flags where flag != .screenshot { item.attributes["photos.\(flag.rawValue)"] = .int(1) }
        item.attributes[ApplePhotosHeader.stampKey] = .text(stamp)
        CountryLookup.shared.fillCountry(&item)
        return item
    }

    /// Photos keeps an absolute time; until the header gives the camera's own
    /// local time, show it in this Mac's time zone.
    static func localTime(_ date: Date) -> String {
        date.formatted(localTimeFormat)
    }

    /// Made once: creating a formatter per photo dominated pass one.
    private static let localTimeFormat = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
    )
}

/// Pass two: camera, lens and focal length from each photo's file header.
public enum ApplePhotosHeader {
    static let stateKey = "photos.header"
    static let stampKey = "photos.modified"

    public enum State: String, Sendable {
        /// The header was read.
        case read
        /// The original is not on this Mac (in iCloud only). Not downloaded; retried on a later pass.
        case notLocal
        /// The file could not be read as an image.
        case failed
        /// Camera details came from the Photos library's own database.
        case library
    }

    /// Photos (not videos or screenshots) whose header is not read yet. M33-01: with
    /// `rereadsOlder`, also those read before 1.5.0, which have no maximum aperture row: a scan
    /// the user starts reads them once more; a pass resumed on its own does not.
    public static func needsHeader(_ item: MediaItem, rereadsOlder: Bool = false) -> Bool {
        guard item.kind == .photo else { return false }
        let state = item.attributes[stateKey]
        if state == nil || state == .text(State.notLocal.rawValue) { return true }
        return rereadsOlder && state == .text(State.read.rawValue) && !MaximumAperture.wasRead(item)
    }

    /// M33-01: a photo read before 1.5.0 whose original cannot be read now (in iCloud only, or
    /// unreadable) keeps everything its first read gave, and its maximum is marked as none, so
    /// it is not tried on every scan.
    public static func keepOlderRead(_ item: MediaItem) -> MediaItem {
        var kept = item
        for (key, value) in MaximumAperture.attributes(maximum: nil, specification: nil) { kept.attributes[key] = value }
        return kept
    }

    public static func state(of item: MediaItem) -> State? {
        if case .text(let raw) = item.attributes[stateKey] { return State(rawValue: raw) }
        return nil
    }

    /// The pass-one item with the header's camera, lens, exposure and the
    /// camera's local capture time added. Location stays from Photos unless it had none.
    public static func merge(header: MediaItem, into item: MediaItem, state: State = .read) -> MediaItem {
        var merged = item
        merged.makeRaw = header.makeRaw
        merged.modelRaw = header.modelRaw
        merged.lens = header.lens
        merged.focalLength = header.focalLength
        merged.focalLength35 = header.focalLength35
        merged.aperture = header.aperture
        merged.exposureTime = header.exposureTime
        merged.iso = header.iso
        merged.flashFired = header.flashFired
        merged.orientation = header.orientation ?? item.orientation
        if let date = header.captureDate { merged.captureDate = date }
        if merged.latitude == nil, let latitude = header.latitude, let longitude = header.longitude {
            merged.latitude = latitude
            merged.longitude = longitude
            CountryLookup.shared.fillCountry(&merged)
        }
        merged.fileName = header.fileName ?? item.fileName
        merged.fileFormat = header.fileFormat ?? item.fileFormat
        merged.fileSize = header.fileSize ?? item.fileSize
        for (key, value) in header.attributes { merged.attributes[key] = value }
        merged.attributes[stateKey] = .text(state.rawValue)
        return merged
    }

    public static func markNotLocal(_ item: MediaItem) -> MediaItem {
        var marked = item
        marked.attributes[stateKey] = .text(State.notLocal.rawValue)
        return marked
    }

    public static func markFailed(_ item: MediaItem) -> MediaItem {
        var marked = item
        marked.attributes[stateKey] = .text(State.failed.rawValue)
        return marked
    }
}

/// The Apple Photos system library, pass one: every asset with what PhotoKit
/// knows without opening files. Pass two (`ApplePhotosHeaderPass`) then fills
/// in camera, lens and focal length.
public struct ApplePhotosSource: LibrarySource {
    public static let kind = "applePhotos"

    public let assets: [PhotoAsset]
    /// The last import's items by identifier, to keep headers of unchanged photos.
    public let previous: [String: MediaItem]

    public init(assets: [PhotoAsset], previous: [String: MediaItem] = [:]) {
        self.assets = assets
        self.previous = previous
    }

    public var displayName: String { "Apple Photos" }
    public var location: String { "system-photo-library" }

    public func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        try scan(expectedTotal: { _ in }, emit)
    }

    public func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> Int {
        try expectedTotal(assets.count)
        for asset in assets { try emit(asset.passOneItem(cached: previous[asset.id])) }
        return assets.count
    }

    /// The items the last import left in `store`.
    public static func previousItems(in store: MediaStore) throws -> [String: MediaItem] {
        guard let record = try store.sources().first(where: { $0.kind == kind }) else { return [:] }
        return Dictionary(try store.items(inSource: record.id).map { ($0.sourceItemId, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
