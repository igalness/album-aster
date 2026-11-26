import Foundation
import GRDB
import Testing
@testable import AsterCore

/// A source that emits a fixed list of items, for store tests.
struct ListSource: LibrarySource {
    static let kind = "test-list"
    var displayName = "List"
    var location: String
    var items: [MediaItem]

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        for item in items { try emit(item) }
        return items.count
    }
}

private func fullyPopulatedItem(id: String = "x1") -> MediaItem {
    var item = MediaItem(sourceItemId: id, kind: .photo)
    item.captureDate = "2019-05-01T10:00:00"
    item.makeRaw = "NIKON CORPORATION"
    item.modelRaw = "NIKON D610"
    item.lens = "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"
    item.focalLength = 24
    item.focalLength35 = 24
    item.aperture = 4
    item.exposureTime = 0.004
    item.iso = 200
    item.flashFired = false
    item.latitude = 41.8
    item.longitude = 23.4
    item.countryCode = "BG"
    item.countryName = "Bulgaria"
    item.state = "Blagoevgrad"
    item.city = "Bansko"
    item.width = 6000
    item.height = 4000
    item.orientation = "top left"
    item.fileName = "DSC_0001.NEF"
    item.fileFormat = "NEF"
    item.fileSize = 25_000_000
    item.duration = nil
    item.frameRate = nil
    item.rating = 3
    item.pickFlag = "pick"
    item.isEdited = true
    item.albums = ["Bansko 2019", "Best of"]
    item.keywords = ["mountain", "snow"]
    item.people = ["Igal"]
    item.attributes = [
        "focusDistance": .double(3.5),
        "serialNumber": .text("1234567"),
        "lightroom.aesthetics.score": .int(87),
        "isMergedHDR": .int(0),
    ]
    return item
}

@Suite struct MediaStoreTests {
    // MARK: schema

    @Test func newStoreIsAtSchemaVersion2() throws {
        let store = try MediaStore.inMemory()
        #expect(try store.schemaVersion() == 2)
        #expect(MediaStore.latestSchemaVersion == 2)
    }

    // MARK: capture month (M14-03)

    @Test func captureMonthFollowsTheDate() {
        #expect(MediaStore.captureMonth("2019-03-15T10:00:00") == "2019-03")
        #expect(MediaStore.captureMonth("2019-3-15") == "2019-01")
        #expect(MediaStore.captureMonth("2019-00-01T00:00:00") == "2019-01")
        #expect(MediaStore.captureMonth("2019-13-01T00:00:00") == "2019-01")
        #expect(MediaStore.captureMonth("2019") == "2019-01")
        #expect(MediaStore.captureMonth("1974-12-31T23:59:59") == nil)
        #expect(MediaStore.captureMonth("0000-00-00T00:00:00") == nil)
        #expect(MediaStore.captureMonth("20x9-03-01") == nil)
        #expect(MediaStore.captureMonth(nil) == nil)
        // Future years are stored; the statistics leave them undated (M14-02).
        #expect(MediaStore.captureMonth("2099-05-01T00:00:00") == "2099-05")
    }

    @Test func importsStoreTheCaptureMonth() throws {
        let store = try MediaStore.inMemory()
        var dated = MediaItem(sourceItemId: "a", kind: .photo)
        dated.captureDate = "2019-03-15T10:00:00"
        let undated = MediaItem(sourceItemId: "b", kind: .photo)
        try store.importSource(ListSource(location: "a", items: [dated, undated]))
        let months = try store.writer.read { db in
            try String?.fetchAll(db, sql: "SELECT capture_month FROM media_item ORDER BY source_item_id")
        }
        #expect(months == ["2019-03", nil])
    }

    /// 1.0.0 can still open the store and knows nothing of the month, so a scan it
    /// makes leaves the column empty. Opening the store in 1.1.0 fills it in.
    @Test func monthsLeftEmptyByAnOlderCopyAreFilledOnOpen() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = temp.url.appending(path: "store.sqlite").path
        do {
            let store = try MediaStore(path: path)
            var item = MediaItem(sourceItemId: "a", kind: .photo)
            item.captureDate = "2020-07-04T09:00:00"
            try store.importSource(ListSource(location: "a", items: [item]))
            try store.writer.write { db in try db.execute(sql: "UPDATE media_item SET capture_month = NULL") }
        }
        let reopened = try MediaStore(path: path)
        let months = try reopened.writer.read { db in try String?.fetchAll(db, sql: "SELECT capture_month FROM media_item") }
        #expect(months == ["2020-07"])
    }

    /// A 1.0.0 store opens in 1.1.0 with every month filled in by the same rule as an import.
    @Test func aVersion1StoreGainsTheCaptureMonth() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = temp.url.appending(path: "store.sqlite").path
        let dates: [String?] = ["2019-03-15T10:00:00", "2019-3-15", "2019-13-01", "1974-12-31", "0000-00-00T00:00:00", nil,
                                "2099-05-01", "2021", "20x9-03-01", "2019-0x-01"]
        do {
            let queue = try DatabaseQueue(path: path)
            try MediaStore.migrator.migrate(queue, upTo: "v1")
            try queue.write { db in
                try db.execute(sql: "INSERT INTO source (id, kind, name, location, imported_at) VALUES (1, 'k', 'n', 'l', 'x')")
                for (index, date) in dates.enumerated() {
                    try db.execute(sql: "INSERT INTO media_item (source_id, source_item_id, media_kind, capture_date) VALUES (1, ?, 'photo', ?)",
                                   arguments: [String(format: "%02d", index), date])
                }
            }
        }
        let store = try MediaStore(path: path)
        #expect(try store.schemaVersion() == 2)
        let months = try store.writer.read { db in
            try String?.fetchAll(db, sql: "SELECT capture_month FROM media_item ORDER BY source_item_id")
        }
        #expect(months == dates.map(MediaStore.captureMonth))
    }

    @Test func reopeningAFileStoreKeepsData() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = temp.url.appending(path: "store.sqlite").path
        do {
            let store = try MediaStore(path: path)
            try store.importSource(ListSource(location: "a", items: [fullyPopulatedItem()]))
        }
        let reopened = try MediaStore(path: path)
        #expect(try reopened.schemaVersion() == 2)
        #expect(try reopened.itemCount() == 1)
    }

    // MARK: round trip

    @Test func itemRoundTripsWithEveryField() throws {
        let store = try MediaStore.inMemory()
        let original = fullyPopulatedItem()
        let result = try store.importSource(ListSource(location: "a", items: [original]))
        let fetched = try store.items(inSource: result.sourceId)
        #expect(fetched == [original])
    }

    @Test func itemWithOnlyRequiredFieldsRoundTrips() throws {
        let store = try MediaStore.inMemory()
        let original = MediaItem(sourceItemId: "bare", kind: .video)
        let result = try store.importSource(ListSource(location: "a", items: [original]))
        #expect(try store.items(inSource: result.sourceId) == [original])
    }

    // MARK: sources and re-import

    @Test func reimportReplacesAndDoesNotDuplicate() throws {
        let store = try MediaStore.inMemory()
        let first = try store.importSource(ListSource(location: "a", items: [fullyPopulatedItem(id: "1"), fullyPopulatedItem(id: "2")]))
        var changed = fullyPopulatedItem(id: "2")
        changed.lens = "85.0 mm f/1.8"
        changed.keywords = ["portrait"]
        let second = try store.importSource(ListSource(location: "a", items: [changed, fullyPopulatedItem(id: "3")]))

        #expect(first.sourceId == second.sourceId)
        #expect(try store.sources().count == 1)
        let items = try store.items(inSource: second.sourceId)
        #expect(items.map(\.sourceItemId) == ["2", "3"])
        #expect(items.first?.lens == "85.0 mm f/1.8")
        #expect(items.first?.keywords == ["portrait"])
        let orphans = try store.writer.read { db in
            try Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM item_keyword WHERE item_id NOT IN (SELECT id FROM media_item))
                     + (SELECT COUNT(*) FROM item_attribute WHERE item_id NOT IN (SELECT id FROM media_item))
                     + (SELECT COUNT(*) FROM item_album WHERE item_id NOT IN (SELECT id FROM media_item))
                     + (SELECT COUNT(*) FROM album WHERE id NOT IN (SELECT album_id FROM item_album))
                """)
        }
        #expect(orphans == 0)
    }

    @Test func sourcesAreIndependent() throws {
        let store = try MediaStore.inMemory()
        let a = try store.importSource(ListSource(location: "a", items: [fullyPopulatedItem(id: "1")]))
        let b = try store.importSource(ListSource(location: "b", items: [fullyPopulatedItem(id: "1"), fullyPopulatedItem(id: "2")]))
        try store.importSource(ListSource(location: "a", items: []))
        #expect(a.sourceId != b.sourceId)
        #expect(try store.items(inSource: a.sourceId).isEmpty)
        #expect(try store.items(inSource: b.sourceId).count == 2)
        #expect(try store.sources().map(\.location).sorted() == ["a", "b"])
    }

    @Test func failedImportLeavesPreviousItems() throws {
        struct Boom: Error {}
        struct FailingSource: LibrarySource {
            static let kind = ListSource.kind
            var displayName = "List"
            var location = "a"
            func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
                try emit(MediaItem(sourceItemId: "new", kind: .photo))
                throw Boom()
            }
        }
        let store = try MediaStore.inMemory()
        let first = try store.importSource(ListSource(location: "a", items: [fullyPopulatedItem(id: "old")]))
        #expect(throws: Boom.self) { try store.importSource(FailingSource()) }
        #expect(try store.items(inSource: first.sourceId).map(\.sourceItemId) == ["old"])
    }

    @Test func importsManyItemsInBatches() throws {
        let store = try MediaStore.inMemory()
        let items = (0..<5_000).map { fullyPopulatedItem(id: "item-\($0)") }
        let result = try store.importSource(ListSource(location: "big", items: items))
        #expect(result.itemCount == 5_000)
        #expect(try store.itemCount() == 5_000)
    }

    // MARK: Lightroom fixture

    @Test func lightroomFixtureImportRoundTrips() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let source = LightroomSource(library: Fixture.library, workingDirectory: temp.url)
        let result = try store.importSource(source)
        #expect(result.itemCount == 12)
        #expect(result.summary.images == 11)
        #expect(result.summary.videos == 1)

        let items = Dictionary(uniqueKeysWithValues: try store.items(inSource: result.sourceId).map { ($0.sourceItemId, $0) })
        #expect(items.count == 12)
        #expect(items["a11"] == nil)

        let a01 = try #require(items["a01"])
        #expect(a01.kind == .photo)
        #expect(a01.captureDate == "2015-09-20T16:31:07")
        #expect(a01.makeRaw == "NIKON CORPORATION")
        #expect(a01.modelRaw == "NIKON D610")
        #expect(a01.lens == "50.0 mm f/1.4")
        #expect(a01.focalLength == 50)
        #expect(a01.focalLength35 == 50)
        #expect(a01.aperture == 2.8)
        #expect(a01.iso == 100)
        #expect(a01.countryName == "Bulgaria")
        #expect(a01.countryCode == "BG")
        #expect(a01.city == "Bansko")
        #expect(a01.latitude == 41.813153)
        #expect(a01.width == 6000)
        #expect(a01.fileName == "FIXTURE.JPG")
        #expect(a01.fileFormat == "JPG")
        #expect(a01.fileSize == 1_234_567)

        #expect(items["a05"]?.focalLength35 == nil)
        #expect(items["a05"]?.focalLength == 33)
        #expect(items["a10"]?.makeRaw == nil)
        #expect(items["a10"]?.captureDate == "0000-00-00T00:00:00")
        #expect(items["a12"]?.kind == .video)
        #expect(items["a12"]?.duration == 44.1)
        #expect(items["a13"]?.modelRaw == "NIKON D500")
        #expect(items["a13"]?.focalLength35 == 127)

        // Re-import replaces.
        try store.importSource(source)
        #expect(try store.itemCount() == 12)
        #expect(try store.sources().count == 1)
    }
}

@Suite struct LightroomMappingTests {
    private func map(_ json: [String: Any], subtype: LightroomAssetSubtype = .image) throws -> MediaItem {
        LightroomSource.mediaItem(from: LightroomDocument(
            localDocId: 1, fullDocId: "doc", subtype: subtype, content: try messagePackValue(json)
        ))
    }

    @Test func mapsExposureFlashRatingFlagAndEdit() throws {
        let item = try map([
            "captureDate": "2020-01-01T00:00:00",
            "xmp": [
                "exif": [
                    "ExposureTime": [1, 250], "FlashFired": true, "ExposureProgram": "Manual",
                    "MeteringMode": "Pattern", "ExposureBiasValue": [-1, 3],
                ],
                "aux": ["Lens": "  XF23mmF1.4 R LM WR ", "SerialNumber": "123", "ApproximateFocusDistance": [7, 2]],
                "tiff": ["Orientation": "left bottom"],
            ],
            "ratings": ["user": ["rating": 4, "date": "x"]],
            "reviews": ["user": ["flag": "pick", "date": "x"]],
            "develop": ["userUpdated": "2021-01-01T00:00:00Z", "croppedWidth": 10],
            "location": ["altitude": 512.5, "direction": 90, "isoCountryCode": "il", "country": "Israel"],
            "importSource": ["fileName": "IMG_1.HEIC", "importedOnDevice": "mac", "importTimestamp": "2021"],
            "aesthetics": ["score": 87, "harmony": 50, "application": "x"],
            "autoTags": ["tags": ["beach": 93, "sea": 80]],
        ])
        #expect(item.exposureTime == 0.004)
        #expect(item.flashFired == true)
        #expect(item.lens == "XF23mmF1.4 R LM WR")
        #expect(item.orientation == "left bottom")
        #expect(item.rating == 4)
        #expect(item.pickFlag == "pick")
        #expect(item.isEdited == true)
        #expect(item.countryCode == "IL")
        #expect(item.fileFormat == "HEIC")
        #expect(item.attributes["focusDistance"] == .double(3.5))
        #expect(item.attributes["serialNumber"] == .text("123"))
        #expect(item.attributes["exposureProgram"] == .text("Manual"))
        #expect(item.attributes["meteringMode"] == .text("Pattern"))
        #expect(item.attributes["exposureBias"] == .double(-1.0 / 3.0))
        #expect(item.attributes["altitude"] == .double(512.5))
        #expect(item.attributes["direction"] == .double(90))
        #expect(item.attributes["lightroom.importedOnDevice"] == .text("mac"))
        #expect(item.attributes["lightroom.importTimestamp"] == .text("2021"))
        #expect(item.attributes["lightroom.aesthetics.score"] == .int(87))
        // The other scores go in one JSON row, like auto-tags, to keep the
        // attributes table small: about 13 rows per photo otherwise.
        #expect(item.attributes["lightroom.aesthetics.harmony"] == nil)
        #expect(item.attributes["lightroom.aesthetics"] == .text(#"{"harmony":50,"score":87}"#))
        #expect(item.attributes["lightroom.autoTags"] == .text(#"{"beach":93,"sea":80}"#))
    }

    @Test func uneditedPhotoAndEmptyLensAndUnflagged() throws {
        let item = try map([
            "xmp": ["aux": ["Lens": "   "]],
            "develop": ["croppedWidth": 10],
            "reviews": ["user": ["flag": "unflagged"]],
            "ratings": ["user": ["rating": 0]],
        ])
        #expect(item.isEdited == false)
        #expect(item.lens == nil)
        #expect(item.pickFlag == "unflagged")
        #expect(item.rating == 0)
    }

    @Test func mapsVideoFields() throws {
        let item = try map(["video": ["duration": [4410, 100], "frameRate": [30000, 1001]]], subtype: .video)
        #expect(item.kind == .video)
        #expect(item.duration == 44.1)
        #expect(abs((item.frameRate ?? 0) - 29.97) < 0.01)
    }

    @Test func fileWithoutExtensionHasNoFormat() throws {
        #expect(try map(["importSource": ["fileName": "README"]]).fileFormat == nil)
    }
}

/// Builds a MessagePackValue from JSON-like Swift literals for mapping tests.
func messagePackValue(_ any: Any) throws -> MessagePackValue {
    switch any {
    case let b as Bool: return .bool(b)
    case let i as Int: return .int(Int64(i))
    case let d as Double: return .double(d)
    case let s as String: return .string(s)
    case let a as [Any]: return .array(try a.map(messagePackValue))
    case let m as [String: Any]: return .map(try m.mapValues(messagePackValue))
    default: throw CocoaError(.coderInvalidValue)
    }
}
