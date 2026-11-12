import Foundation
import Testing
@testable import AsterCore

private struct Stop: Error {}

@Suite struct ImportProgressTests {
    private func items(_ count: Int, prefix: String = "i") -> [MediaItem] {
        (0..<count).map { MediaItem(sourceItemId: "\(prefix)\($0)", kind: $0 % 10 == 0 ? .video : .photo) }
    }

    @Test func lightroomReportsItsTotalBeforeTheFirstItem() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        var reports: [ImportProgress] = []
        let store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)) { reports.append($0) }
        #expect(reports.first == ImportProgress(itemsRead: 0, expectedTotal: 12))
        #expect(reports.last == ImportProgress(itemsRead: 12, expectedTotal: 12))
    }

    @Test func progressComesInBatchesAndAtTheEnd() throws {
        var reads: [Int] = []
        let store = try MediaStore.inMemory()
        try store.importSource(ListSource(location: "l", items: items(2_500))) { reads.append($0.itemsRead) }
        #expect(reads == [1_000, 2_000, 2_500])
    }

    @Test func throwingFromProgressCancelsAndKeepsTheEarlierImport() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(ListSource(location: "l", items: items(3, prefix: "old")))
        #expect(throws: Stop.self) {
            try store.importSource(ListSource(location: "l", items: items(2_500))) { progress in
                if progress.itemsRead >= 1_000 { throw Stop() }
            }
        }
        #expect(try store.itemCount() == 3)
    }

    @Test func countsItemsPerSourceAndKind() throws {
        let store = try MediaStore.inMemory()
        let a = try store.importSource(ListSource(location: "a", items: items(20))).sourceId
        let b = try store.importSource(ListSource(location: "b", items: items(5))).sourceId
        #expect(try store.itemCount(inSource: a, kind: .photo) == 18)
        #expect(try store.itemCount(inSource: a, kind: .video) == 2)
        #expect(try store.itemCount(inSource: b, kind: .photo) == 4)
    }

    @Test func removingASourceDeletesOnlyItsRecords() throws {
        let store = try MediaStore.inMemory()
        let a = try store.importSource(ListSource(location: "a", items: items(20))).sourceId
        try store.importSource(ListSource(location: "b", items: items(5)))
        try store.removeSource(a)
        #expect(try store.sources().map(\.location) == ["b"])
        #expect(try store.itemCount() == 5)
    }
}

@Suite struct ReplaceItemsTests {
    @Test func replacesMatchingItemsAndKeepsTheRest() throws {
        let store = try MediaStore.inMemory()
        let items = (0..<3).map { MediaItem(sourceItemId: "p\($0)", kind: .photo) }
        let id = try store.importSource(ListSource(location: "l", items: items)).sourceId
        var enriched = items[1]
        enriched.modelRaw = "iPhone 13"
        enriched.attributes["photos.header"] = .text("read")
        try store.replaceItems([enriched], inSource: id)
        let after = try store.items(inSource: id)
        #expect(after.count == 3)
        #expect(after.first { $0.sourceItemId == "p1" }?.modelRaw == "iPhone 13")
        #expect(after.first { $0.sourceItemId == "p1" }?.attributes["photos.header"] == .text("read"))
        #expect(after.first { $0.sourceItemId == "p0" }?.modelRaw == nil)
    }
}
