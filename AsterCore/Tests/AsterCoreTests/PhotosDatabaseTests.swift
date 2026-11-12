import Foundation
import GRDB
import Testing
@testable import AsterCore

/// A tiny stand-in for `Photos Library.photoslibrary` with the two tables
/// and the columns Album Aster reads.
private func makePhotosLibrary(in folder: URL, columns: Bool = true) throws -> URL {
    let library = folder.appending(path: "Photos Library.photoslibrary", directoryHint: .isDirectory)
    let database = library.appending(path: "database", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
    let queue = try DatabaseQueue(path: database.appending(path: "Photos.sqlite").path)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY, ZUUID VARCHAR)")
        if columns {
            try db.execute(sql: """
                CREATE TABLE ZEXTENDEDATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER, ZCAMERAMAKE VARCHAR,
                  ZCAMERAMODEL VARCHAR, ZLENSMODEL VARCHAR, ZFOCALLENGTH FLOAT, ZFOCALLENGTHIN35MM INTEGER,
                  ZAPERTURE FLOAT, ZISO INTEGER, ZSHUTTERSPEED FLOAT, ZFLASHFIRED INTEGER, ZEXPOSUREBIAS FLOAT)
                """)
        } else {
            try db.execute(sql: "CREATE TABLE ZEXTENDEDATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER)")
            return
        }
        try db.execute(sql: "INSERT INTO ZASSET VALUES (1, 'D40C6552-363A-4C0D-BF7B-14CA7A471BB8'), (2, 'C801D3A8-0F8F-4EF2-BC80-0255C00CAA33'), (3, 'EMPTY')")
        try db.execute(sql: """
            INSERT INTO ZEXTENDEDATTRIBUTES VALUES
              (1, 1, 'NIKON CORPORATION', 'NIKON D610', '20.0 mm f/1.8', 20.0, 20, 8.0, 1600, 0.004, 0, 0),
              (2, 2, 'FUJIFILM', 'X-T5', '7Artisans XF10mmF2.8', 10.0, 15, 4.0, 500, 0.01, 1, -0.7),
              (3, 3, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)
            """)
    }
    try queue.close()
    try writeTextFile(library.appending(path: "database/DataModelVersion.plist"), """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>LibrarySchemaVersion</key><integer>5001</integer></dict></plist>
        """)
    return library
}

private func writeTextFile(_ url: URL, _ text: String) throws { try Data(text.utf8).write(to: url) }

@Suite struct PhotosDatabaseTests {
    @Test func readsCameraDetailsByUUID() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try makePhotosLibrary(in: temp.url)
        let result = try PhotosDatabase.read(library, workingDirectory: temp.url)
        #expect(result.schemaVersion == "5001")
        #expect(result.details.count == 2)
        let nikon = try #require(result.details["D40C6552-363A-4C0D-BF7B-14CA7A471BB8"])
        #expect(nikon.makeRaw == "NIKON CORPORATION" && nikon.modelRaw == "NIKON D610")
        #expect(nikon.lens == "20.0 mm f/1.8")
        #expect(nikon.focalLength == 20 && nikon.focalLength35 == 20 && nikon.aperture == 8 && nikon.iso == 1600)
        #expect(nikon.exposureTime == 0.004 && nikon.flashFired == false)
        #expect(result.details["C801D3A8-0F8F-4EF2-BC80-0255C00CAA33"]?.attributes["exposureBias"] == .double(-0.7))
    }

    @Test func refusesADatabaseWithoutTheExpectedColumns() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try makePhotosLibrary(in: temp.url, columns: false)
        #expect(throws: PhotosDatabaseError.self) { try PhotosDatabase.read(library, workingDirectory: temp.url) }
    }

    @Test func refusesSomethingThatIsNotAPhotosLibrary() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        #expect(throws: PhotosDatabaseError.notAPhotosLibrary) { try PhotosDatabase.read(temp.url, workingDirectory: temp.url) }
    }

    @Test func leavesTheLibraryUnchangedAndRemovesItsCopy() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let library = try makePhotosLibrary(in: temp.url)
        let file = library.appending(path: "database/Photos.sqlite")
        let before = try Data(contentsOf: file)
        let work = temp.url.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        _ = try PhotosDatabase.read(library, workingDirectory: work)
        #expect(try Data(contentsOf: file) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: work.path).isEmpty)
    }

    @Test func fillsPhotosThatHaveNoHeaderAndCountsThem() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let assets = ["D40C6552-363A-4C0D-BF7B-14CA7A471BB8/L0/001", "C801D3A8-0F8F-4EF2-BC80-0255C00CAA33/L0/001", "OTHER/L0/001"].map {
            PhotoAsset(id: $0, kind: .photo, creationDate: nil, modificationDate: nil, latitude: nil, longitude: nil,
                       width: nil, height: nil, duration: nil, isFavorite: false, flags: [])
        }
        let id = try store.importSource(ApplePhotosSource(assets: assets)).sourceId
        let details = try PhotosDatabase.read(try makePhotosLibrary(in: temp.url), workingDirectory: temp.url).details
        let filled = try PhotosDatabase.fill(store: store, sourceId: id, details: details)
        #expect(filled == 2)
        let coverage = try ApplePhotosHeaderPass.coverage(store: store, sourceId: id)
        #expect(coverage.fromLibrary == 2 && coverage.pending == 1)
        // Filled photos need no header pass; the rest still do.
        #expect(try ApplePhotosHeaderPass.remaining(store: store, sourceId: id).pending == 1)
        let items = try store.items(inSource: id)
        #expect(items.first { $0.sourceItemId.hasPrefix("C801") }?.modelRaw == "X-T5")
    }
}
