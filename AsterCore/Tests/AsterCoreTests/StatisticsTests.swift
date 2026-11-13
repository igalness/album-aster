import Foundation
import Testing
@testable import AsterCore

private func counts(_ groups: [GroupCount]) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
}

private func expectedCounts(_ name: String) -> [String: Int] {
    (Fixture.expected[name] as! [String: Any]).mapValues { $0 as! Int }
}

@Suite struct StatisticsTests {
    let store: MediaStore
    let sourceId: Int64

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        sourceId = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
    }

    // MARK: fixture equals expected.json

    @Test(arguments: [
        ("rawModel", "byRawModel"),
        ("rawMake", "byRawMake"),
        ("lens", "byLens"),
        ("year", "byYear"),
        ("country", "byCountry"),
    ])
    func fixtureCountsEqualExpected(dimensionId: String, expectedKey: String) throws {
        let dimension = try #require(DimensionRegistry.standard.dimension(dimensionId))
        let groups = try Statistics(store: store).groupedCounts(dimension)
        #expect(counts(groups) == expectedCounts(expectedKey))
    }

    // MARK: query behaviour

    @Test func countsPhotosOnlyByDefault() throws {
        let groups = try Statistics(store: store).groupedCounts(.rawModel)
        // The fixture video is an iPhone 13; the two iPhone 13 photos are all that count.
        #expect(counts(groups)["iPhone 13"] == 2)
        #expect(groups.map(\.value).reduce(0, +) == 11)
    }

    @Test func mediaKindFilterIncludesVideos() throws {
        let filters = FilterSet(mediaKinds: [.photo, .video])
        let groups = try Statistics(store: store).groupedCounts(.rawModel, filters: filters)
        #expect(counts(groups)["iPhone 13"] == 3)
    }

    @Test func sourceFilterLimitsToOneSource() throws {
        try store.importSource(ListSource(location: "other", items: [{
            var item = MediaItem(sourceItemId: "x", kind: .photo)
            item.modelRaw = "NIKON D610"
            return item
        }()]))
        let all = try Statistics(store: store).groupedCounts(.rawModel)
        let one = try Statistics(store: store).groupedCounts(.rawModel, filters: FilterSet(sourceIds: [sourceId]))
        #expect(counts(all)["NIKON D610"] == 4)
        #expect(counts(one)["NIKON D610"] == 3)
    }

    @Test func countOrderingIsByCountThenKeyWithUnknownLast() throws {
        let groups = try Statistics(store: store).groupedCounts(.rawModel)
        #expect(groups.map(\.key) == ["NIKON D610", "X-T5", "iPhone 13", "C740UZ", "NIKON D500", "X300,D565Z,C450Z", ""])
        #expect(groups.last?.isUnknown == true)
        #expect(groups.dropLast().allSatisfy { !$0.isUnknown })
    }

    @Test func yearsAreInKeyOrderWithUndatedLast() throws {
        let groups = try Statistics(store: store).groupedCounts(.year)
        #expect(groups.map(\.key) == ["2005", "2006", "2015", "2018", "2019", "2022", "2023", "2024", "undated"])
    }

    @Test func yearsOutsideTheValidRangeAreUndated() throws {
        let store = try MediaStore.inMemory()
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: Date())
        let dates = ["1974-12-31T23:59:59", "1975-01-01T00:00:00", "\(thisYear)-06-01T00:00:00",
                     "\(thisYear + 1)-01-01T00:00:00", "1970-01-01T00:00:00", "garbage", "0000-00-00T00:00:00"]
        try store.importSource(ListSource(location: "dates", items: dates.enumerated().map { index, date in
            var item = MediaItem(sourceItemId: "\(index)", kind: .photo)
            item.captureDate = date
            return item
        } + [MediaItem(sourceItemId: "none", kind: .photo)]))
        let groups = counts(try Statistics(store: store).groupedCounts(.year))
        #expect(groups == ["1975": 1, "\(thisYear)": 1, "undated": 6])
    }

    @Test func emptyFiltersGiveNoGroups() throws {
        #expect(try Statistics(store: store).groupedCounts(.lens, filters: FilterSet(mediaKinds: [])).isEmpty)
        #expect(try Statistics(store: store).groupedCounts(.lens, filters: FilterSet(sourceIds: [])).isEmpty)
    }

    @Test func emptyStoreGivesNoGroups() throws {
        #expect(try Statistics(store: MediaStore.inMemory()).groupedCounts(.lens).isEmpty)
    }

    // MARK: registry

    @Test func standardRegistryHasTheM1Dimensions() {
        let ids = DimensionRegistry.standard.dimensions.map(\.id)
        for id in ["rawModel", "rawMake", "lens", "year", "country"] {
            #expect(ids.contains(id))
        }
        #expect(Set(ids).count == ids.count, "ids are unique")
        #expect(DimensionRegistry.standard.measure("itemCount") != nil)
    }

    @Test func registeringADimensionMakesItQueryable() throws {
        var registry = DimensionRegistry.standard
        registry.register(Dimension(
            id: "fileFormat", name: "File format", keyExpression: "m.file_format",
            unknownKey: "unknown", ordering: .countDescending
        ))
        let dimension = try #require(registry.dimension("fileFormat"))
        #expect(counts(try Statistics(store: store).groupedCounts(dimension)) == ["JPG": 11])
    }

    @Test func registeringAnExistingIdReplacesIt() {
        var registry = DimensionRegistry()
        registry.register(Dimension(id: "d", name: "One", keyExpression: "1", unknownKey: "", ordering: .keyAscending))
        registry.register(Dimension(id: "d", name: "Two", keyExpression: "2", unknownKey: "", ordering: .keyAscending))
        #expect(registry.dimensions.map(\.name) == ["Two"])
    }

    @Test func measureIsPluggable() throws {
        var registry = DimensionRegistry.standard
        registry.register(Measure(id: "totalBytes", name: "Storage used", aggregate: "SUM(m.file_size)"))
        let measure = try #require(registry.measure("totalBytes"))
        let groups = try Statistics(store: store).groupedCounts(.rawMake, measure: measure)
        #expect(counts(groups)["Apple"] == 2 * 1_234_567)
    }
}

/// M5-04: with no lens picked, Focal lengths charts 35mm-equivalent values,
/// so phone and full-frame millimetres share one scale.
struct FocalLengthEquivalentTests {
    private func item(_ id: String, make: String, model: String, focal: Double, file35: Double?, lens: String) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: .photo)
        item.makeRaw = make
        item.modelRaw = model
        item.focalLength = focal
        item.focalLength35 = file35
        item.lens = lens
        return item
    }

    @Test func allLensesGroupsBy35mmEquivalent() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(ListSource(location: "mixed", items: [
            item("phone", make: "Apple", model: "iPhone 13", focal: 5.1, file35: 26, lens: "iPhone 13 back dual wide camera 5.1mm f/1.6"),
            item("ff", make: "NIKON CORPORATION", model: "NIKON D610", focal: 26, file35: nil, lens: "24-70mm"),
            item("apsc", make: "FUJIFILM", model: "X-T5", focal: 23, file35: 35, lens: "XF23mm"),
            item("none", make: "Digital", model: "Digital Cam", focal: 6.2, file35: nil, lens: "Unknown"),
        ]))
        let statistic = try #require(Statistic.standard.first { $0.id == "focalLengths" })
        #expect(statistic.dimension(lens: nil).id == Dimension.focalLength35.id)
        #expect(statistic.dimension(lens: "24-70mm").id == Dimension.focalLength.id)
        let all = counts(try Statistics(store: store).groupedCounts(statistic.dimension(lens: nil)))
        #expect(all == ["26": 2, "35": 1, "unknown": 1])
        var oneLens = FilterSet()
        oneLens.lens = "24-70mm"
        let asShot = counts(try Statistics(store: store).groupedCounts(statistic.dimension(lens: "24-70mm"), filters: oneLens))
        #expect(asShot == ["26": 1])
        #expect(statistic.label(for: "26") == "26 mm")
    }

    @Test func otherStatisticsKeepTheirDimension() throws {
        let brands = try #require(Statistic.standard.first { $0.id == "brands" })
        #expect(brands.dimension(lens: nil).id == brands.dimension.id)
    }
}
