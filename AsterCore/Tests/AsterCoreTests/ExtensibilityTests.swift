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

    // MARK: aperture dimension (M32-04: the 1.0.0 one, one decimal by count, is gone)

    @Test func apertureThirdsGroupTheFixture() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
        let groups = try Statistics(store: store).groupedCounts(.apertureThirdAllCameras)
        #expect(counts(groups) == [
            "2.8": 3, "4": 1, "1.4": 1, "2": 1, "1.6": 1,
            "2.2": 1, "3.2": 1, "1.8": 1, "unknown": 1,
        ])
        // In f-stop order, unknown last.
        #expect(groups.map(\.key) == ["1.4", "1.6", "1.8", "2", "2.2", "2.8", "3.2", "4", "unknown"])
        #expect(groups.last?.isUnknown == true)
    }

    // MARK: stub second source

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
                #expect(Int(one) == SampleSourceTests.photos, "\(dimension.id)")
            }
            #expect(all == fixture + one, "\(dimension.id)")
        }
    }

    @Test func sampleSourceItemsLandInExistingGroups() throws {
        let (store, _, sample) = try storeWithFixtureAndSample()
        let groups = counts(try Statistics(store: store).groupedCounts(.rawMake, filters: FilterSet(sourceIds: [sample])))
        #expect(groups.values.reduce(0, +) == SampleSourceTests.photos)
        #expect(groups.keys.filter { $0 != Dimension.rawMake.unknownKey }.allSatisfy { !$0.isEmpty })
    }
}
