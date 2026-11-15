import Testing
@testable import AsterCore

/// M11-01: statistics open by themselves when a first scan completes.
struct FirstScanCompletionTests {
    @Test func firstScanOfAFolderCompletesWhenItEnds() {
        var completion = FirstScanCompletion()
        #expect(completion.scanEnded("lightroom", wasFirst: true, sourceExists: true, hasLaterPasses: false) == "lightroom")
        #expect(completion.waiting.isEmpty)
    }

    @Test func aRescanNeverCompletes() {
        var completion = FirstScanCompletion()
        #expect(completion.scanEnded("lightroom", wasFirst: false, sourceExists: true, hasLaterPasses: false) == nil)
        #expect(completion.scanEnded("applePhotos", wasFirst: false, sourceExists: true, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func aCancelledFailedOrDeclinedFirstScanNeverCompletes() {
        var completion = FirstScanCompletion()
        #expect(completion.scanEnded("sample", wasFirst: true, sourceExists: false, hasLaterPasses: false) == nil)
        #expect(completion.scanEnded("applePhotos", wasFirst: true, sourceExists: false, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func applePhotosCompletesWhenItsLaterPassesSettle() {
        var completion = FirstScanCompletion()
        #expect(completion.scanEnded("applePhotos", wasFirst: true, sourceExists: true, hasLaterPasses: true) == nil)
        #expect(completion.waiting == ["applePhotos"])
        #expect(completion.settled("applePhotos", normal: true) == "applePhotos")
        // Only once.
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func pausingPassTwoDropsTheWait() {
        var completion = FirstScanCompletion()
        _ = completion.scanEnded("applePhotos", wasFirst: true, sourceExists: true, hasLaterPasses: true)
        #expect(completion.settled("applePhotos", normal: false) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func theICloudDetailsStepAloneNeverCompletes() {
        // Linking the Photos library file later reads details and runs pass two, with no scan before it.
        var completion = FirstScanCompletion()
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func aRescanWhileWaitingCancelsTheWait() {
        var completion = FirstScanCompletion()
        _ = completion.scanEnded("applePhotos", wasFirst: true, sourceExists: true, hasLaterPasses: true)
        #expect(completion.scanEnded("applePhotos", wasFirst: false, sourceExists: true, hasLaterPasses: true) == nil)
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test func forgetDropsTheWait() {
        var completion = FirstScanCompletion()
        _ = completion.scanEnded("applePhotos", wasFirst: true, sourceExists: true, hasLaterPasses: true)
        completion.forget()
        #expect(completion.settled("applePhotos", normal: true) == nil)
    }

    @Test(arguments: [
        (true, false, false, true),
        (false, false, false, false),
        (true, true, false, false),
        (true, false, true, false),
        (false, true, true, false),
    ])
    func opensOnlyWhenNothingElseNeedsAttention(onSources: Bool, dialog: Bool, otherScan: Bool, opens: Bool) {
        #expect(FirstScanCompletion.opensStatistics(onSourcesScreen: onSources, dialogShowing: dialog, otherScanRunning: otherScan) == opens)
    }
}
