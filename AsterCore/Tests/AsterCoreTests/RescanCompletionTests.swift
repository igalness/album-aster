import Testing
@testable import AsterCore

/// M23-02: a rescan started from a tile's Rescan button opens its statistics when it
/// completes, if no statistics screen was opened meanwhile. The other conditions are
/// `FirstScanCompletion.opensStatistics`, unchanged.
struct RescanCompletionTests {
    @Test func aRescanStartedFromATileCompletesWhenItEnds() {
        var completion = RescanCompletion()
        completion.startedFromTile("lightroom")
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == "lightroom")
        // Only once.
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == nil)
    }

    @Test func aRescanNotStartedFromATileNeverCompletes() {
        // Command-R on the statistics screen, or any other scan: nothing was started from a tile.
        var completion = RescanCompletion()
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == nil)
        #expect(completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func openingAnyStatisticsScreenMeanwhileCancelsIt() {
        var completion = RescanCompletion()
        completion.startedFromTile("folder.1")
        completion.startedFromTile("applePhotos")
        completion.statisticsOpened()
        // Even if the grid shows again when it ends.
        #expect(completion.scanEnded("folder.1", succeeded: true, hasLaterPasses: false) == nil)
        #expect(completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func statisticsOpenedBeforePressingRescanDoNotCount() {
        var completion = RescanCompletion()
        completion.statisticsOpened()
        completion.startedFromTile("lightroom")
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == "lightroom")
    }

    @Test func aFailedOrCancelledRescanNeverCompletes() {
        var completion = RescanCompletion()
        completion.startedFromTile("lightroom")
        #expect(completion.scanEnded("lightroom", succeeded: false, hasLaterPasses: false) == nil)
        completion.startedFromTile("folder.1")
        completion.cancelled("folder.1")
        #expect(completion.scanEnded("folder.1", succeeded: true, hasLaterPasses: false) == nil)
        completion.startedFromTile("applePhotos")
        #expect(completion.scanEnded("applePhotos", succeeded: false, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func applePhotosCompletesWhenItsLaterPassesSettleNormally() {
        var completion = RescanCompletion()
        completion.startedFromTile("applePhotos")
        #expect(completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == "applePhotos")
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func applePhotosOpenedMeanwhileOrPausedDropsIt() {
        var completion = RescanCompletion()
        completion.startedFromTile("applePhotos")
        _ = completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true)
        completion.statisticsOpened()
        #expect(completion.settled("applePhotos", normal: true) == nil)

        completion.startedFromTile("applePhotos")
        _ = completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true)
        #expect(completion.settled("applePhotos", normal: false) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)

        completion.startedFromTile("applePhotos")
        _ = completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true)
        completion.cancelled("applePhotos")
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func passesThatRunOnTheirOwnReportNothing() {
        // Pass two resumed at launch, or iCloud details read after linking the file.
        var completion = RescanCompletion()
        #expect(completion.settled("applePhotos", normal: true) == nil)
        // A tile rescan of another source does not make Apple Photos' passes report.
        completion.startedFromTile("lightroom")
        #expect(completion.settled("applePhotos", normal: true) == nil)
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == "lightroom")
    }

    @Test func forgetDropsEverything() {
        var completion = RescanCompletion()
        completion.startedFromTile("lightroom")
        completion.startedFromTile("applePhotos")
        _ = completion.scanEnded("applePhotos", succeeded: true, hasLaterPasses: true)
        completion.forget("lightroom")
        #expect(completion.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == nil)
        completion.forget()
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    /// A first scan's rule is untouched: the first scan completion knows nothing of tiles.
    @Test func aFirstScanStillCompletesByItsOwnRule() {
        var first = FirstScanCompletion()
        var rescan = RescanCompletion()
        rescan.statisticsOpened()
        #expect(first.scanEnded("lightroom", wasFirst: true, sourceExists: true, hasLaterPasses: false) == "lightroom")
        #expect(rescan.scanEnded("lightroom", succeeded: true, hasLaterPasses: false) == nil)
    }
}
