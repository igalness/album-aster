import Foundation
import Testing
@testable import AsterCore

/// M9-01: libraries are recognised by name, then checked inside, never by file type.
struct LibraryPickTests {
    private func url(_ name: String, directory: Bool = true) -> URL {
        URL(filePath: "/Users/someone/Pictures").appending(path: name, directoryHint: directory ? .isDirectory : .notDirectory)
    }

    @Test(arguments: ["Lightroom Library.lrlibrary", "LIGHTROOM LIBRARY.LRLIBRARY", "Old.LrLibrary", "x.lrlibrary"])
    func lightroomLibraryNamesInAnyCase(_ name: String) {
        #expect(LibraryPick.isLightroomLibrary(url(name)))
        #expect(LibraryPick.isLightroomLibrary(url(name, directory: false)))
    }

    @Test(arguments: [".lrlibrary", "lrlibrary", "Lightroom Library", "Lightroom Library.lrlibrary.zip",
                      "Lightroom Catalog.lrcat", "Lightroom Library.lrlibrary copy", "Photos Library.photoslibrary"])
    func otherNamesAreNotLightroomLibraries(_ name: String) {
        #expect(!LibraryPick.isLightroomLibrary(url(name)))
    }

    @Test func photosLibraryNamesInAnyCase() {
        #expect(LibraryPick.isPhotosLibrary(url("Photos Library.photoslibrary")))
        #expect(LibraryPick.isPhotosLibrary(url("Family.PHOTOSLIBRARY")))
        #expect(!LibraryPick.isPhotosLibrary(url(".photoslibrary")))
        #expect(!LibraryPick.isPhotosLibrary(url("Lightroom Library.lrlibrary")))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryPickTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aLightroomLibraryNeedsACatalogInside() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Lightroom Library.lrlibrary", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        #expect(LibraryPick.checkLightroom(library) == .noLightroomCatalog(name: "Lightroom Library.lrlibrary"))

        let account = library.appending(path: String(repeating: "a1", count: 16), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        try Data().write(to: account.appending(path: "Managed Catalog.mcat"))
        #expect(LibraryPick.checkLightroom(library) == nil)

        let folder = root.appending(path: "Holidays", directoryHint: .isDirectory)
        #expect(LibraryPick.checkLightroom(folder) == .notALightroomLibrary(name: "Holidays"))
    }

    @Test func aPhotosLibraryNeedsItsDatabase() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Photos Library.photoslibrary", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: library.appending(path: "database"), withIntermediateDirectories: true)
        #expect(LibraryPick.checkPhotos(library) == .noPhotosDatabase(name: "Photos Library.photoslibrary"))
        try Data().write(to: library.appending(path: "database/Photos.sqlite"))
        #expect(LibraryPick.checkPhotos(library) == nil)
        #expect(LibraryPick.checkPhotos(root.appending(path: "Lightroom Library.lrlibrary")) == .notAPhotosLibrary(name: "Lightroom Library.lrlibrary"))
    }
}
