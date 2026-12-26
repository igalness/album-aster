#if DEBUG
// Debug builds only.
import AsterCore
import Foundation

/// M40 (`-isolated -checkStability -slowSample`): what 1.6.1 made steady, on the throwaway store.
/// Returns the failures.
@MainActor
enum StabilityCheck {
    static func run(library: Library) async -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            FileHandle.standardError.write(Data("  \(ok ? "ok  " : "FAIL") \(what)\n".utf8))
            if !ok { failures.append(what) }
        }
        func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                guard ContinuousClock.now < end else { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }

        // M40-04: Photos access refused in the middle of rescans in turn: the next one still runs.
        library.addInventedFolder(named: "Second")
        library.addFixtureLightroom()
        await library.waitForScans()
        guard let second = library.folders.first?.id else {
            check(false, "a folder is scanned")
            return failures
        }
        library.simulatePhotosRefused(thenRescan: [second])
        check(library.state(second)?.isScanning == true, "Photos refused: the next source's rescan starts")
        await library.waitForScans()

        // M40-01: a folder that has gone fails its rescan, says so, and keeps its numbers.
        if let folder = library.state(second), let url = folder.url, let away = Optional(url.deletingLastPathComponent().appending(path: "away")) {
            try? FileManager.default.moveItem(at: url, to: away)
            library.scan(second)
            await library.waitForScans()
            let after = library.state(second)
            check(folder.photoCount > 0 && after?.photoCount == folder.photoCount, "a missing folder keeps its photos (\(after?.photoCount ?? 0))")
            check(after?.phase == .failed("Folder could not be read") && library.notices.contains { $0.id == "read-\(second)" }, "and says it could not be read")
            try? FileManager.default.moveItem(at: away, to: url)
        }

        // M40-02: Remove while another source scans (the slow sample, about eight seconds).
        let firstLightroom = library.lightroom.record
        check(firstLightroom != nil, "a Lightroom library is scanned")
        let records = { (try? library.store.sources().count) ?? -1 }
        library.addSample()
        check(await wait(5) { library.sample.record != nil }, "the slow sample is scanning")
        let start = ContinuousClock.now
        library.removeFolder(second)
        let took = ContinuousClock.now - start
        check(library.sample.isScanning || took > .seconds(1), "the sample was still scanning when the folder was removed")
        check(took < .milliseconds(100), "Remove during another scan answers at once (\(took))")
        // Another Lightroom library picked meanwhile takes the first one's place, just as calmly.
        let picked = ContinuousClock.now
        library.addFixtureLightroom()
        check(ContinuousClock.now - picked < .milliseconds(300), "picking another Lightroom library answers at once (\(ContinuousClock.now - picked))")
        check(await wait(20) { library.folders.isEmpty }, "the folder goes when it can")
        await library.waitForScans()
        check(await wait(20) { library.lightroom.record != nil && library.lightroom.record?.id != firstLightroom?.id && !library.lightroom.isScanning },
              "the other Lightroom library is scanned")
        check(library.lightroom.photoCount > 0 && library.lightroom.record?.location != firstLightroom?.location, "and it is the one connected")
        check(records() == 2 && library.sample.record != nil, "only it and the sample are left in the store")

        // M40-06: a store that cannot be read says so, not that there are no photos.
        let defaults = UserDefaults(suiteName: "check-stability")!
        defaults.removePersistentDomain(forName: "check-stability")
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let id = library.sample.record?.id
        let sound = StatisticsModel(store: library.store, sourceId: id, sourceName: "Sample", selected: cameras, defaults: defaults)
        await sound.load()
        check(sound.emptyReason(for: cameras) != unreadable, "a store that reads well is not called unreadable")
        try? await library.store.writer.write { db in try db.execute(sql: "ALTER TABLE media_item RENAME TO gone") }
        let broken = StatisticsModel(store: library.store, sourceId: id, sourceName: "Sample", selected: cameras, defaults: defaults)
        await broken.load()
        check(broken.emptyReason(for: cameras) == unreadable, "a failed count says so (\(broken.emptyReason(for: cameras)))")
        try? await library.store.writer.write { db in try db.execute(sql: "ALTER TABLE gone RENAME TO media_item") }
        await broken.load()
        check(broken.emptyReason(for: cameras) != unreadable, "and no longer once it reads again")
        return failures
    }

    static let unreadable = "These numbers could not be read. Quit Album Aster and open it again."
}
#endif
