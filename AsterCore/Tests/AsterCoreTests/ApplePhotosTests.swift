import Foundation
import Testing
@testable import AsterCore

@Suite struct ApplePhotosMappingTests {
    private let modified = Date(timeIntervalSince1970: 1_700_000_000)

    private func asset(_ id: String = "A1", kind: MediaKind = .photo, flags: Set<PhotoAsset.Flag> = []) -> PhotoAsset {
        PhotoAsset(
            id: id, kind: kind, creationDate: Date(timeIntervalSince1970: 1_600_000_000), modificationDate: modified,
            latitude: 41.8383, longitude: 23.4885, width: 4032, height: 3024, duration: kind == .video ? 12.5 : nil,
            isFavorite: true, flags: flags
        )
    }

    @Test func passOneHasDateLocationKindAndFlags() {
        let item = asset(flags: [.livePhoto, .portrait]).passOneItem(cached: nil)
        #expect(item.sourceItemId == "A1")
        #expect(item.kind == .photo)
        #expect(item.captureDate?.hasPrefix("2020-09-") == true)
        #expect(item.countryName == "Bulgaria")
        #expect(item.width == 4032 && item.height == 3024)
        #expect(item.rating == 5)
        #expect(item.attributes["photos.livePhoto"] == .int(1))
        #expect(item.attributes["photos.portrait"] == .int(1))
        #expect(item.attributes["photos.header"] == nil)
        #expect(item.makeRaw == nil)
    }

    @Test func screenshotsAreTheirOwnKind() {
        #expect(asset(flags: [.screenshot]).passOneItem(cached: nil).kind == .screenshot)
        #expect(asset(kind: .video).passOneItem(cached: nil).duration == 12.5)
    }

    @Test func anUnchangedPhotoKeepsItsHeaderFromTheCache() {
        var cached = asset().passOneItem(cached: nil)
        cached = ApplePhotosHeader.merge(header: headerItem(), into: cached)
        #expect(cached.attributes["photos.header"] == .text("read"))
        let again = asset().passOneItem(cached: cached)
        #expect(again.modelRaw == "iPhone 13")
        #expect(again.lens == "iPhone 13 back dual wide camera 5.1mm f/1.6")
        #expect(again.attributes["photos.header"] == .text("read"))
    }

    @Test func aChangedPhotoNeedsItsHeaderAgain() {
        let cached = ApplePhotosHeader.merge(header: headerItem(), into: asset().passOneItem(cached: nil))
        var changed = asset()
        changed.modificationDate = modified.addingTimeInterval(60)
        let again = changed.passOneItem(cached: cached)
        #expect(again.modelRaw == nil)
        #expect(again.attributes["photos.header"] == nil)
    }

    @Test func headerFillsCameraLensFocalAndTheCameraLocalTime() {
        let merged = ApplePhotosHeader.merge(header: headerItem(), into: asset().passOneItem(cached: nil))
        #expect(merged.makeRaw == "Apple" && merged.modelRaw == "iPhone 13")
        #expect(merged.focalLength == 5.1 && merged.focalLength35 == 26)
        #expect(merged.captureDate == "2020-09-13T15:26:40")
        #expect(merged.countryName == "Bulgaria")
        #expect(merged.attributes["photos.livePhoto"] == nil)
    }

    @Test func notLocalIsRecordedSoItCanBeCountedAndRetried() {
        let item = ApplePhotosHeader.markNotLocal(asset().passOneItem(cached: nil))
        #expect(item.attributes["photos.header"] == .text("notLocal"))
        #expect(ApplePhotosHeader.needsHeader(item))
        #expect(!ApplePhotosHeader.needsHeader(ApplePhotosHeader.merge(header: headerItem(), into: item)))
        #expect(!ApplePhotosHeader.needsHeader(asset(kind: .video).passOneItem(cached: nil)))
    }

    @Test func sourceEmitsEveryAsset() throws {
        let store = try MediaStore.inMemory()
        let source = ApplePhotosSource(assets: [asset("A1"), asset("A2", kind: .video), asset("A3", flags: [.screenshot])])
        let result = try store.importSource(source)
        #expect(result.itemCount == 3)
        #expect(try store.itemCount(inSource: result.sourceId, kind: .photo) == 1)
        #expect(ApplePhotosSource.kind == "applePhotos")
    }

    private func headerItem() -> MediaItem {
        var header = MediaItem(sourceItemId: "A1", kind: .photo)
        header.makeRaw = "Apple"
        header.modelRaw = "iPhone 13"
        header.lens = "iPhone 13 back dual wide camera 5.1mm f/1.6"
        header.focalLength = 5.1
        header.focalLength35 = 26
        header.aperture = 1.6
        header.iso = 50
        header.captureDate = "2020-09-13T15:26:40"
        return header
    }
}

@Suite struct ApplePhotosHeaderPassTests {
    private func assets(_ count: Int) -> [PhotoAsset] {
        (0..<count).map {
            PhotoAsset(id: "P\($0)", kind: .photo, creationDate: Date(timeIntervalSince1970: 1_600_000_000), modificationDate: nil,
                       latitude: nil, longitude: nil, width: 10, height: 10, duration: nil, isFavorite: false, flags: [])
        }
    }

    private func fakeReader(notLocal: Set<String>) -> ([String]) -> [String: PhotoKitLibrary.HeaderResult] {
        { ids in
            Dictionary(uniqueKeysWithValues: ids.map { id in
                if notLocal.contains(id) { return (id, .notLocal) }
                var header = MediaItem(sourceItemId: id, kind: .photo)
                header.modelRaw = "iPhone 13"
                return (id, .header(header))
            })
        }
    }

    @Test func readsEveryPhotoAndCountsTheOnesInICloud() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ApplePhotosSource(assets: assets(450))).sourceId
        let result = try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: fakeReader(notLocal: ["P7", "P300"]))
        #expect(result.done == 450 && result.notLocal == 2)
        let items = try store.items(inSource: id)
        #expect(items.filter { $0.modelRaw == "iPhone 13" }.count == 448)
        #expect(try ApplePhotosHeaderPass.remaining(store: store, sourceId: id) == (2, 2))
        let coverage = try ApplePhotosHeaderPass.coverage(store: store, sourceId: id)
        #expect(coverage.read == 448 && coverage.notLocal == 2 && coverage.pending == 0 && coverage.photos == 450)
    }

    @Test func pausingAndRunningAgainResumesWhereItStopped() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ApplePhotosSource(assets: assets(500))).sourceId
        var batches = 0
        let first = try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: fakeReader(notLocal: []),
                                                  shouldStop: { batches >= 2 }, progress: { _ in batches += 1 })
        // The first report is the starting count; one batch ran before the stop.
        #expect(first.done == 200)
        let second = try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: fakeReader(notLocal: []))
        #expect(second.total == 300 && second.done == 300)
        #expect(try ApplePhotosHeaderPass.remaining(store: store, sourceId: id).pending == 0)
    }

    @Test func aRescanKeepsHeadersOfUnchangedPhotos() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ApplePhotosSource(assets: assets(10))).sourceId
        try ApplePhotosHeaderPass.run(store: store, sourceId: id, readHeaders: fakeReader(notLocal: []))
        let previous = try ApplePhotosSource.previousItems(in: store)
        try store.importSource(ApplePhotosSource(assets: assets(12), previous: previous))
        #expect(try ApplePhotosHeaderPass.remaining(store: store, sourceId: id).pending == 2)
    }
}
