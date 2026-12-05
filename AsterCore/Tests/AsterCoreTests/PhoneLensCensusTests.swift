import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M23-01: the one read-only count on the app's own store behind the iPhone 13 question:
/// for cameras whose clean name starts with "iPhone 13", the stored lens names and focal
/// lengths, the phone camera the rule gives each, and how many photos.
@Suite struct PhoneLensCensusTests {
    private func phone(_ id: String, model: String, lens: String?, focal: Double?, kind: MediaKind = .photo) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: kind)
        item.makeRaw = "Apple"
        item.modelRaw = model
        item.lens = lens
        item.focalLength = focal
        item.captureDate = "2022-05-01T10:00:00"
        item.fileName = "IMG_\(id).HEIC"
        return item
    }

    private let main = "iPhone 13 back dual wide camera 5.1mm f/1.6"
    private let ultraWide = "iPhone 13 back dual wide camera 1.54mm f/2.4"

    private func items() -> [MediaItem] {
        [
            phone("1", model: "iPhone 13", lens: main, focal: 5.1),
            phone("2", model: "iPhone 13", lens: main, focal: 5.1),
            phone("3", model: "iPhone 13", lens: ultraWide, focal: 1.54),
            phone("4", model: "iPhone 13 mini", lens: "iPhone 13 mini front camera 2.71mm f/2.2", focal: 2.71),
            phone("5", model: "iPhone 13", lens: nil, focal: 5.1),
            // Not an iPhone 13: left out.
            phone("6", model: "iPhone 12", lens: "iPhone 12 back dual wide camera 4.2mm f/1.6", focal: 4.2),
            // A video: left out, as every statistic counts photos.
            phone("7", model: "iPhone 13", lens: main, focal: 5.1, kind: .video),
        ]
    }

    @Test func countsEachLensNameAndFocalLengthOfTheCamerasNamed() throws {
        let store = try MediaStore.inMemory()
        _ = try store.importSource(ListSource(location: "/phones", items: items()))
        let census = try store.phoneLensCensus(cameraPrefix: "iPhone 13")
        #expect(census.map(\.photos).reduce(0, +) == 5)
        let mainRow = try #require(census.first { $0.lens == main })
        #expect(mainRow.camera == "iPhone 13")
        #expect(mainRow.focalLength == 5.1)
        #expect(mainRow.photos == 2)
        #expect(mainRow.phoneCamera == .backMain)
        #expect(mainRow.lensLabel == "iPhone 13 · main")
        let wide = try #require(census.first { $0.lens == ultraWide })
        #expect(wide.phoneCamera == .backUltraWide)
        #expect(wide.lensLabel == "iPhone 13 · ultra wide")
        #expect(census.first { $0.camera == "iPhone 13 mini" }?.phoneCamera == .front)
        let none = try #require(census.first { $0.lens == nil })
        #expect(none.phoneCamera == nil && none.lensLabel == nil && none.photos == 1)
        #expect(!census.contains { $0.camera.hasPrefix("iPhone 12") })
        // Largest first.
        #expect(census.map(\.photos) == census.map(\.photos).sorted(by: >))
    }

    /// The app's own store is opened read-only: nothing migrated, nothing written.
    @Test func aStoreOpensReadOnly() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let path = temp.url.appending(path: "library.sqlite").path
        do {
            let store = try MediaStore(path: path)
            _ = try store.importSource(ListSource(location: "/phones", items: items()))
        }
        let before = try Data(contentsOf: URL(filePath: path))
        let store = try MediaStore.readOnly(path: path)
        #expect(try store.phoneLensCensus(cameraPrefix: "iPhone 13").map(\.photos).reduce(0, +) == 5)
        #expect(throws: (any Error).self) { try store.removeSource(1) }
        #expect(try store.itemCount() == 7)
        #expect(try Data(contentsOf: URL(filePath: path)) == before)
    }
}
