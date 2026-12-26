import Foundation
import GRDB
import Testing
@testable import AsterCore

@Suite struct StoreFileTests {
    private func damagedStore(in temp: TemporaryDirectory) throws -> String {
        let path = temp.url.appending(path: "library.sqlite").path
        try Data(repeating: 0x41, count: 8192).write(to: URL(filePath: path))
        return path
    }

    @Test func aFileThatIsNoDatabaseIsDamaged() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = try damagedStore(in: temp)
        let error = #expect(throws: (any Error).self) { try MediaStore(path: path) }
        #expect(error.map(StoreFile.isDamaged) == true)
    }

    @Test func aStoreThatCannotBeReachedIsNotDamaged() throws {
        let error = #expect(throws: (any Error).self) { try MediaStore(path: "/nowhere/at/all/library.sqlite") }
        #expect(error.map(StoreFile.isDamaged) == false)
        #expect(!StoreFile.isDamaged(DatabaseError(resultCode: .SQLITE_FULL)))
    }

    @Test func settingAsideKeepsEveryFileAndLetsANewStoreOpen() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = try damagedStore(in: temp)
        try Data("wal".utf8).write(to: URL(filePath: path + "-wal"))
        let aside = try StoreFile.setAside(path: path)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: path + "-wal"))
        #expect(try Data(contentsOf: aside) == Data(repeating: 0x41, count: 8192))
        #expect(try Data(contentsOf: URL(filePath: aside.path + "-wal")) == Data("wal".utf8))
        #expect(try MediaStore(path: path).sources().isEmpty)
    }

    @Test func settingAsideTwiceKeepsBoth() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try StoreFile.setAside(path: try damagedStore(in: temp), now: now)
        let second = try StoreFile.setAside(path: try damagedStore(in: temp), now: now)
        #expect(first != second)
        #expect(FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path))
    }
}
