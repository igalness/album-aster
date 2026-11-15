import Foundation
import Testing
@testable import AsterCore

/// M11-02: the quick estimate of photos in iCloud only, and when it offers the
/// Photos library file in a sheet.
struct ICloudEstimateTests {
    private static let ids = (0..<1_000).map { "asset-\($0)" }

    /// Every id ending in 0–7 is in iCloud only, 8 is on this Mac, 9 cannot be read.
    private static func fakeHeaders(_ ids: [String]) -> [String: PhotoKitLibrary.HeaderResult] {
        Dictionary(uniqueKeysWithValues: ids.map { id in
            switch id.last! {
            case "8": (id, .header(MediaItem(sourceItemId: id, kind: .photo)))
            case "9": (id, .failed)
            default: (id, .notLocal)
            }
        })
    }

    @Test func spreadPicksEvenlyAcrossTheLibrary() {
        let sample = ICloudEstimate.spread(Self.ids, size: 4)
        #expect(sample == ["asset-0", "asset-250", "asset-500", "asset-750"])
        #expect(ICloudEstimate.spread(["a", "b"], size: 4) == ["a", "b"])
        #expect(ICloudEstimate.spread(Self.ids).count == ICloudEstimate.sampleSize)
    }

    @Test func estimateCountsTheSample() {
        // A spread over 1,000 ids with step 5 lands on ids ending in 0 and 5: all in iCloud.
        let estimate = ICloudEstimate.run(ids: Self.ids, readHeaders: Self.fakeHeaders)
        #expect(estimate.known == ICloudEstimate.sampleSize)
        #expect(estimate.notLocalShare == 1)

        let mixed = (0..<150).map { "asset-\($0)" }
        let small = ICloudEstimate.run(ids: mixed, readHeaders: Self.fakeHeaders)
        #expect(small.notLocal == 120 && small.local == 15 && small.failed == 15)
        #expect(abs(small.notLocalShare - 120.0 / 135.0) < 0.0001)
    }

    @Test func estimateStopsAtTheTimeLimit() {
        var batches = 0
        let estimate = ICloudEstimate.run(ids: Self.ids, readHeaders: { ids in
            batches += 1
            Thread.sleep(forTimeInterval: 0.03)
            return Self.fakeHeaders(ids)
        }, timeLimit: .milliseconds(50))
        #expect(batches >= 1 && batches < ICloudEstimate.sampleSize / ICloudEstimate.batchSize)
        #expect(estimate.known + estimate.failed == batches * ICloudEstimate.batchSize)
    }

    @Test func estimateStopsWhenAsked() {
        let estimate = ICloudEstimate.run(ids: Self.ids, readHeaders: Self.fakeHeaders, shouldStop: { true })
        #expect(estimate.known == 0)
    }

    @Test func nothingKnownIsNoShare() {
        #expect(ICloudEstimate(failed: 30).notLocalShare == 0)
    }

    // MARK: the sheet

    private static let mostlyICloud = ICloudEstimate(local: 15, notLocal: 185)

    @Test func showsWhenMostOriginalsAreInICloud() {
        #expect(ICloudSheet.shows(estimate: Self.mostlyICloud, readsDatabase: true, isLinked: false, declined: false))
    }

    @Test func thresholdIsOneInFive() {
        #expect(ICloudSheet.shows(estimate: ICloudEstimate(local: 160, notLocal: 40), readsDatabase: true, isLinked: false, declined: false))
        #expect(!ICloudSheet.shows(estimate: ICloudEstimate(local: 161, notLocal: 39), readsDatabase: true, isLinked: false, declined: false))
    }

    @Test func neverWhenEverythingIsLocal() {
        #expect(!ICloudSheet.shows(estimate: ICloudEstimate(local: 200), readsDatabase: true, isLinked: false, declined: false))
    }

    @Test func neverWhenLinkedDeclinedOrTheDatabaseIsOff() {
        #expect(!ICloudSheet.shows(estimate: Self.mostlyICloud, readsDatabase: true, isLinked: true, declined: false))
        #expect(!ICloudSheet.shows(estimate: Self.mostlyICloud, readsDatabase: true, isLinked: false, declined: true))
        #expect(!ICloudSheet.shows(estimate: Self.mostlyICloud, readsDatabase: false, isLinked: false, declined: false))
    }

    @Test func neverWithoutAnEstimateOrOnTooFewPhotos() {
        #expect(!ICloudSheet.shows(estimate: nil, readsDatabase: true, isLinked: false, declined: false))
        #expect(!ICloudSheet.shows(estimate: ICloudEstimate(local: 2, notLocal: 17, failed: 50), readsDatabase: true, isLinked: false, declined: false))
        #expect(ICloudSheet.shows(estimate: ICloudEstimate(local: 2, notLocal: 18), readsDatabase: true, isLinked: false, declined: false))
    }

    @Test func estimatesOnlyAfterAFirstScanThatCouldShowTheSheet() {
        #expect(ICloudSheet.worthEstimating(isFirstScan: true, readsDatabase: true, isLinked: false, declined: false))
        #expect(!ICloudSheet.worthEstimating(isFirstScan: false, readsDatabase: true, isLinked: false, declined: false))
        #expect(!ICloudSheet.worthEstimating(isFirstScan: true, readsDatabase: false, isLinked: false, declined: false))
        #expect(!ICloudSheet.worthEstimating(isFirstScan: true, readsDatabase: true, isLinked: true, declined: false))
        #expect(!ICloudSheet.worthEstimating(isFirstScan: true, readsDatabase: true, isLinked: false, declined: true))
    }
}
