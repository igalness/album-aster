import Foundation
import Testing
@testable import AsterCore

/// M1-06: a new dimension and a new source land without edits to the
/// importer, the store schema or the existing dimensions.
@Suite struct ExtensibilityTests {
    private func counts(_ groups: [GroupCount]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
    }

    private func storeWithFixtureAndSample() throws -> (MediaStore, lightroom: Int64, sample: Int64) {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let lightroom = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
        let sample = try store.importSource(SampleSource())
        return (store, lightroom.sourceId, sample.sourceId)
    }

    // MARK: aperture dimension

    @Test func apertureIsRegistered() {
        #expect(DimensionRegistry.standard.dimension("aperture") == .aperture)
    }

    @Test func apertureGroupsTheFixture() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
        let groups = try Statistics(store: store).groupedCounts(.aperture)
        #expect(counts(groups) == [
            "f/2.8": 3, "f/4": 1, "f/1.4": 1, "f/2": 1, "f/1.6": 1,
            "f/2.2": 1, "f/3.1": 1, "f/1.8": 1, "unknown": 1,
        ])
        #expect(groups.first?.key == "f/2.8")
        #expect(groups.last?.isUnknown == true)
    }

    @Test func apertureRoundsToOneDecimal() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(ListSource(location: "f", items: [5.6, 5.66, 7.1, 22].enumerated().map { index, f in
            var item = MediaItem(sourceItemId: "\(index)", kind: .photo)
            item.aperture = f
            return item
        }))
        #expect(counts(try Statistics(store: store).groupedCounts(.aperture)) == ["f/5.6": 1, "f/5.7": 1, "f/7.1": 1, "f/22": 1])
    }

    // MARK: stub second source

    @Test func sampleSourceSuppliesTenItems() throws {
        var items: [MediaItem] = []
        let count = try SampleSource().scan { items.append($0) }
        #expect(count == 10)
        #expect(items.count == 10)
        #expect(Set(items.map(\.sourceItemId)).count == 10)
    }

    @Test func sampleSourceAppearsInEveryDimension() throws {
        let (store, lightroom, sample) = try storeWithFixtureAndSample()
        let statistics = Statistics(store: store)
        #expect(try store.sources().map(\.kind) == [LightroomSource.kind, SampleSource.kind])
        for dimension in DimensionRegistry.standard.dimensions {
            let all = try statistics.groupedCounts(dimension).map(\.value).reduce(0, +)
            let one = try statistics.groupedCounts(dimension, filters: FilterSet(sourceIds: [sample])).map(\.value).reduce(0, +)
            let fixture = try statistics.groupedCounts(dimension, filters: FilterSet(sourceIds: [lightroom])).map(\.value).reduce(0, +)
            // A dimension with an inclusion rule (phone cameras) covers only some items.
            if dimension.inclusion == nil {
                #expect(one == 10, "\(dimension.id)")
            }
            #expect(all == fixture + one, "\(dimension.id)")
        }
    }

    @Test func sampleSourceItemsLandInExistingGroups() throws {
        let (store, _, sample) = try storeWithFixtureAndSample()
        let groups = counts(try Statistics(store: store).groupedCounts(.rawMake, filters: FilterSet(sourceIds: [sample])))
        #expect(groups.values.reduce(0, +) == 10)
        #expect(groups.keys.allSatisfy { !$0.isEmpty })
    }
}
