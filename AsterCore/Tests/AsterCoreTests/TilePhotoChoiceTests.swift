import Foundation
import Testing
@testable import AsterCore

/// M15-02: which photos a source's tile shows.
@Suite struct TilePhotoChoiceTests {
    /// A seeded generator, so a test sees the same "random" picks every run.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func photo(_ id: String, _ date: String?, marked: Bool = false) -> TilePhotoCandidate {
        TilePhotoCandidate(sourceItemId: id, captureDate: date, isMarked: marked)
    }

    /// Nine photos a month apart: 01 to 09.
    private var nine: [TilePhotoCandidate] {
        (1...9).map { photo(String(format: "%02d", $0), String(format: "2020-%02d-15T10:00:00", $0)) }
    }

    @Test func threeGroupsOfEqualSizeByDate() {
        var random = Seeded(state: 1)
        // Shuffled on the way in: the order the store gives must not matter.
        let groups = TilePhotoChoice.choose(from: nine.reversed(), perGroup: 9, using: &random)
        #expect(groups.count == 3)
        #expect(Set(groups[0].map(\.sourceItemId)) == ["01", "02", "03"])
        #expect(Set(groups[1].map(\.sourceItemId)) == ["04", "05", "06"])
        #expect(Set(groups[2].map(\.sourceItemId)) == ["07", "08", "09"])
    }

    @Test func groupsDifferBySizeAtMostOne() {
        var random = Seeded(state: 2)
        for count in 2...20 {
            let photos = (0..<count).map { photo("\($0)", String(format: "2020-01-%02dT10:00:00", $0 + 1)) }
            let sizes = TilePhotoChoice.choose(from: photos, perGroup: 100, using: &random).map(\.count)
            #expect(sizes.reduce(0, +) == count)
            #expect(sizes.count == min(3, count))
            #expect((sizes.max() ?? 0) - (sizes.min() ?? 0) <= 1)
        }
    }

    @Test func aMarkedPhotoComesFirstInItsGroup() {
        var photos = nine
        photos[4] = photo("05", "2020-05-15T10:00:00", marked: true)
        for seed in 0..<20 {
            var random = Seeded(state: UInt64(seed))
            let groups = TilePhotoChoice.choose(from: photos, perGroup: 3, using: &random)
            #expect(groups[1].first?.sourceItemId == "05")
        }
    }

    @Test func markedPhotosBeforeTheRestThenRandom() {
        let photos = (1...9).map { photo("\($0)", "2021-01-0\($0)T10:00:00", marked: [1, 2, 8].contains($0)) }
        var random = Seeded(state: 3)
        let groups = TilePhotoChoice.choose(from: photos, perGroup: 3, using: &random)
        #expect(Set(groups[0].prefix(2).map(\.sourceItemId)) == ["1", "2"])
        #expect(groups[2].first?.sourceItemId == "8")
        // Without a marked photo the group is in random order: some seed picks something other than the oldest.
        let firsts = Set((0..<20).map { seed -> String in
            var random = Seeded(state: UInt64(seed))
            return TilePhotoChoice.choose(from: photos, perGroup: 3, using: &random)[1].first!.sourceItemId
        })
        #expect(firsts.count > 1)
        #expect(firsts.isSubset(of: ["4", "5", "6"]))
    }

    @Test func severalCandidatesPerGroup() {
        var random = Seeded(state: 4)
        let photos = (1...30).map { photo("\($0)", String(format: "2022-01-%02dT10:00:00", $0)) }
        let groups = TilePhotoChoice.choose(from: photos, perGroup: 4, using: &random)
        #expect(groups.map(\.count) == [4, 4, 4])
        #expect(Set(groups.flatMap { $0 }.map(\.sourceItemId)).count == 12)
    }

    @Test func noDatedPhotosPicksFromAll() {
        var random = Seeded(state: 5)
        let photos = (1...6).map { photo("\($0)", nil) }
        let groups = TilePhotoChoice.choose(from: photos, perGroup: 6, using: &random)
        #expect(groups.count == 3)
        #expect(Set(groups.flatMap { $0 }.map(\.sourceItemId)) == Set((1...6).map(String.init)))
    }

    @Test func undatedPhotosAreLeftOutWhenTwoOrMoreAreDated() {
        var random = Seeded(state: 6)
        let photos = nine + (1...20).map { photo("u\($0)", nil) } + [photo("bad", "0000-00-00T00:00:00")]
        let chosen = TilePhotoChoice.choose(from: photos, perGroup: 9, using: &random).flatMap { $0 }
        #expect(chosen.allSatisfy { !$0.sourceItemId.hasPrefix("u") && $0.sourceItemId != "bad" })
    }

    @Test func fewerThanTwoUsablePhotosMeansNoStack() {
        var random = Seeded(state: 7)
        #expect(TilePhotoChoice.choose(from: [], perGroup: 3, using: &random).isEmpty)
        #expect(TilePhotoChoice.choose(from: [photo("1", "2020-01-01T00:00:00")], perGroup: 3, using: &random).isEmpty)
        let two = TilePhotoChoice.choose(from: [photo("1", "2020-01-01T00:00:00"), photo("2", nil)], perGroup: 3, using: &random)
        #expect(two.count == 2)
    }

    @Test func sameDayPhotosSortByTheirTime() {
        var random = Seeded(state: 8)
        let photos = (0..<6).map { photo("\($0)", String(format: "2020-06-01T%02d:00:00", $0)) }
        let groups = TilePhotoChoice.choose(from: photos.shuffled(using: &random), perGroup: 2, using: &random)
        #expect(Set(groups[0].map(\.sourceItemId)) == ["0", "1"])
        #expect(Set(groups[2].map(\.sourceItemId)) == ["4", "5"])
    }
}

/// M15-02: what the store offers as a tile photo.
@Suite struct TilePhotoCandidatesTests {
    struct Listed: LibrarySource {
        static let kind = "test-list"
        var displayName = "Listed"
        var location = "listed"
        let items: [MediaItem]
        func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
            for item in items { try emit(item) }
            return items.count
        }
    }

    private func item(_ id: String, kind: MediaKind = .photo, date: String? = "2020-01-01T10:00:00", rating: Int? = nil,
                      flag: String? = nil, file: String? = nil, make: String? = "FUJIFILM",
                      attributes: [String: AttributeValue] = [:]) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: kind)
        item.captureDate = date
        item.rating = rating
        item.pickFlag = flag
        item.fileName = file
        item.fileFormat = file.map { ($0 as NSString).pathExtension.uppercased() }
        item.makeRaw = make
        item.attributes = attributes
        return item
    }

    private func candidates(_ items: [MediaItem]) throws -> [String: TilePhotoCandidate] {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(Listed(items: items)).sourceId
        return Dictionary(uniqueKeysWithValues: try store.tilePhotoCandidates(inSource: id).map { ($0.sourceItemId, $0) })
    }

    @Test func neverVideosScreenshotsRejectsOrScreenshotFiles() throws {
        let found = try candidates([
            item("photo"),
            item("video", kind: .video),
            item("screenshot", kind: .screenshot),
            item("rejected", flag: "reject"),
            item("named", file: "Screenshot 2024-03-01 at 10.00.00.png", make: nil),
            item("old-named", file: "Screen Shot 2019-03-01 at 10.00.00.png", make: nil),
            item("png-no-camera", file: "IMG_0001.PNG", make: nil),
            item("png-from-camera", file: "DSC_0001.png"),
            item("unflagged", flag: "unflagged"),
        ])
        #expect(Set(found.keys) == ["photo", "png-from-camera", "unflagged"])
    }

    @Test func markedIsFourOrFiveStarsOrAPick() throws {
        let found = try candidates([
            item("five", rating: 5), item("four", rating: 4), item("three", rating: 3),
            item("pick", flag: "pick"), item("none"),
        ])
        #expect(found["five"]?.isMarked == true)
        #expect(found["four"]?.isMarked == true)
        #expect(found["pick"]?.isMarked == true)
        #expect(found["three"]?.isMarked == false)
        #expect(found["none"]?.isMarked == false)
    }

    @Test func carriesTheDateAndTheFolderTwin() throws {
        let found = try candidates([
            item("a/DSC_1.NEF", date: "2019-03-02T08:00:00", attributes: ["folder.twin": .text("a/DSC_1.JPG")]),
            item("b", date: nil),
        ])
        #expect(found["a/DSC_1.NEF"]?.captureDate == "2019-03-02T08:00:00")
        #expect(found["a/DSC_1.NEF"]?.twin == "a/DSC_1.JPG")
        #expect(found["b"]?.captureDate == nil)
        #expect(found["b"]?.twin == nil)
    }

    @Test func onlyTheAskedSource() throws {
        let store = try MediaStore.inMemory()
        let one = try store.importSource(Listed(location: "one", items: [item("1"), item("2")])).sourceId
        _ = try store.importSource(Listed(location: "two", items: [item("3")]))
        #expect(Set(try store.tilePhotoCandidates(inSource: one).map(\.sourceItemId)) == ["1", "2"])
    }
}
