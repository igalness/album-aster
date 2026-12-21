import Foundation
import GRDB

/// A library that has been imported into the store.
public struct SourceRecord: Sendable, Hashable {
    public let id: Int64
    public let kind: String
    public let name: String
    public let location: String
    /// ISO 8601, UTC.
    public let importedAt: String?

    public init(id: Int64, kind: String, name: String, location: String, importedAt: String?) {
        self.id = id
        self.kind = kind
        self.name = name
        self.location = location
        self.importedAt = importedAt
    }
}

/// The local media store: one SQLite database holding every imported item.
/// Statistics read only from here, so the app and `aster-scan` always agree.
public final class MediaStore: Sendable {
    public static let latestSchemaVersion = 2

    /// Items are inserted this many per prepared-statement batch before the
    /// next batch starts; all batches of one import share one transaction.
    static let batchSize = 1_000

    public let writer: any DatabaseWriter
    /// M33-02: each lens's maximum aperture by focal length, worked out in memory when first
    /// needed and again after a write; `aster_stops_down` reads it on this store's connections.
    public let maximums: MaximumsHolder

    /// Opens or creates the store at `path`, migrating it to the latest schema.
    public convenience init(path: String) throws {
        let maximums = MaximumsHolder()
        try self.init(writer: DatabasePool(path: path, configuration: Self.configuration(maximums)), maximums: maximums)
    }

    /// A throwaway store for tests and one-off scans.
    public static func inMemory() throws -> MediaStore {
        let maximums = MaximumsHolder()
        return try MediaStore(writer: DatabaseQueue(configuration: configuration(maximums)), maximums: maximums)
    }

    /// Every connection enforces foreign keys and knows the clean-up functions, and (M33-02) the
    /// stops-down functions over this store's maxima.
    static func configuration(_ maximums: MaximumsHolder) -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            CleanUpFunctions.register(in: db)
            StopsDownFunctions.register(in: db, maximums: maximums)
        }
        return config
    }

    /// Opens an existing store at `path` read-only (M23-01): no migration and no
    /// write of any kind, for a one-off read of the app's own store. Every write throws.
    public static func readOnly(path: String) throws -> MediaStore {
        let maximums = MaximumsHolder()
        var config = configuration(maximums)
        config.readonly = true
        return MediaStore(readOnly: try DatabaseQueue(path: path, configuration: config), maximums: maximums)
    }

    private init(readOnly writer: any DatabaseWriter, maximums: MaximumsHolder) {
        self.writer = writer
        self.maximums = maximums
    }

    init(writer: any DatabaseWriter, maximums: MaximumsHolder) throws {
        self.writer = writer
        self.maximums = maximums
        try Self.migrator.migrate(writer)
        // 1.0.0 shares the store (App Store and direct copies on one Mac) and
        // writes no capture month: fill in any it left empty.
        try writer.write { db in
            try db.execute(sql: """
                UPDATE media_item SET capture_month = \(Self.captureMonthSQL("capture_date"))
                WHERE capture_month IS NULL AND (\(Self.captureMonthSQL("capture_date"))) IS NOT NULL
                """)
        }
    }

    // MARK: schema

    /// Each registered migration is one schema version. Never edit a shipped
    /// migration; add a new one.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE source (
                  id INTEGER PRIMARY KEY,
                  kind TEXT NOT NULL,
                  name TEXT NOT NULL,
                  location TEXT NOT NULL,
                  imported_at TEXT,
                  UNIQUE (kind, location)
                );

                CREATE TABLE media_item (
                  id INTEGER PRIMARY KEY,
                  source_id INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
                  source_item_id TEXT NOT NULL,
                  media_kind TEXT NOT NULL,
                  capture_date TEXT,
                  make_raw TEXT,
                  model_raw TEXT,
                  lens TEXT,
                  focal_length REAL,
                  focal_length_35 REAL,
                  aperture REAL,
                  exposure_time REAL,
                  iso INTEGER,
                  flash_fired INTEGER,
                  latitude REAL,
                  longitude REAL,
                  country_code TEXT,
                  country_name TEXT,
                  state TEXT,
                  city TEXT,
                  width INTEGER,
                  height INTEGER,
                  orientation TEXT,
                  file_name TEXT,
                  file_format TEXT,
                  file_size INTEGER,
                  duration REAL,
                  frame_rate REAL,
                  rating INTEGER,
                  pick_flag TEXT,
                  is_edited INTEGER,
                  UNIQUE (source_id, source_item_id)
                );

                CREATE TABLE album (
                  id INTEGER PRIMARY KEY,
                  source_id INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
                  name TEXT NOT NULL,
                  UNIQUE (source_id, name)
                );

                CREATE TABLE item_album (
                  item_id INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
                  album_id INTEGER NOT NULL REFERENCES album(id) ON DELETE CASCADE,
                  PRIMARY KEY (item_id, album_id)
                ) WITHOUT ROWID;
                CREATE INDEX item_album_album ON item_album(album_id);

                CREATE TABLE item_keyword (
                  item_id INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
                  keyword TEXT NOT NULL,
                  PRIMARY KEY (item_id, keyword)
                ) WITHOUT ROWID;

                CREATE TABLE item_person (
                  item_id INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
                  person TEXT NOT NULL,
                  PRIMARY KEY (item_id, person)
                ) WITHOUT ROWID;

                -- Open key-value table. `value` has no declared type so SQLite
                -- keeps each value's own storage class (text, integer, real).
                CREATE TABLE item_attribute (
                  item_id INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
                  key TEXT NOT NULL,
                  value,
                  PRIMARY KEY (item_id, key)
                ) WITHOUT ROWID;
                """)
        }
        // M14-03: the capture month as its own column, indexed, so a date range
        // reads only the photos inside it. Filled here for stores from 1.0.0 by
        // the same rule `captureMonth(_:)` applies to every import.
        migrator.registerMigration("v2") { db in
            try db.execute(sql: """
                ALTER TABLE media_item ADD COLUMN capture_month TEXT;
                UPDATE media_item SET capture_month = \(Self.captureMonthSQL("capture_date"));
                CREATE INDEX media_item_month ON media_item(source_id, media_kind, capture_month);
                """)
        }
        return migrator
    }

    /// The month a capture date falls in, "2019-03", or `nil` when it has no
    /// usable year (four digits, 1975 or later). A month that cannot be read
    /// counts as January. Years after the current one are stored as they are;
    /// the statistics leave them undated.
    public static func captureMonth(_ date: String?) -> String? {
        guard let date else { return nil }
        let bytes = Array(date.utf8)
        func digit(_ i: Int) -> Int? { i < bytes.count && (48...57).contains(bytes[i]) ? Int(bytes[i]) - 48 : nil }
        guard let a = digit(0), let b = digit(1), let c = digit(2), let d = digit(3) else { return nil }
        let year = a * 1000 + b * 100 + c * 10 + d
        guard year >= 1975 else { return nil }
        var month = 1
        if let tens = digit(5), tens <= 1, let units = digit(6), (1...12).contains(tens * 10 + units) { month = tens * 10 + units }
        return String(format: "%04d-%02d", year, month)
    }

    /// `captureMonth(_:)` in SQL, over the column `date`.
    static func captureMonthSQL(_ date: String) -> String {
        """
        CASE WHEN substr(\(date), 1, 4) GLOB '[0-9][0-9][0-9][0-9]' AND CAST(substr(\(date), 1, 4) AS INTEGER) >= 1975
             THEN substr(\(date), 1, 4) || '-' ||
                  CASE WHEN substr(\(date), 6, 2) GLOB '[0-1][0-9]' AND substr(\(date), 6, 2) BETWEEN '01' AND '12'
                       THEN substr(\(date), 6, 2) ELSE '01' END END
        """
    }

    /// The number of schema migrations applied to this store.
    public func schemaVersion() throws -> Int {
        try writer.read { db in try Self.migrator.appliedIdentifiers(db).count }
    }

    // MARK: importing

    public struct ImportResult<Summary: Sendable>: Sendable {
        public let sourceId: Int64
        public let itemCount: Int
        public let summary: Summary
    }

    /// Scans `source` and replaces everything previously imported from it, in
    /// one transaction: if the scan throws, the earlier import stays as it was.
    ///
    /// With `liveCommitInterval`, a first import (nothing imported from the
    /// source yet) commits about that often instead, so statistics can show
    /// what is read so far (M10-01). Its source has no import date until it
    /// ends, and if it throws, everything it wrote is removed again. A rescan
    /// always stays one transaction, so the earlier results show until it ends.
    ///
    /// `progress` hears the expected total (when the source knows it), then
    /// every batch (in a live import, every commit), then the end. Throwing
    /// from it cancels the import.
    @discardableResult
    public func importSource<S: LibrarySource>(
        _ source: S,
        liveCommitInterval: Duration? = nil,
        progress: ((ImportProgress) throws -> Void)? = nil
    ) throws -> ImportResult<S.ScanSummary> {
        // M33-02: the maxima are worked out again after any write.
        maximums.changed()
        defer { maximums.changed() }
        return try ScanPhases.measure("import transaction, total") { try writer.writeWithoutTransaction { db in
            try db.beginTransaction()
            var live = false
            var existed = true
            var sourceId: Int64 = 0
            do {
                existed = try Int64.fetchOne(
                    db, sql: "SELECT id FROM source WHERE kind = ? AND location = ?", arguments: [S.kind, source.location]
                ) != nil
                sourceId = try Self.upsertSource(db, kind: S.kind, name: source.displayName, location: source.location)
                if liveCommitInterval != nil {
                    live = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media_item WHERE source_id = ?", arguments: [sourceId]) == 0
                }
                try ScanPhases.measure("delete previous items") {
                    try db.execute(sql: "DELETE FROM media_item WHERE source_id = ?", arguments: [sourceId])
                    try db.execute(sql: "DELETE FROM album WHERE source_id = ?", arguments: [sourceId])
                }

                let inserter = try ItemInserter(db: db, sourceId: sourceId)
                var batch: [MediaItem] = []
                batch.reserveCapacity(Self.batchSize)
                var count = 0
                var total: Int?
                let interval = liveCommitInterval ?? .zero
                var lastCommit = ContinuousClock.now
                let summary = try source.scan(expectedTotal: { expected in
                    total = expected
                    try progress?(ImportProgress(itemsRead: 0, expectedTotal: expected))
                }) { item in
                    batch.append(item)
                    let due = live && ContinuousClock.now - lastCommit >= interval
                    guard batch.count == Self.batchSize || due else { return }
                    try ScanPhases.measure("insert items") { try inserter.insert(batch) }
                    count += batch.count
                    batch.removeAll(keepingCapacity: true)
                    if due {
                        try db.commit()
                        try db.beginTransaction()
                        lastCommit = ContinuousClock.now
                    }
                    try progress?(ImportProgress(itemsRead: count, expectedTotal: total))
                }
                try ScanPhases.measure("insert items") { try inserter.insert(batch) }
                let tail = batch.count
                count += tail
                if tail > 0 || count == 0 {
                    try progress?(ImportProgress(itemsRead: count, expectedTotal: total))
                }

                try db.execute(
                    sql: "UPDATE source SET imported_at = ? WHERE id = ?",
                    arguments: [ISO8601DateFormatter().string(from: Date()), sourceId]
                )
                try db.commit()
                return ImportResult(sourceId: sourceId, itemCount: count, summary: summary)
            } catch {
                if db.isInsideTransaction { try? db.rollback() }
                // A live first import has committed part of itself: take it out again.
                if live {
                    try? db.inTransaction {
                        if existed {
                            try db.execute(sql: "DELETE FROM media_item WHERE source_id = ?", arguments: [sourceId])
                            try db.execute(sql: "DELETE FROM album WHERE source_id = ?", arguments: [sourceId])
                        } else {
                            try db.execute(sql: "DELETE FROM source WHERE id = ?", arguments: [sourceId])
                        }
                        return .commit
                    }
                }
                throw error
            }
        } }
    }

    /// Removes sources whose first import never ended (the app quit halfway
    /// through a live import). Returns how many were removed.
    @discardableResult
    public func removeIncompleteImports() throws -> Int {
        defer { maximums.changed() }
        return try writer.write { db in
            try db.execute(sql: "DELETE FROM source WHERE imported_at IS NULL")
            return db.changesCount
        }
    }

    private static func upsertSource(_ db: Database, kind: String, name: String, location: String) throws -> Int64 {
        try db.execute(sql: """
            INSERT INTO source (kind, name, location) VALUES (?, ?, ?)
            ON CONFLICT (kind, location) DO UPDATE SET name = excluded.name
            """, arguments: [kind, name, location])
        return try Int64.fetchOne(
            db, sql: "SELECT id FROM source WHERE kind = ? AND location = ?", arguments: [kind, location]
        )!
    }

    // MARK: reading

    public func sources() throws -> [SourceRecord] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, kind, name, location, imported_at FROM source ORDER BY id").map {
                SourceRecord(id: $0[0], kind: $0[1], name: $0[2], location: $0[3], importedAt: $0[4])
            }
        }
    }

    public func itemCount() throws -> Int {
        try writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media_item") ?? 0 }
    }

    /// Items of one kind in one source.
    public func itemCount(inSource sourceId: Int64, kind: MediaKind) throws -> Int {
        try writer.read { db in
            try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM media_item WHERE source_id = ? AND media_kind = ?",
                arguments: [sourceId, kind.rawValue]
            ) ?? 0
        }
    }

    /// Replaces existing items of a source in one transaction, matched by
    /// source item ID; items the source does not have yet are added. Used by
    /// passes that enrich an import in batches (the Apple Photos header pass),
    /// so charts fill in while it runs.
    public func replaceItems(_ items: [MediaItem], inSource sourceId: Int64) throws {
        guard !items.isEmpty else { return }
        defer { maximums.changed() }
        try writer.write { db in
            let delete = try db.cachedStatement(sql: "DELETE FROM media_item WHERE source_id = ? AND source_item_id = ?")
            for item in items { try delete.execute(arguments: [sourceId, item.sourceItemId]) }
            try ItemInserter(db: db, sourceId: sourceId).insert(items)
        }
    }

    /// Deletes a source and everything imported from it, and nothing else.
    public func removeSource(_ sourceId: Int64) throws {
        defer { maximums.changed() }
        try writer.write { db in
            try db.execute(sql: "DELETE FROM source WHERE id = ?", arguments: [sourceId])
        }
    }

    /// Every item of one source, ordered by its source item ID, with all
    /// many-valued attributes filled in.
    public func items(inSource sourceId: Int64) throws -> [MediaItem] {
        try writer.read { db in
            var items: [Int64: MediaItem] = [:]
            var order: [Int64] = []
            let rows = try Row.fetchCursor(db, sql: """
                SELECT id, \(ItemColumns.list) FROM media_item WHERE source_id = ? ORDER BY source_item_id
                """, arguments: [sourceId])
            while let row = try rows.next() {
                let id: Int64 = row[0]
                items[id] = ItemColumns.item(from: row, offset: 1)
                order.append(id)
            }

            let scope = "SELECT id FROM media_item WHERE source_id = ?"
            for row in try Row.fetchAll(db, sql: """
                SELECT ia.item_id, a.name FROM item_album ia JOIN album a ON a.id = ia.album_id
                WHERE ia.item_id IN (\(scope)) ORDER BY a.name
                """, arguments: [sourceId]) {
                items[row[0]]?.albums.append(row[1])
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT item_id, keyword FROM item_keyword WHERE item_id IN (\(scope)) ORDER BY keyword
                """, arguments: [sourceId]) {
                items[row[0]]?.keywords.append(row[1])
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT item_id, person FROM item_person WHERE item_id IN (\(scope)) ORDER BY person
                """, arguments: [sourceId]) {
                items[row[0]]?.people.append(row[1])
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT item_id, key, value FROM item_attribute WHERE item_id IN (\(scope))
                """, arguments: [sourceId]) {
                let id: Int64 = row[0]
                let key: String = row[1]
                switch (row[2] as DatabaseValue).storage {
                case .int64(let i): items[id]?.attributes[key] = .int(i)
                case .double(let d): items[id]?.attributes[key] = .double(d)
                case .string(let s): items[id]?.attributes[key] = .text(s)
                case .null, .blob: break
                }
            }
            return order.compactMap { items[$0] }
        }
    }
}

// MARK: - Column mapping

/// The typed `media_item` columns, in one place so inserting and reading agree.
enum ItemColumns {
    static let names = [
        "source_item_id", "media_kind", "capture_date", "make_raw", "model_raw", "lens",
        "focal_length", "focal_length_35", "aperture", "exposure_time", "iso", "flash_fired",
        "latitude", "longitude", "country_code", "country_name", "state", "city",
        "width", "height", "orientation", "file_name", "file_format", "file_size",
        "duration", "frame_rate", "rating", "pick_flag", "is_edited",
    ]

    static var list: String { names.joined(separator: ", ") }

    static func arguments(for item: MediaItem) -> [(any DatabaseValueConvertible)?] {
        [
            item.sourceItemId, item.kind.rawValue, item.captureDate, item.makeRaw, item.modelRaw, item.lens,
            item.focalLength, item.focalLength35, item.aperture, item.exposureTime, item.iso, item.flashFired,
            item.latitude, item.longitude, item.countryCode, item.countryName, item.state, item.city,
            item.width, item.height, item.orientation, item.fileName, item.fileFormat, item.fileSize,
            item.duration, item.frameRate, item.rating, item.pickFlag, item.isEdited,
        ]
    }

    static func item(from row: Row, offset o: Int) -> MediaItem {
        var item = MediaItem(sourceItemId: row[o], kind: MediaKind(rawValue: row[o + 1]) ?? .photo)
        item.captureDate = row[o + 2]
        item.makeRaw = row[o + 3]
        item.modelRaw = row[o + 4]
        item.lens = row[o + 5]
        item.focalLength = row[o + 6]
        item.focalLength35 = row[o + 7]
        item.aperture = row[o + 8]
        item.exposureTime = row[o + 9]
        item.iso = row[o + 10]
        item.flashFired = row[o + 11]
        item.latitude = row[o + 12]
        item.longitude = row[o + 13]
        item.countryCode = row[o + 14]
        item.countryName = row[o + 15]
        item.state = row[o + 16]
        item.city = row[o + 17]
        item.width = row[o + 18]
        item.height = row[o + 19]
        item.orientation = row[o + 20]
        item.fileName = row[o + 21]
        item.fileFormat = row[o + 22]
        item.fileSize = row[o + 23]
        item.duration = row[o + 24]
        item.frameRate = row[o + 25]
        item.rating = row[o + 26]
        item.pickFlag = row[o + 27]
        item.isEdited = row[o + 28]
        return item
    }
}

/// Inserts items with cached prepared statements, inside the caller's transaction.
private struct ItemInserter {
    let db: Database
    let sourceId: Int64
    let insertItem: Statement
    let insertAlbum: Statement
    let selectAlbum: Statement
    let insertItemAlbum: Statement
    let insertKeyword: Statement
    let insertPerson: Statement
    let insertAttribute: Statement

    init(db: Database, sourceId: Int64) throws {
        self.db = db
        self.sourceId = sourceId
        let placeholders = Array(repeating: "?", count: ItemColumns.names.count + 2).joined(separator: ", ")
        insertItem = try db.cachedStatement(sql: "INSERT INTO media_item (source_id, \(ItemColumns.list), capture_month) VALUES (\(placeholders))")
        insertAlbum = try db.cachedStatement(sql: "INSERT OR IGNORE INTO album (source_id, name) VALUES (?, ?)")
        selectAlbum = try db.cachedStatement(sql: "SELECT id FROM album WHERE source_id = ? AND name = ?")
        insertItemAlbum = try db.cachedStatement(sql: "INSERT OR IGNORE INTO item_album (item_id, album_id) VALUES (?, ?)")
        insertKeyword = try db.cachedStatement(sql: "INSERT OR IGNORE INTO item_keyword (item_id, keyword) VALUES (?, ?)")
        insertPerson = try db.cachedStatement(sql: "INSERT OR IGNORE INTO item_person (item_id, person) VALUES (?, ?)")
        insertAttribute = try db.cachedStatement(sql: "INSERT OR REPLACE INTO item_attribute (item_id, key, value) VALUES (?, ?, ?)")
    }

    func insert(_ items: [MediaItem]) throws {
        for item in items {
            try insertItem.execute(arguments: StatementArguments(
                [sourceId] + ItemColumns.arguments(for: item) + [MediaStore.captureMonth(item.captureDate)]))
            let itemId = db.lastInsertedRowID
            for album in item.albums {
                try insertAlbum.execute(arguments: [sourceId, album])
                let albumId = try Int64.fetchOne(selectAlbum, arguments: [sourceId, album])!
                try insertItemAlbum.execute(arguments: [itemId, albumId])
            }
            for keyword in item.keywords {
                try insertKeyword.execute(arguments: [itemId, keyword])
            }
            for person in item.people {
                try insertPerson.execute(arguments: [itemId, person])
            }
            for (key, value) in item.attributes {
                let stored: any DatabaseValueConvertible = switch value {
                case .text(let s): s
                case .int(let i): i
                case .double(let d): d
                }
                try insertAttribute.execute(arguments: [itemId, key, stored])
            }
        }
    }
}
