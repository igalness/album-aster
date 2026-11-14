import Testing
@testable import AsterCore

/// M9-02: when adding iCloud details becomes Apple Photos' main step.
struct ICloudStepTests {
    typealias Coverage = ApplePhotosHeaderPass.Coverage

    @Test func lowCoverageWithICloudPhotosNeedsTheStep() {
        let coverage = Coverage(read: 400, notLocal: 3_600)
        #expect(coverage.needsICloudStep)
        #expect(coverage.detailsPercent == 10)
    }

    @Test func halfOrMoreWithDetailsDoesNot() {
        #expect(!Coverage(read: 500, notLocal: 500).needsICloudStep)
        #expect(!Coverage(read: 200, notLocal: 100, fromLibrary: 300).needsICloudStep)
    }

    @Test func lowCoverageWithoutICloudPhotosDoesNot() {
        // Still being read, or unreadable files: the Photos library file would not help.
        #expect(!Coverage(read: 10, pending: 990).needsICloudStep)
        #expect(!Coverage(read: 10, failed: 990).needsICloudStep)
    }

    @Test func percentRoundsDown() {
        #expect(Coverage(read: 996, notLocal: 4).detailsPercent == 99)
        #expect(Coverage().detailsPercent == 100)
    }
}

/// M10-03: "Add iCloud details" is offered only when linking the Photos
/// library file could still add camera details, so it is never a dead end.
struct ICloudOfferTests {
    typealias Coverage = ApplePhotosHeaderPass.Coverage

    @Test func offeredWhenPhotosAreInICloudAndNothingIsLinked() {
        #expect(Coverage(read: 2_743, notLocal: 33_893).offersICloudDetails(isLinked: false, isReading: false))
        // Above the tile's 50% threshold too: the statistics screens still offer it.
        #expect(Coverage(read: 33_795, notLocal: 2_841).offersICloudDetails(isLinked: false, isReading: false))
    }

    @Test func notOfferedOnceTheFileIsLinked() {
        // The M9 screenshot's case: linked, and 2,841 photos the Photos database has no details for either.
        #expect(!Coverage(read: 2_743, notLocal: 2_841, fromLibrary: 31_052).offersICloudDetails(isLinked: true, isReading: false))
    }

    @Test func notOfferedWhileTheFileIsBeingRead() {
        #expect(!Coverage(read: 400, notLocal: 3_600).offersICloudDetails(isLinked: false, isReading: true))
    }

    @Test func notOfferedWhenNoPhotoIsInICloud() {
        // Still being read, or unreadable: the Photos library file would not help them.
        #expect(!Coverage(read: 100, pending: 900, failed: 20).offersICloudDetails(isLinked: false, isReading: false))
    }
}
