import Foundation

/// A Lightroom (cloud) `.lrlibrary` as a library source.
public struct LightroomSource: LibrarySource {
    public static let kind = "lightroom"

    public let library: URL
    /// Where the catalog copy is made. In the app this is inside the container.
    public let workingDirectory: URL

    public init(library: URL, workingDirectory: URL) {
        self.library = library
        self.workingDirectory = workingDirectory
    }

    public var displayName: String { library.deletingPathExtension().lastPathComponent }
    public var location: String { library.standardizedFileURL.path }

    public func scan(_ emit: (MediaItem) throws -> Void) throws -> LightroomReadSummary {
        try scan(expectedTotal: { _ in }, emit)
    }

    public func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> LightroomReadSummary {
        try LightroomLibrary.read(library, workingDirectory: workingDirectory, expectedTotal: expectedTotal) { document in
            try emit(ScanPhases.measure("map to media items") { Self.mediaItem(from: document) })
        }
    }

    // MARK: mapping

    /// Turns one catalog document into a media item. Raw values are kept as
    /// found; see `lightroom-format.md` for where each field lives.
    static func mediaItem(from document: LightroomDocument) -> MediaItem {
        let doc = document.content
        let tiff = doc["xmp"]["tiff"]
        let exif = doc["xmp"]["exif"]
        let aux = doc["xmp"]["aux"]
        let location = doc["location"]
        let importSource = doc["importSource"]

        var item = MediaItem(sourceItemId: document.fullDocId, kind: document.subtype == .video ? .video : .photo)
        item.captureDate = doc["captureDate"].stringValue
        item.makeRaw = tiff["Make"].stringValue
        item.modelRaw = tiff["Model"].stringValue
        item.lens = trimmedNonEmpty(aux["Lens"].stringValue)
        item.orientation = tiff["Orientation"].stringValue

        item.focalLength = exif["FocalLength"].rationalValue
        item.focalLength35 = exif["FocalLengthIn35mmFilm"].rationalValue
        item.aperture = exif["FNumber"].rationalValue
        item.exposureTime = exif["ExposureTime"].rationalValue
        item.iso = exif["ISOSpeedRatings"].intValue.map(Int.init)
        item.flashFired = exif["FlashFired"].boolValue

        item.latitude = location["latitude"].doubleValue
        item.longitude = location["longitude"].doubleValue
        item.countryCode = trimmedNonEmpty(location["isoCountryCode"].stringValue)?.uppercased()
        item.countryName = trimmedNonEmpty(location["country"].stringValue)
        item.state = trimmedNonEmpty(location["state"].stringValue)
        item.city = trimmedNonEmpty(location["city"].stringValue)

        item.width = importSource["originalWidth"].intValue.map(Int.init)
        item.height = importSource["originalHeight"].intValue.map(Int.init)
        item.fileName = importSource["fileName"].stringValue
        item.fileFormat = item.fileName.flatMap(fileExtension)
        item.fileSize = importSource["fileSize"].intValue

        item.duration = doc["video"]["duration"].rationalValue
        item.frameRate = doc["video"]["frameRate"].rationalValue

        // Ratings and reviews are keyed by Adobe user ID; a library has one user.
        item.rating = firstPerUserValue(doc["ratings"], "rating")?.intValue.map(Int.init)
        item.pickFlag = firstPerUserValue(doc["reviews"], "flag")?.stringValue
        // Every image has a `develop` section; `userUpdated` appears only once
        // the user has changed the edit.
        if doc["develop"].mapValue != nil {
            item.isEdited = !doc["develop"]["userUpdated"].isNil
        }

        var attributes: [String: AttributeValue] = [:]
        func set(_ key: String, _ value: AttributeValue?) {
            if let value { attributes[key] = value }
        }
        set("focusDistance", aux["ApproximateFocusDistance"].rationalValue.map(AttributeValue.double))
        set("serialNumber", aux["SerialNumber"].stringValue.map(AttributeValue.text))
        set("isMergedHDR", aux["IsMergedHDR"].boolValue.map { .int($0 ? 1 : 0) })
        set("isMergedPanorama", aux["IsMergedPanorama"].boolValue.map { .int($0 ? 1 : 0) })
        set("isAppleProRAW", doc["xmp"]["dng"]["IsAppleProRAW"].boolValue.map { .int($0 ? 1 : 0) })
        set("exposureProgram", exif["ExposureProgram"].stringValue.map(AttributeValue.text))
        set("meteringMode", exif["MeteringMode"].stringValue.map(AttributeValue.text))
        set("exposureBias", exif["ExposureBiasValue"].rationalValue.map(AttributeValue.double))
        // M33-01: the maximum aperture, in stops in the catalog (0 when it has none). The catalog
        // holds no lens specification.
        if document.subtype == .image {
            for (key, value) in MaximumAperture.attributes(maximum: MaximumAperture.fNumber(apex: exif["MaxApertureValue"].rationalValue),
                                                           specification: nil) { attributes[key] = value }
        }
        set("altitude", location["altitude"].doubleValue.map(AttributeValue.double))
        set("direction", location["direction"].doubleValue.map(AttributeValue.double))
        set("lightroom.importedOnDevice", importSource["importedOnDevice"].stringValue.map(AttributeValue.text))
        set("lightroom.importTimestamp", importSource["importTimestamp"].stringValue.map(AttributeValue.text))
        set("lightroom.contentType", importSource["contentType"].stringValue.map(AttributeValue.text))
        // The overall score gets its own row so a dimension can group on it;
        // the per-aspect scores are kept together as JSON.
        set("lightroom.aesthetics.score", doc["aesthetics"]["score"].intValue.map(AttributeValue.int))
        if let scores = doc["aesthetics"].mapValue?.filter({ $0.value.intValue != nil }), !scores.isEmpty {
            set("lightroom.aesthetics", jsonObject(scores).map(AttributeValue.text))
        }
        if let tags = doc["autoTags"]["tags"].mapValue, !tags.isEmpty {
            set("lightroom.autoTags", jsonObject(tags).map(AttributeValue.text))
        }
        item.attributes = attributes
        return item
    }

    private static func trimmedNonEmpty(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func fileExtension(_ name: String) -> String? {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? nil : ext.uppercased()
    }

    private static func firstPerUserValue(_ perUser: MessagePackValue, _ key: String) -> MessagePackValue? {
        guard let map = perUser.mapValue, let user = map.keys.sorted().first else { return nil }
        let value = map[user]![key]
        return value.isNil ? nil : value
    }

    /// A name-to-number map as compact JSON with sorted keys.
    private static func jsonObject(_ map: [String: MessagePackValue]) -> String? {
        NumberMapJSON.string(map.compactMapValues(\.doubleValue))
    }
}
