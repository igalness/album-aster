import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M10-01: statistics re-query on a throttle while a scan runs.
@Suite struct RefreshThrottleTests {
    let start = ContinuousClock.now

    @Test func firstChangeRefreshesAtOnce() {
        var throttle = RefreshThrottle(interval: .seconds(2))
        #expect(throttle.changed(at: start) == .now)
    }

    @Test func changesWithinTheIntervalCoalesceIntoOneTrailingRefresh() {
        var throttle = RefreshThrottle(interval: .seconds(2))
        #expect(throttle.changed(at: start) == .now)
        #expect(throttle.changed(at: start + .milliseconds(500)) == .after(.milliseconds(1_500)))
        #expect(throttle.changed(at: start + .milliseconds(900)) == .alreadyScheduled)
        #expect(throttle.changed(at: start + .milliseconds(1_900)) == .alreadyScheduled)
        throttle.scheduledRefreshRan(at: start + .seconds(2))
        // The next change waits a full interval after the trailing refresh.
        #expect(throttle.changed(at: start + .milliseconds(2_500)) == .after(.milliseconds(1_500)))
    }

    @Test func aChangeAfterAQuietIntervalRefreshesAtOnce() {
        var throttle = RefreshThrottle(interval: .seconds(2))
        _ = throttle.changed(at: start)
        #expect(throttle.changed(at: start + .seconds(2)) == .now)
        #expect(throttle.changed(at: start + .seconds(7)) == .now)
    }

    @Test func steadyChangesRefreshAboutEveryInterval() {
        var throttle = RefreshThrottle(interval: .seconds(2))
        var refreshes: [Duration] = []
        var due: ContinuousClock.Instant?
        // A change every 100 ms for 10 seconds, like a scan's progress.
        for tick in 0...100 {
            let now = start + .milliseconds(tick * 100)
            if let pending = due, now >= pending {
                throttle.scheduledRefreshRan(at: now)
                refreshes.append(now - start)
                due = nil
            }
            switch throttle.changed(at: now) {
            case .now: refreshes.append(now - start)
            case .after(let wait): due = now + wait
            case .alreadyScheduled: break
            }
        }
        #expect(refreshes == [.zero, .seconds(2), .seconds(4), .seconds(6), .seconds(8), .seconds(10)])
    }

    @Test func theEndOfAScanAlwaysRefreshesOnceMore() {
        var throttle = RefreshThrottle(interval: .seconds(2))
        _ = throttle.changed(at: start)
        _ = throttle.changed(at: start + .milliseconds(300))
        // The scan ends inside the interval, with a trailing refresh pending: refresh now, drop the pending one.
        #expect(throttle.scanEnded(at: start + .milliseconds(400)) == .now)
        #expect(!throttle.isScheduled)
        // A late change after the end waits out the interval as usual.
        #expect(throttle.changed(at: start + .milliseconds(500)) == .after(.milliseconds(1_900)))
    }
}

/// M10-01: the M5-02 statistics cache never serves results counted before a scan changed them.
@Suite struct StatisticsCacheTests {
    @Test func servesWhatWasCountedInTheSameGeneration() {
        var cache = StatisticsCache<String>()
        cache.store("lightroom", for: 1, generation: 4)
        cache.store("all", for: nil, generation: 4)
        #expect(cache.cached(1, generation: 4, live: false) == "lightroom")
        #expect(cache.cached(nil, generation: 4, live: false) == "all")
        #expect(cache.cached(2, generation: 4, live: false) == nil)
    }

    @Test func aFinishedScanEmptiesTheCache() {
        var cache = StatisticsCache<String>()
        cache.store("lightroom", for: 1, generation: 4)
        cache.store("all", for: nil, generation: 4)
        #expect(cache.cached(1, generation: 5, live: false) == nil)
        // Everything counted before the scan is gone, not just the entry asked for.
        #expect(cache.cached(nil, generation: 5, live: false) == nil)
        #expect(cache.isEmpty)
    }

    @Test func neverServesWhileTheSourceIsScanning() {
        var cache = StatisticsCache<String>()
        cache.store("all", for: nil, generation: 4)
        // A folder's first scan feeds All sources: the counted results are already stale.
        #expect(cache.cached(nil, generation: 4, live: true) == nil)
        // And are not served again afterwards, even in the same generation.
        #expect(cache.cached(nil, generation: 4, live: false) == nil)
    }

    @Test func theEndOfAScanKeepsOnlyTheOpenStatistics() {
        var cache = StatisticsCache<String>()
        cache.store("lightroom", for: 1, generation: 4)
        cache.store("all", for: nil, generation: 4)
        cache.store("photos", for: 2, generation: 4)
        // The open screen reloads itself in place; the others are counted again when opened.
        cache.scanEnded(generation: 5, keeping: 1)
        #expect(cache.cached(1, generation: 5, live: false) == "lightroom")
        #expect(cache.cached(nil, generation: 5, live: false) == nil)
        #expect(cache.cached(2, generation: 5, live: false) == nil)
    }

    @Test func theEndOfAScanWithNothingOpenEmptiesTheCache() {
        var cache = StatisticsCache<String>()
        cache.store("lightroom", for: 1, generation: 4)
        cache.scanEnded(generation: 5, keeping: .none)
        #expect(cache.isEmpty)
    }
}

/// M10-01: a first import commits as it goes, so charts fill in; a rescan
/// stays one transaction, so the earlier results show until it ends.
@Suite struct LiveImportTests {
    /// A store in a temporary file, with a second connection pool on the same
    /// file to read from while the import writes, as the app's statistics do.
    private func stores() throws -> (MediaStore, MediaStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "live-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: "store.sqlite").path
        return (try MediaStore(path: path), try MediaStore(path: path), folder)
    }

    private func items(_ count: Int, prefix: String = "p") -> [MediaItem] {
        (0..<count).map { MediaItem(sourceItemId: "\(prefix)\($0)", kind: .photo) }
    }

    @Test func aFirstImportIsReadableWhileItRuns() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        var seen: [Int] = []
        var finishedAtSeen: [Bool] = []
        try store.importSource(ListSource(location: "a", items: items(2_500)), liveCommitInterval: .zero) { _ in
            seen.append(try reader.itemCount())
            finishedAtSeen.append(try reader.sources().first?.importedAt != nil)
        }
        // Another connection saw the items arrive, batch by batch.
        #expect(seen.contains { $0 > 0 && $0 < 2_500 })
        #expect(seen == seen.sorted())
        // Until it ends, the source has no import date: it is still a first scan.
        #expect(!finishedAtSeen.contains(true))
        #expect(try reader.itemCount() == 2_500)
        #expect(try reader.sources().first?.importedAt != nil)
    }

    @Test func withoutAnIntervalAFirstImportIsOneTransaction() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        var seen: [Int] = []
        try store.importSource(ListSource(location: "a", items: items(2_500))) { _ in seen.append(try reader.itemCount()) }
        #expect(seen.allSatisfy { $0 == 0 })
        #expect(try reader.itemCount() == 2_500)
    }

    @Test func aRescanKeepsTheEarlierResultsUntilItEnds() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.importSource(ListSource(location: "a", items: items(1_200)))
        var seen: [Int] = []
        try store.importSource(ListSource(location: "a", items: items(2_500, prefix: "q")), liveCommitInterval: .zero) { _ in
            seen.append(try reader.itemCount())
        }
        // Nothing is written over the old rows as it goes: every read saw the old 1,200.
        #expect(!seen.isEmpty && seen.allSatisfy { $0 == 1_200 })
        #expect(try reader.itemCount() == 2_500)
    }

    @Test func aFailedFirstImportLeavesNothingBehind() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        struct Stop: Error {}
        var seen: [Int] = []
        #expect(throws: Stop.self) {
            try store.importSource(ListSource(location: "a", items: items(3_500)), liveCommitInterval: .zero) { progress in
                seen.append(try reader.itemCount())
                if progress.itemsRead >= 2_000 { throw Stop() }
            }
        }
        #expect(seen.contains { $0 > 0 })
        #expect(try reader.itemCount() == 0)
        #expect(try reader.sources().isEmpty)
    }

    @Test func aFailedRescanKeepsTheEarlierImport() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.importSource(ListSource(location: "a", items: items(1_200)))
        struct Stop: Error {}
        #expect(throws: Stop.self) {
            try store.importSource(ListSource(location: "a", items: items(3_500, prefix: "q")), liveCommitInterval: .zero) { progress in
                if progress.itemsRead >= 2_000 { throw Stop() }
            }
        }
        #expect(try reader.itemCount() == 1_200)
        #expect(try reader.sources().count == 1)
    }

    @Test func aSlowSourceCommitsOnTimeNotOnlyPerBatch() throws {
        let (store, reader, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Fewer items than one batch, arriving slowly, as files in a folder do.
        struct SlowSource: LibrarySource {
            static let kind = "test-slow"
            var displayName = "Slow"
            var location = "slow"
            func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
                for index in 0..<30 {
                    try emit(MediaItem(sourceItemId: "s\(index)", kind: .photo))
                    Thread.sleep(forTimeInterval: 0.002)
                }
                return 30
            }
        }
        var seen: [Int] = []
        try store.importSource(SlowSource(), liveCommitInterval: .milliseconds(10)) { _ in seen.append(try reader.itemCount()) }
        #expect(seen.contains { $0 > 0 && $0 < 30 })
        #expect(try reader.itemCount() == 30)
    }

    @Test func anImportCutShortByAQuitIsRemovedAtTheNextLaunch() throws {
        let (store, _, folder) = try stores()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.importSource(ListSource(location: "done", items: items(3)))
        // What a first import leaves when the app quits halfway: a source with no import date.
        try store.writer.write { db in
            try db.execute(sql: "INSERT INTO source (kind, name, location) VALUES ('test-list', 'Half', 'half')")
            let id = db.lastInsertedRowID
            try db.execute(sql: "INSERT INTO media_item (source_id, source_item_id, media_kind) VALUES (?, 'h1', 'photo')", arguments: [id])
        }
        #expect(try store.removeIncompleteImports() == 1)
        #expect(try store.sources().map(\.location) == ["done"])
        #expect(try store.itemCount() == 3)
    }
}
