import Foundation
import GRDB

public enum PhotosDatabaseError: Error, Equatable {
    /// No `database/Photos.sqlite` inside the picked folder.
    case notAPhotosLibrary
    /// The database lacks a table or column Album Aster reads; nothing is used.
    case unknownSchema(String)
    case changedDuringCopy
}

/// Camera details from the Photos library's own database, for photos whose
/// original is only in iCloud. Read like the Lightroom catalog: the database
/// with its `-wal` and `-shm` is copied into the app's working folder, only
/// the copy is opened, and it is removed afterwards. The schema is checked
/// before anything is read. Undocumented by Apple: a missing column stops it
/// with a clear error and the app keeps its file-header pass.
public enum PhotosDatabase {
    public struct Result: Sendable {
        /// `LibrarySchemaVersion` from DataModelVersion.plist, if present.
        public let schemaVersion: String?
        /// Header-like items by asset UUID (the start of PhotoKit's local identifier).
        public let details: [String: MediaItem]
    }

    static let databaseName = "Photos.sqlite"
    static let requiredColumns = [
        "ZCAMERAMAKE", "ZCAMERAMODEL", "ZLENSMODEL", "ZFOCALLENGTH", "ZFOCALLENGTHIN35MM",
        "ZAPERTURE", "ZISO", "ZSHUTTERSPEED", "ZFLASHFIRED", "ZEXPOSUREBIAS", "ZASSET",
    ]

    public static func read(_ library: URL, workingDirectory: URL) throws -> Result {
        let database = library.appending(path: "database/\(databaseName)")
        guard FileManager.default.fileExists(atPath: database.path) else { throw PhotosDatabaseError.notAPhotosLibrary }
        let folder = workingDirectory.appending(path: "photos-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy: URL
        do {
            copy = try LightroomLibrary.copyCatalog(database, into: folder, name: databaseName)
        } catch LightroomError.catalogChangedDuringCopy {
            throw PhotosDatabaseError.changedDuringCopy
        }
        let queue = try DatabaseQueue(path: copy.path)
        defer { try? queue.close() }
        let details = try queue.read { db -> [String: MediaItem] in
            try checkSchema(db)
            var details: [String: MediaItem] = [:]
            let rows = try Row.fetchCursor(db, sql: """
                SELECT a.ZUUID, e.ZCAMERAMAKE, e.ZCAMERAMODEL, e.ZLENSMODEL, e.ZFOCALLENGTH, e.ZFOCALLENGTHIN35MM,
                       e.ZAPERTURE, e.ZISO, e.ZSHUTTERSPEED, e.ZFLASHFIRED, e.ZEXPOSUREBIAS
                FROM ZEXTENDEDATTRIBUTES e JOIN ZASSET a ON a.Z_PK = e.ZASSET
                WHERE a.ZUUID IS NOT NULL
                  AND (e.ZCAMERAMODEL IS NOT NULL OR e.ZLENSMODEL IS NOT NULL OR e.ZFOCALLENGTH > 0)
                """)
            while let row = try rows.next() {
                let uuid: String = row[0]
                var item = MediaItem(sourceItemId: uuid, kind: .photo)
                item.makeRaw = row[1]
                item.modelRaw = row[2]
                item.lens = CleanUp.nonBlank(row[3])
                item.focalLength = positive(row[4])
                item.focalLength35 = positive(row[5])
                item.aperture = positive(row[6])
                item.iso = (row[7] as Int?).flatMap { $0 > 0 ? $0 : nil }
                item.exposureTime = positive(row[8])
                item.flashFired = (row[9] as Int?).map { $0 != 0 }
                if let bias = row[10] as Double? { item.attributes["exposureBias"] = .double(bias) }
                details[uuid] = item
            }
            return details
        }
        return Result(schemaVersion: schemaVersion(library), details: details)
    }

    private static func positive(_ value: Double?) -> Double? { value.flatMap { $0 > 0 ? $0 : nil } }

    private static func checkSchema(_ db: Database) throws {
        guard try db.tableExists("ZASSET"), try db.tableExists("ZEXTENDEDATTRIBUTES") else {
            throw PhotosDatabaseError.unknownSchema("ZASSET or ZEXTENDEDATTRIBUTES missing")
        }
        let have = Set(try db.columns(in: "ZEXTENDEDATTRIBUTES").map(\.name))
        let missing = requiredColumns.filter { !have.contains($0) }
        guard missing.isEmpty else { throw PhotosDatabaseError.unknownSchema("missing \(missing.joined(separator: ", "))") }
        guard try db.columns(in: "ZASSET").contains(where: { $0.name == "ZUUID" }) else {
            throw PhotosDatabaseError.unknownSchema("ZASSET.ZUUID missing")
        }
    }

    static func schemaVersion(_ library: URL) -> String? {
        let url = library.appending(path: "database/DataModelVersion.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["LibrarySchemaVersion"] else { return nil }
        return "\(version)"
    }

    /// Gives camera details to every Apple Photos photo that has no header
    /// yet (not tried, or original in iCloud only), in batches. Returns how many were filled.
    @discardableResult
    public static func fill(store: MediaStore, sourceId: Int64, details: [String: MediaItem]) throws -> Int {
        var filled: [MediaItem] = []
        for item in try store.items(inSource: sourceId) where ApplePhotosHeader.needsHeader(item) {
            let uuid = String(item.sourceItemId.prefix { $0 != "/" })
            guard let header = details[uuid] else { continue }
            filled.append(ApplePhotosHeader.merge(header: header, into: item, state: .library))
        }
        for start in stride(from: 0, to: filled.count, by: 1_000) {
            try store.replaceItems(Array(filled[start..<min(start + 1_000, filled.count)]), inSource: sourceId)
        }
        return filled.count
    }
}
