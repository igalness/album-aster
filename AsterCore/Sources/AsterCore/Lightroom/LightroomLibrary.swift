import Foundation
import GRDB

public enum LightroomError: Error, Equatable, Sendable {
    /// The folder holds no `<32 hex>/Managed Catalog.mcat`.
    case noAccountFolder
    /// The file opened but is not a Lightroom catalog (no `schemaVersion` table).
    case notACatalog
    /// The catalog's `schemaVersion` is not one this build understands.
    case unsupportedSchemaVersion(String)
    /// The catalog kept changing while it was being copied, probably because
    /// Lightroom is syncing. Try again when it is idle.
    case catalogChangedDuringCopy
}

/// The asset subtypes Album Aster imports.
public enum LightroomAssetSubtype: String, Sendable {
    case image
    case video
}

/// One current, non-deleted image or video document from the catalog.
public struct LightroomDocument: Sendable {
    public let localDocId: Int64
    public let fullDocId: String
    public let subtype: LightroomAssetSubtype
    /// The decoded MessagePack content of the winning revision.
    public let content: MessagePackValue
}

public struct LightroomReadSummary: Sendable, Equatable {
    public struct DecodeFailure: Sendable, Equatable {
        public let fullDocId: String
        public let error: MessagePackError
    }

    public var accountFolder: URL
    /// Other account folders found in the library and not imported.
    public var otherAccountFolders: [URL]
    public var schemaVersion: String
    public var images = 0
    public var videos = 0
    /// Image and video documents marked deleted.
    public var deletedAssetsSkipped = 0
    /// Asset documents of other subtypes: person, preset, stack and so on.
    public var otherAssetsSkipped = 0
    /// Documents that are not assets: albums, versions and so on.
    public var nonAssetDocsSkipped = 0
    public var decodeFailures: [DecodeFailure] = []
}

/// Reads a Lightroom (cloud) `.lrlibrary` package. Never writes to it: the
/// catalog and its write-ahead log are copied into a working directory first,
/// and only the copy is opened.
public enum LightroomLibrary {
    public static let supportedSchemaVersions: Set<String> = ["1.2"]
    static let catalogName = "Managed Catalog.mcat"

    public struct Location: Sendable, Equatable {
        public let accountFolder: URL
        public let otherAccountFolders: [URL]

        public var catalog: URL { accountFolder.appending(path: LightroomLibrary.catalogName) }
    }

    /// Finds the account folder to import. When there are several, the one
    /// with the largest catalog wins and the others are reported.
    public static func locate(_ library: URL) throws -> Location {
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(
            at: library, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []

        let accounts: [(url: URL, size: Int64)] = children.compactMap { url in
            guard isAccountFolderName(url.lastPathComponent) else { return nil }
            let catalog = url.appending(path: catalogName)
            guard fm.fileExists(atPath: catalog.path) else { return nil }
            let size = fileSize(catalog) + fileSize(URL(filePath: catalog.path + "-wal"))
            return (url, size)
        }
        .sorted { $0.size != $1.size ? $0.size > $1.size : $0.url.lastPathComponent < $1.url.lastPathComponent }

        guard let chosen = accounts.first else { throw LightroomError.noAccountFolder }
        let others = accounts.dropFirst().map(\.url).sorted { $0.lastPathComponent < $1.lastPathComponent }
        return Location(accountFolder: chosen.url, otherAccountFolders: others)
    }

    /// Copies the catalog into `workingDirectory`, checks its schema version and
    /// calls `body` with every current image and video document. The copy is
    /// removed before returning, whether or not reading succeeded.
    ///
    /// On an unsupported schema version nothing is passed to `body`.
    /// `expectedTotal` hears the number of documents before the first one.
    @discardableResult
    public static func read(
        _ library: URL,
        workingDirectory: URL,
        expectedTotal: (Int) throws -> Void = { _ in },
        _ body: (LightroomDocument) throws -> Void
    ) throws -> LightroomReadSummary {
        let location = try ScanPhases.measure("find catalog") { try locate(library) }
        let copyFolder = workingDirectory.appending(path: "lightroom-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: copyFolder) }

        let copy = try ScanPhases.measure("copy catalog") { try copyCatalog(location.catalog, into: copyFolder) }
        // Memory-mapped reads of the copy save about 10% of a full scan.
        var config = Configuration()
        config.prepareDatabase { db in try db.execute(sql: "PRAGMA mmap_size = 4294967296") }
        let queue = try DatabaseQueue(path: copy.path, configuration: config)
        defer { try? queue.close() }

        return try queue.read { db in
            let version = try ScanPhases.measure("check schema") { try schemaVersion(db) }
            guard supportedSchemaVersions.contains(version) else {
                throw LightroomError.unsupportedSchemaVersion(version)
            }
            var summary = LightroomReadSummary(
                accountFolder: location.accountFolder,
                otherAccountFolders: location.otherAccountFolders,
                schemaVersion: version
            )
            let total = try ScanPhases.measure("count documents") { try countSkipped(db, into: &summary) }
            try expectedTotal(total)
            try readDocuments(db, into: &summary, body)
            return summary
        }
    }

    // MARK: copying

    /// Copies the `.mcat` with its `-wal` and `-shm` siblings. If any of them
    /// changes size or modification date during the copy, it tries again.
    /// Also used for the Photos library's database, under its own `name`.
    static func copyCatalog(_ catalog: URL, into folder: URL, name: String = catalogName, attempts: Int = 3) throws -> URL {
        let fm = FileManager.default
        let sources = ["", "-wal", "-shm"].map { URL(filePath: catalog.path + $0) }
        let destination = folder.appending(path: name)

        for _ in 0..<attempts {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let before = sources.map(fileStamp)
            for source in sources where fm.fileExists(atPath: source.path) {
                let suffix = String(source.path.dropFirst(catalog.path.count))
                try fm.copyItem(at: source, to: URL(filePath: destination.path + suffix))
            }
            if sources.map(fileStamp) == before { return destination }
        }
        throw LightroomError.catalogChangedDuringCopy
    }

    // MARK: queries

    private static func schemaVersion(_ db: Database) throws -> String {
        guard try db.tableExists("schemaVersion"),
              let version = try String.fetchOne(db, sql: "SELECT currentVersion FROM schemaVersion LIMIT 1")
        else { throw LightroomError.notACatalog }
        return version
    }

    /// Fills in the skipped counts and returns how many documents will be read.
    private static func countSkipped(_ db: Database, into summary: inout LightroomReadSummary) throws -> Int {
        let row = try Row.fetchOne(db, sql: """
            SELECT
              SUM(type = 'asset' AND subtype IN ('image', 'video') AND deleted != 0),
              SUM(type = 'asset' AND (subtype IS NULL OR subtype NOT IN ('image', 'video'))),
              SUM(type IS NULL OR type != 'asset'),
              SUM(type = 'asset' AND subtype IN ('image', 'video') AND deleted = 0)
            FROM docs
            """)
        summary.deletedAssetsSkipped = row?[0] ?? 0
        summary.otherAssetsSkipped = row?[1] ?? 0
        summary.nonAssetDocsSkipped = row?[2] ?? 0
        return row?[3] ?? 0
    }

    private static func readDocuments(
        _ db: Database,
        into summary: inout LightroomReadSummary,
        _ body: (LightroomDocument) throws -> Void
    ) throws {
        let rows = try Row.fetchCursor(db, sql: """
            SELECT d.localDocId, d.fullDocId, d.subtype, r.content
            FROM docs d JOIN revs r ON r.sequence = d.winningRevSequence
            WHERE d.type = 'asset' AND d.subtype IN ('image', 'video') AND d.deleted = 0
            """)
        while let row = try rows.next() {
            let fullDocId: String = row[1]
            guard let subtype = LightroomAssetSubtype(rawValue: row[2]) else { continue }
            let content: MessagePackValue
            do {
                content = try ScanPhases.measure("decode MessagePack") {
                    try row.withUnsafeData(atIndex: 3) { try MessagePackDecoder.decode($0 ?? Data()) }
                }
            } catch let error as MessagePackError {
                summary.decodeFailures.append(.init(fullDocId: fullDocId, error: error))
                continue
            }
            switch subtype {
            case .image: summary.images += 1
            case .video: summary.videos += 1
            }
            try body(LightroomDocument(localDocId: row[0], fullDocId: fullDocId, subtype: subtype, content: content))
        }
    }

    // MARK: helpers

    static func isAccountFolderName(_ name: String) -> Bool {
        name.count == 32 && name.allSatisfy(\.isHexDigit)
    }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    private struct FileStamp: Equatable {
        let size: Int64
        let modified: Date?
    }

    private static func fileStamp(_ url: URL) -> FileStamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return FileStamp(size: attributes[.size] as? Int64 ?? 0, modified: attributes[.modificationDate] as? Date)
    }
}
