import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AsterCore

/// M33-01: each photo's maximum aperture and the lens specification, read on a scan into the
/// open attributes table; the first scan under 1.5.0 reads every header once more, the next
/// skips unchanged files again. Every file here is invented.
@Suite struct MaximumApertureReadingTests {
    private var zoomProperties: [CFString: Any] {
        var properties = nikonProperties
        var exif = properties[kCGImagePropertyExifDictionary] as! [CFString: Any]
        exif[kCGImagePropertyExifMaxApertureValue] = 3.0          // APEX 3: f/2.83
        exif[kCGImagePropertyExifLensSpecification] = [24.0, 70.0, 2.8, 2.8]
        properties[kCGImagePropertyExifDictionary] = exif
        return properties
    }

    @Test func theApexValueIsAnFNumber() {
        #expect(MaximumAperture.fNumber(apex: 3) == 2.83)
        #expect(MaximumAperture.fNumber(apex: 2) == 2)
        #expect(MaximumAperture.fNumber(apex: 1) == 1.41)
        #expect(MaximumAperture.fNumber(apex: 0) == nil)
        #expect(MaximumAperture.fNumber(apex: nil) == nil)
        #expect(MaximumAperture.fNumber(apex: 20) == nil)
    }

    @Test func theSpecificationRoundTrips() throws {
        let spec = try #require(MaximumAperture.Specification([18, 55, 2.8, 4]))
        #expect(spec.text == "18,55,2.8,4")
        #expect(MaximumAperture.Specification(text: spec.text) == spec)
        #expect(!spec.isPrime)
        // A prime that writes 0 for its long end.
        #expect(MaximumAperture.Specification([35, 35, 1.4, 0])?.long == 1.4)
        #expect(MaximumAperture.Specification([35, 35, 0, 0]) == nil)
    }

    @Test func theHeaderReaderReadsBoth() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let with = temp.url.appending(path: "with.JPG"), without = temp.url.appending(path: "without.JPG")
        try writeSampleImage(to: with, type: .jpeg, properties: zoomProperties)
        try writeSampleImage(to: without, type: .jpeg, properties: nikonProperties)
        let read = try #require(FileHeaderReader.item(at: with, id: "with"))
        #expect(read.attributes[MaximumAperture.fileKey] == .double(2.83))
        #expect(read.attributes[MaximumAperture.specificationKey] == .text("24,70,2.8,2.8"))
        let none = try #require(FileHeaderReader.item(at: without, id: "without"))
        #expect(none.attributes[MaximumAperture.fileKey] == .double(0), "read under 1.5.0, and the file gives none")
        #expect(none.attributes[MaximumAperture.specificationKey] == nil)
    }

    /// A folder scanned by 1.4.0 (no maximum aperture rows): the first 1.5.0 scan reads every
    /// photo's header once more, the next one reads none of the unchanged files.
    @Test func aFolderReadsEveryHeaderOnceMore() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = temp.url.appending(path: "trip", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeSampleImage(to: folder.appending(path: "A.JPG"), type: .jpeg, properties: zoomProperties)
        try writeSampleImage(to: folder.appending(path: "B.JPG"), type: .jpeg, properties: nikonProperties)
        try Data("not a movie".utf8).write(to: folder.appending(path: "clip.mov"))
        let store = try MediaStore.inMemory()
        let first = try store.importSource(FolderSource(folder: folder))
        // As 1.4.0 left it: the same items without the two new rows.
        let older = try store.items(inSource: first.sourceId).map { item -> MediaItem in
            var item = item
            item.attributes[MaximumAperture.fileKey] = nil
            item.attributes[MaximumAperture.specificationKey] = nil
            return item
        }
        try store.replaceItems(older, inSource: first.sourceId)
        #expect(try store.items(inSource: first.sourceId).allSatisfy { !MaximumAperture.wasRead($0) })

        let once = try store.importSource(FolderSource(folder: folder, previous: FolderSource.previousItems(in: store, folder: folder)))
        #expect(once.summary.filesRead == 2, "both photos read once more")
        #expect(once.summary.filesReused == 1, "the video is not")
        let items = try store.items(inSource: once.sourceId)
        #expect(items.first { $0.sourceItemId == "A.JPG" }?.attributes[MaximumAperture.fileKey] == .double(2.83))

        let again = try store.importSource(FolderSource(folder: folder, previous: FolderSource.previousItems(in: store, folder: folder)))
        #expect(again.summary.filesRead == 0 && again.summary.filesReused == 3, "after that, unchanged files are skipped")
    }

    private func assets(_ count: Int) -> [PhotoAsset] {
        (0..<count).map {
            PhotoAsset(id: "P\($0)", kind: .photo, creationDate: Date(timeIntervalSince1970: 1_600_000_000), modificationDate: nil,
                       latitude: nil, longitude: nil, width: 10, height: 10, duration: nil, isFavorite: false, flags: [])
        }
    }

    /// Invented originals: a header as 1.4.0 read it (no maximum aperture rows), or as 1.5.0
    /// reads it, f/1.6 written in the file.
    private func reader(as15: Bool, notLocal: Set<String> = []) -> ([String]) -> [String: PhotoKitLibrary.HeaderResult] {
        { ids in
            Dictionary(uniqueKeysWithValues: ids.map { id in
                if notLocal.contains(id) { return (id, .notLocal) }
                var header = MediaItem(sourceItemId: id, kind: .photo)
                header.makeRaw = "Apple"
                header.modelRaw = "iPhone 13"
                header.aperture = 1.6
                if as15 { header.attributes = MaximumAperture.attributes(maximum: 1.6, specification: nil) }
                return (id, .header(header))
            })
        }
    }

    @Test func applePhotosReadsEveryHeaderOnceMoreOnlyWhenTheUserScans() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ApplePhotosSource(assets: assets(250))).sourceId
        // Pass two under 1.4.0.
        try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: reader(as15: false))
        // A pass resumed on its own reads nothing again.
        let resumed = try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: reader(as15: true))
        #expect(resumed.total == 0)
        // A scan the user starts reads every header once more; one original is now in iCloud only.
        let rescan = try ApplePhotosHeaderPass.run(store: store, sourceId: id, rereadsOlder: true,
                                                   readHeaders: reader(as15: true, notLocal: ["P3"]))
        #expect(rescan.total == 250 && rescan.done == 250)
        let items = try store.items(inSource: id)
        #expect(items.allSatisfy(MaximumAperture.wasRead))
        #expect(items.filter { $0.attributes[MaximumAperture.fileKey] == .double(1.6) }.count == 249)
        // The one in iCloud keeps what 1.4.0 read, and is still counted as read.
        let kept = try #require(items.first { $0.sourceItemId == "P3" })
        #expect(kept.modelRaw == "iPhone 13" && kept.attributes[MaximumAperture.fileKey] == .double(0))
        #expect(try ApplePhotosHeaderPass.coverage(store: store, sourceId: id).read == 250)
        // After that, nothing is read again.
        let next = try ApplePhotosHeaderPass.run(store: store, sourceId: id, rereadsOlder: true, readHeaders: reader(as15: true))
        #expect(next.total == 0)
    }

    @Test func lightroomReadsTheCatalogsMaximumForEveryImage() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let id = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let photos = try store.items(inSource: id).filter { $0.kind == .photo }
        #expect(!photos.isEmpty && photos.allSatisfy(MaximumAperture.wasRead))
        #expect(photos.allSatisfy { $0.attributes[MaximumAperture.specificationKey] == nil }, "the catalog holds no lens specification")
    }
}

@Suite struct RescanNoteTests {
    @Test func aSourceScannedBefore15NeedsARescan() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let folder = temp.url.appending(path: "f", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeSampleImage(to: folder.appending(path: "A.JPG"), type: .jpeg, properties: nikonProperties)
        let store = try MediaStore.inMemory()
        let id = try store.importSource(FolderSource(folder: folder)).sourceId
        #expect(try !store.needsRescanForMaximums(id))
        var older = try store.items(inSource: id)
        older[0].attributes[MaximumAperture.fileKey] = nil
        try store.replaceItems(older, inSource: id)
        #expect(try store.needsRescanForMaximums(id))
        // Apple Photos: a photo still to read does not count; one read before 1.5.0 does.
        let photos = try store.importSource(ApplePhotosSource(assets: [PhotoAsset(id: "P", kind: .photo, creationDate: nil, modificationDate: nil,
            latitude: nil, longitude: nil, width: 1, height: 1, duration: nil, isFavorite: false, flags: [])])).sourceId
        #expect(try !store.needsRescanForMaximums(photos))
        var read = try store.items(inSource: photos)
        read[0] = ApplePhotosHeader.merge(header: MediaItem(sourceItemId: "P", kind: .photo), into: read[0])
        try store.replaceItems(read, inSource: photos)
        #expect(try store.needsRescanForMaximums(photos))
    }
}
