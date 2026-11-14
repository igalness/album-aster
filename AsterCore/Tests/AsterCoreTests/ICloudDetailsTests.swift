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
