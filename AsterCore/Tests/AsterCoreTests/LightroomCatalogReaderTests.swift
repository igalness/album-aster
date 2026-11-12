import CryptoKit
import Foundation
import GRDB
import Testing
@testable import AsterCore

/// A scratch directory under the system temporary folder, removed by `cleanUp()`.
struct TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "AsterCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: url)
    }

    /// A writable copy of the fixture library, for tests that need to change it.
    func copyOfFixtureLibrary() throws -> URL {
        let destination = url.appending(path: "Library.lrlibrary", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: Fixture.library, to: destination)
        return destination
    }
}

private func sha256(of url: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}

@Suite struct LightroomCatalogReaderTests {
    // MARK: locating the account folder

    @Test func locatesTheAccountFolder() throws {
        let location = try LightroomLibrary.locate(Fixture.library)
        #expect(location.accountFolder.lastPathComponent == "0123456789abcdef0123456789abcdef")
        #expect(location.otherAccountFolders.isEmpty)
    }

    @Test func picksTheLargestAccountWhenThereAreSeveral() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let small = library.appending(path: "ffffffffffffffffffffffffffffffff", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: small, withIntermediateDirectories: true)
        try Data([0]).write(to: small.appending(path: "Managed Catalog.mcat"))

        let location = try LightroomLibrary.locate(library)
        #expect(location.accountFolder.lastPathComponent == "0123456789abcdef0123456789abcdef")
        #expect(location.otherAccountFolders.map(\.lastPathComponent) == ["ffffffffffffffffffffffffffffffff"])
    }

    @Test func ignoresFoldersThatAreNotAccounts() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        for name in ["profiles", "user", "0123"] {
            try FileManager.default.createDirectory(at: library.appending(path: name), withIntermediateDirectories: true)
        }
        let location = try LightroomLibrary.locate(library)
        #expect(location.accountFolder.lastPathComponent == "0123456789abcdef0123456789abcdef")
        #expect(location.otherAccountFolders.isEmpty)
    }

    @Test func failsWhenThereIsNoAccountFolder() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        #expect(throws: LightroomError.noAccountFolder) { try LightroomLibrary.locate(temp.url) }
    }

    // MARK: reading

    @Test func readsImagesAndVideosFromTheFixture() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }

        var images = 0
        var videos = 0
        let summary = try LightroomLibrary.read(Fixture.library, workingDirectory: temp.url) { document in
            switch document.subtype {
            case .image: images += 1
            case .video: videos += 1
            }
        }
        #expect(images == 11)
        #expect(videos == 1)
        #expect(summary.schemaVersion == "1.2")
        #expect(summary.images == 11)
        #expect(summary.videos == 1)
        #expect(summary.deletedAssetsSkipped == 1)
        #expect(summary.nonAssetDocsSkipped == 1)
        #expect(summary.decodeFailures.isEmpty)
    }

    @Test func usesTheWinningRevision() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        var models: [String: String] = [:]
        try LightroomLibrary.read(Fixture.library, workingDirectory: temp.url) { document in
            models[document.fullDocId] = document.content["xmp"]["tiff"]["Model"].stringValue
        }
        #expect(models["a13"] == "NIKON D500")
        #expect(models["a11"] == nil, "deleted image must be skipped")
        #expect(models["b01"] == nil, "album must be skipped")
    }

    @Test func leavesTheLibraryUnchangedAndCleansUpItsCopy() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let before = try sha256(of: Fixture.catalog)
        let listingBefore = try FileManager.default.contentsOfDirectory(atPath: Fixture.catalog.deletingLastPathComponent().path)

        try LightroomLibrary.read(Fixture.library, workingDirectory: temp.url) { _ in }

        #expect(try sha256(of: Fixture.catalog) == before)
        let listingAfter = try FileManager.default.contentsOfDirectory(atPath: Fixture.catalog.deletingLastPathComponent().path)
        #expect(listingAfter.sorted() == listingBefore.sorted(), "no -wal or -shm may appear next to the original")
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.url.path).isEmpty, "copy is removed")
    }

    @Test func seesChangesStillInTheWriteAheadLog() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let catalog = library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")

        // Play Lightroom: keep a connection open in WAL mode so the change
        // stays in the -wal file and is not checkpointed into the .mcat.
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA wal_autocheckpoint = 0")
        }
        let lightroom = try DatabasePool(path: catalog.path, configuration: config)
        try lightroom.write { db in
            try db.execute(sql: "UPDATE docs SET deleted = 1 WHERE fullDocId = 'a01'")
        }
        #expect(FileManager.default.fileExists(atPath: catalog.path + "-wal"))

        let work = temp.url.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let summary = try LightroomLibrary.read(library, workingDirectory: work) { _ in }
        #expect(summary.images == 10)
        try lightroom.close()
    }

    @Test func refusesAnUnknownSchemaVersionAndReadsNothing() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let catalog = library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")
        let queue = try DatabaseQueue(path: catalog.path)
        try queue.write { db in
            try db.execute(sql: "UPDATE schemaVersion SET currentVersion = '9.9'")
        }
        try queue.close()

        let work = temp.url.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var seen = 0
        #expect(throws: LightroomError.unsupportedSchemaVersion("9.9")) {
            try LightroomLibrary.read(library, workingDirectory: work) { _ in seen += 1 }
        }
        #expect(seen == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: work.path).isEmpty, "copy is removed on failure too")
    }

    @Test func refusesACatalogWithoutASchemaVersionTable() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let catalog = library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")
        let queue = try DatabaseQueue(path: catalog.path)
        try queue.write { db in try db.execute(sql: "DROP TABLE schemaVersion") }
        try queue.close()

        let work = temp.url.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        #expect(throws: LightroomError.notACatalog) {
            try LightroomLibrary.read(library, workingDirectory: work) { _ in }
        }
    }

    /// The real catalog stores every revision's MessagePack as TEXT, not
    /// BLOB, with bytes that are not valid UTF-8.
    @Test func readsContentStoredAsText() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let catalog = library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")
        let queue = try DatabaseQueue(path: catalog.path)
        try queue.write { db in
            try db.execute(sql: "UPDATE revs SET content = CAST(content AS TEXT)")
            #expect(try String.fetchAll(db, sql: "SELECT DISTINCT typeof(content) FROM revs") == ["text"])
        }
        try queue.close()

        let work = temp.url.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var models: [String: String] = [:]
        let summary = try LightroomLibrary.read(library, workingDirectory: work) { document in
            models[document.fullDocId] = document.content["xmp"]["tiff"]["Model"].stringValue
        }
        #expect(summary.decodeFailures.isEmpty)
        #expect(summary.images == 11)
        #expect(models["a13"] == "NIKON D500")
        #expect(models["a01"] == "NIKON D610")
    }

    @Test func reportsUndecodableDocumentsAndKeepsGoing() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try temp.copyOfFixtureLibrary()
        let catalog = library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")
        let queue = try DatabaseQueue(path: catalog.path)
        try queue.write { db in
            try db.execute(sql: "UPDATE revs SET content = x'C1' WHERE sequence = 2")
        }
        try queue.close()

        let work = temp.url.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let summary = try LightroomLibrary.read(library, workingDirectory: work) { _ in }
        #expect(summary.images == 10)
        #expect(summary.decodeFailures.map(\.fullDocId) == ["a02"])
    }
}
