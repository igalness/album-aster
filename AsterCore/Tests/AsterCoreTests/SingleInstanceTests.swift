import Foundation
import Testing
@testable import AsterCore

/// M14-01: one Album Aster at a time, whichever copy starts it.
@Suite struct SingleInstanceTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func process(_ pid: Int32, _ secondsAgo: Double?) -> SingleInstance.Process {
        SingleInstance.Process(pid: pid, launched: secondsAgo.map { now.addingTimeInterval(-$0) })
    }

    @Test func aloneStays() {
        #expect(SingleInstance.decide(me: process(500, 0), others: []) == .stay)
    }

    @Test func aLaterCopyYieldsToTheRunningOne() {
        #expect(SingleInstance.decide(me: process(900, 0), others: [process(500, 3_600)]) == .yield(to: 500))
    }

    @Test func theFirstOneStaysWhenALaterOneShowsUp() {
        #expect(SingleInstance.decide(me: process(500, 3_600), others: [process(900, 0)]) == .stay)
    }

    @Test func twoStartedAtOnceKeepExactlyOne() {
        // The same launch time to the microsecond: the lower process ID counts as first, in both processes.
        let a = process(700, 1), b = process(701, 1)
        #expect(SingleInstance.decide(me: a, others: [b]) == .stay)
        #expect(SingleInstance.decide(me: b, others: [a]) == .yield(to: 700))
    }

    @Test func aMillisecondDecides() {
        let first = process(800, 0.002), second = process(799, 0.001)
        #expect(SingleInstance.decide(me: first, others: [second]) == .stay)
        #expect(SingleInstance.decide(me: second, others: [first]) == .yield(to: 800))
    }

    @Test func withSeveralOthersItYieldsToTheEarliest() {
        let me = process(900, 0)
        #expect(SingleInstance.decide(me: me, others: [process(600, 10), process(400, 50), process(700, 5)]) == .yield(to: 400))
    }

    @Test func anUnknownLaunchTimeFallsBackToTheProcessID() {
        // Each side must reach the opposite answer, or both would stay or both quit.
        let known = process(900, 10), unknown = process(300, nil)
        #expect(SingleInstance.decide(me: known, others: [unknown]) == .yield(to: 300))
        #expect(SingleInstance.decide(me: unknown, others: [known]) == .stay)
    }

    @Test func everyPairAgrees() {
        // For any two processes exactly one stays.
        let samples = [process(10, 5), process(11, 5), process(12, nil), process(13, 0), process(9, 100), process(14, nil)]
        for a in samples {
            for b in samples where b.pid != a.pid {
                let aStays = SingleInstance.decide(me: a, others: [b]) == .stay
                let bStays = SingleInstance.decide(me: b, others: [a]) == .stay
                #expect(aStays != bStays, "\(a) and \(b)")
            }
        }
    }

    @Test func thisProcessHasAStartTime() throws {
        let started = try #require(SingleInstance.startTime(of: ProcessInfo.processInfo.processIdentifier))
        #expect(started <= Date())
        #expect(started > Date().addingTimeInterval(-24 * 3_600))
    }

    @Test func aMissingProcessHasNoStartTime() {
        #expect(SingleInstance.startTime(of: 999_999) == nil)
    }
}

/// M14-01: the lock behind the check, so the store is never open in two processes.
@Suite struct StoreLockTests {
    private func lockPath() -> String {
        FileManager.default.temporaryDirectory.appending(path: "store-lock-\(UUID().uuidString).lock").path
    }

    @Test func theFirstHolderKeepsIt() throws {
        let path = lockPath()
        let first = try #require(StoreLock(path: path))
        #expect(StoreLock(path: path) == nil)
        _ = first
    }

    @Test func releasingLetsTheNextOneIn() throws {
        let path = lockPath()
        var first: StoreLock? = try #require(StoreLock(path: path))
        #expect(StoreLock(path: path) == nil)
        first = nil
        #expect(first == nil)
        #expect(StoreLock(path: path) != nil)
    }

    @Test func waitingGetsItOnceReleased() throws {
        let path = lockPath()
        let first = try #require(StoreLock(path: path))
        // Released from a thread of its own: the waiting call blocks its own thread, as at launch.
        // M20-00: not from a global queue, which the whole suite running in parallel can keep
        // busy past the wait (it failed about one run in two on M19's code).
        Thread {
            Thread.sleep(forTimeInterval: 0.15)
            first.release()
        }.start()
        let second = StoreLock.acquire(path: path, waiting: .seconds(5))
        #expect(second != nil)
    }

    @Test func waitingGivesUp() throws {
        let path = lockPath()
        let first = try #require(StoreLock(path: path))
        let start = ContinuousClock.now
        #expect(StoreLock.acquire(path: path, waiting: .milliseconds(200)) == nil)
        #expect(ContinuousClock.now - start >= .milliseconds(200))
        first.release()
    }

    @Test func theLockFileHoldsNothing() throws {
        let path = lockPath()
        let lock = try #require(StoreLock(path: path))
        #expect(try Data(contentsOf: URL(filePath: path)).isEmpty)
        lock.release()
    }
}
