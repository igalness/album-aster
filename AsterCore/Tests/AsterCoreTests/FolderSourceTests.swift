import Foundation
import Testing
import UniformTypeIdentifiers
@testable import AsterCore

/// One at a time: reading a video blocks its thread on AVFoundation's async loading, so as many of
/// these at once as the Mac has cores would leave no thread for the loading (M40-01).
@Suite(.serialized) struct FolderSourceTests {
    /// wedding/
    ///   DSC_0001.JPG       Nikon, Bansko GPS
    ///   DSC_0002.dng       "RAW" (TIFF data) with twin DSC_0002.JPG
    ///   day2/IMG_0003.HEIC
    ///   day2/clip.mov      not a real movie: still a video
    ///   .hidden.jpg        skipped
    ///   notes.txt          skipped
    private func makeFolder(_ root: URL) throws -> URL {
        let folder = root.appending(path: "wedding", directoryHint: .isDirectory)
        let day2 = folder.appending(path: "day2", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: day2, withIntermediateDirectories: true)
        try writeSampleImage(to: folder.appending(path: "DSC_0001.JPG"), type: .jpeg, properties: nikonProperties)
        try writeSampleImage(to: folder.appending(path: "DSC_0002.dng"), type: .tiff, properties: nikonProperties)
        try writeSampleImage(to: folder.appending(path: "DSC_0002.JPG"), type: .jpeg, properties: nikonProperties)
        try writeSampleImage(to: day2.appending(path: "IMG_0003.HEIC"), type: .heic)
        try Data("not a movie".utf8).write(to: day2.appending(path: "clip.mov"))
        try writeSampleImage(to: folder.appending(path: ".hidden.jpg"), type: .jpeg)
        try Data("hello".utf8).write(to: folder.appending(path: "notes.txt"))
        return folder
    }

    private func scan(_ source: FolderSource) throws -> ([MediaItem], FolderScanSummary) {
        var items: [MediaItem] = []
        let summary = try source.scan { items.append($0) }
        return (items.sorted { $0.sourceItemId < $1.sourceItemId }, summary)
    }

    @Test func scansSubfoldersPairsRAWWithJPEGAndRecordsVideos() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let (items, summary) = try scan(FolderSource(folder: try makeFolder(temp.url)))
        #expect(items.map(\.sourceItemId) == ["DSC_0001.JPG", "DSC_0002.dng", "day2/IMG_0003.HEIC", "day2/clip.mov"])
        #expect(items.map(\.kind) == [.photo, .photo, .photo, .video])
        #expect(summary.rawJPEGPairs == 1)
        #expect(summary.filesRead == 5)
        #expect(summary.filesReused == 0)
        let raw = items[1]
        #expect(raw.modelRaw == "NIKON D610")
        #expect(raw.attributes["folder.twin"] == .text("DSC_0002.JPG"))
    }

    @Test func fillsTheCountryFromCoordinates() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let (items, _) = try scan(FolderSource(folder: try makeFolder(temp.url)))
        #expect(items[0].countryName == "Bulgaria")
        #expect(items[0].countryCode == "BG")
    }

    @Test func rescanReadsOnlyNewAndChangedFiles() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let store = try MediaStore.inMemory()
        let first = try store.importSource(FolderSource(folder: folder))
        #expect(first.itemCount == 4)

        try writeSampleImage(to: folder.appending(path: "day2/IMG_0004.HEIC"), type: .heic)
        try writeSampleImage(to: folder.appending(path: "DSC_0001.JPG"), type: .jpeg, properties: nikonProperties, width: 80)
        let previous = try FolderSource.previousItems(in: store, folder: folder)
        let second = try store.importSource(FolderSource(folder: folder, previous: previous))
        #expect(second.itemCount == 5)
        #expect(second.summary.filesRead == 2)     // the new HEIC and the rewritten JPEG
        #expect(second.summary.filesReused == 4)   // the pair (two files), the old HEIC, the video
        let items = try store.items(inSource: second.sourceId)
        #expect(items.first { $0.sourceItemId == "DSC_0001.JPG" }?.width == 80)
    }

    @Test func scanningChangesNoFile() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let old = Date(timeIntervalSince1970: 1_500_000_000)
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder.path).map { folder.appending(path: $0) }
            .filter { !$0.hasDirectoryPath && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        for file in files { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path) }
        _ = try scan(FolderSource(folder: folder))
        for file in files {
            let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
            #expect(date == old, "\(file.lastPathComponent)")
        }
    }

    @Test func reportsTheFileCountBeforeReading() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        var total: Int?
        _ = try FolderSource(folder: try makeFolder(temp.url)).scan(expectedTotal: { total = $0 }) { _ in }
        #expect(total == 4)
    }

    @Test func identity() throws {
        let source = FolderSource(folder: URL(filePath: "/Volumes/Card/Wedding 2026", directoryHint: .isDirectory))
        #expect(FolderSource.kind == "folder")
        #expect(source.displayName == "Wedding 2026")
        #expect(source.location == "/Volumes/Card/Wedding 2026")
    }

    // MARK: M40-01, a folder that cannot be read

    private func setPermissions(_ mode: Int, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    @Test func rescanningAMissingFolderFailsAndKeepsWhatWasScanned() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let store = try MediaStore.inMemory()
        let first = try store.importSource(FolderSource(folder: folder))
        try FileManager.default.moveItem(at: folder, to: temp.url.appending(path: "away"))
        let previous = try FolderSource.previousItems(in: store, folder: folder)
        #expect(throws: FolderError.cannotBeListed) { try store.importSource(FolderSource(folder: folder, previous: previous)) }
        #expect(try store.items(inSource: first.sourceId).count == 4)
    }

    @Test func rescanningAFolderWithoutPermissionFailsAndKeepsWhatWasScanned() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let store = try MediaStore.inMemory()
        let first = try store.importSource(FolderSource(folder: folder))
        try setPermissions(0, folder)
        defer { try? setPermissions(0o755, folder) }
        let previous = try FolderSource.previousItems(in: store, folder: folder)
        #expect(throws: FolderError.cannotBeListed) { try store.importSource(FolderSource(folder: folder, previous: previous)) }
        #expect(try store.items(inSource: first.sourceId).count == 4)
    }

    @Test func aFolderThatGoesAwayDuringAScanFailsIt() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        var emitted = 0
        #expect(throws: FolderError.cannotBeListed) {
            try FolderSource(folder: folder).scan { _ in
                emitted += 1
                if emitted == 1 { try FileManager.default.moveItem(at: folder, to: temp.url.appending(path: "away")) }
            }
        }
    }

    @Test func aSubfolderThatCannotBeListedKeepsItsEarlierItems() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let store = try MediaStore.inMemory()
        let first = try store.importSource(FolderSource(folder: folder))
        let day2 = folder.appending(path: "day2", directoryHint: .isDirectory)
        try setPermissions(0, day2)
        defer { try? setPermissions(0o755, day2) }
        try FileManager.default.removeItem(at: folder.appending(path: "DSC_0001.JPG"))
        let previous = try FolderSource.previousItems(in: store, folder: folder)
        _ = try store.importSource(FolderSource(folder: folder, previous: previous))
        #expect(try store.items(inSource: first.sourceId).map(\.sourceItemId).sorted() == ["DSC_0002.dng", "day2/IMG_0003.HEIC", "day2/clip.mov"])
    }

    @Test func aFolderThatIsReallyEmptyCountsAsEmpty() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = try makeFolder(temp.url)
        let store = try MediaStore.inMemory()
        _ = try store.importSource(FolderSource(folder: folder))
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
        let previous = try FolderSource.previousItems(in: store, folder: folder)
        #expect(try store.importSource(FolderSource(folder: folder, previous: previous)).itemCount == 0)
    }
}
