import Testing
@testable import AsterCore

/// M6-01: the built-in sample library is the same invented library on every run.
@Suite struct SampleSourceTests {
    static let photos = 1_950

    private func imported() throws -> (MediaStore, Int64) {
        let store = try MediaStore.inMemory()
        return (store, try store.importSource(SampleSource()).sourceId)
    }

    private func counts(_ store: MediaStore, _ sourceId: Int64, _ id: String) throws -> [String: Int] {
        let statistic = Statistic.standard.first { $0.id == id }!
        let groups = try Statistics(store: store).groupedCounts(
            statistic.dimension(lens: nil), measure: statistic.measure, filters: FilterSet(sourceIds: [sourceId])
        )
        return Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
    }

    @Test func itemsAreTheSameOnEveryRun() {
        #expect(SampleSource.items() == SampleSource.items())
    }

    @Test func aboutTwoThousandItemsWithUniqueIds() throws {
        let (store, id) = try imported()
        var items: [MediaItem] = []
        let count = try SampleSource().scan { items.append($0) }
        #expect(count == 2_000)
        #expect(Set(items.map(\.sourceItemId)).count == 2_000)
        #expect(try store.itemCount(inSource: id, kind: .photo) == Self.photos)
        #expect(try store.itemCount(inSource: id, kind: .video) == 50)
    }

    @Test func reportsItsTotalBeforeTheFirstItem() throws {
        var total: Int?
        var firstItemSawTotal = false
        _ = try SampleSource().scan(expectedTotal: { total = $0 }) { _ in
            if total != nil { firstItemSawTotal = true }
        }
        #expect(total == 2_000)
        #expect(firstItemSawTotal)
    }

    @Test func brands() throws {
        let (store, id) = try imported()
        #expect(try counts(store, id, "brands") == ["Apple": 700, "Fujifilm": 650, "Sony": 390, "Canon": 140, Dimension.brand.unknownKey: 70])
    }

    @Test func years() throws {
        let (store, id) = try imported()
        #expect(try counts(store, id, "years") == [
            "2016": 137, "2017": 157, "2018": 137, "2019": 187, "2020": 107,
            "2021": 167, "2022": 277, "2023": 277, "2024": 277, "2025": 227,
        ])
    }

    @Test func countries() throws {
        let (store, id) = try imported()
        #expect(try counts(store, id, "countries") == [
            "Portugal": 1_140, "Japan": 97, "Italy": 85, "United States of America": 74, "Norway": 69,
            "Spain": 67, "Greece": 64, "France": 46, "Iceland": 35, "Germany": 29, "Morocco": 26,
            "Netherlands": 26, "United Kingdom": 12, "unknown": 180,
        ])
    }

    @Test func onePhoneWithThreeCameras() throws {
        let (store, id) = try imported()
        #expect(try counts(store, id, "phoneCameras") == ["backMain": 502, "backUltraWide": 105, "front": 93])
    }

    @Test func aKitZoomAndTwoPrimes() throws {
        let (store, id) = try imported()
        let lenses = try counts(store, id, "lenses")
        #expect(lenses["XF18-55mmF2.8-4 R LM OIS"] == 365)
        #expect(lenses["XF23mmF2 R WR"] == 204)
        #expect(lenses["XF50mmF2 R WR"] == 81)
    }

    @Test func everyStatisticHasData() throws {
        let (store, id) = try imported()
        for statistic in Statistic.standard {
            let known = try counts(store, id, statistic.id).filter { $0.key != statistic.dimension(lens: nil).unknownKey }
            #expect(known.count >= 3, "\(statistic.id)")
        }
    }

    @Test func needsNoFilesAndIsNotAPath() {
        #expect(SampleSource().location == "sample")
        #expect(SampleSource.kind == "sample")
    }
}

/// M6-02: the sample stays apart from the user's own sources.
@Suite struct SampleKeptApartTests {
    private func store(withSample: Bool) throws -> (MediaStore, lightroom: Int64) {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let lightroom = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        if withSample { try store.importSource(SampleSource()) }
        return (store, lightroom)
    }

    @Test func allSourcesIgnoresTheSample() throws {
        let (with, _) = try store(withSample: true)
        let (without, _) = try store(withSample: false)
        for statistic in Statistic.standard {
            let dimension = statistic.dimension(lens: nil)
            let a = try Statistics(store: with).groupedCounts(dimension, filters: FilterSet.allSources(in: with))
            let b = try Statistics(store: without).groupedCounts(dimension, filters: FilterSet.allSources(in: without))
            #expect(a == b, "\(statistic.id)")
        }
    }

    @Test func allSourcesHasNoSourceWhenOnlyTheSampleIsThere() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(SampleSource())
        #expect(try FilterSet.allSources(in: store).sourceIds == [])
        #expect(try Statistics(store: store).groupedCounts(.brand, filters: FilterSet.allSources(in: store)).isEmpty)
    }

    @Test func sampleBrandsDoNotTakePartInBrandColoursWhenRealSourcesExist() throws {
        let (with, _) = try store(withSample: true)
        let (without, _) = try store(withSample: false)
        #expect(try Statistics(store: with).brandOrder() == Statistics(store: without).brandOrder())
    }

    @Test func sampleAloneHasItsOwnBrandOrder() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(SampleSource())
        #expect(try Statistics(store: store).brandOrder() == ["Apple", "Fujifilm", "Sony", "Canon"])
    }
}
