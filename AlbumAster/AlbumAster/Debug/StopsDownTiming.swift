#if DEBUG
// Debug builds only.
import AsterCore
import Foundation
import GRDB

/// M33-05: speed and size on the large invented store (about 87,000 invented photos), with
/// invented maximum apertures. `-isolated -timeStopsDown`. Stores in the app's temporary folder,
/// removed after; nothing else is read or written.
@MainActor
enum StopsDownTiming {
    static func run() async -> String {
        var lines: [String] = []
        func median(_ runs: Int, _ work: () throws -> Void) rethrows -> Duration {
            var times: [Duration] = []
            for _ in 0..<runs {
                let start = ContinuousClock.now
                try work()
                times.append(ContinuousClock.now - start)
            }
            return times.sorted()[runs / 2]
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "stops-down-timing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The store's size and a scan's time, as 1.4.0 read the photos and as 1.5.0 reads them.
        var after: MediaStore?
        for (name, maximums) in [("as 1.4.0 read it", false), ("with the two new attributes", true)] {
            var times: [Duration] = []
            var size: Int64 = 0, rows = 0
            for run in 0..<3 {
                let path = folder.appending(path: "\(maximums)-\(run).sqlite").path
                guard let store = try? MediaStore(path: path) else { return "could not open a store" }
                let start = ContinuousClock.now
                for part in 0..<3 { _ = try? store.importSource(LargeInventedSource(part: part, withMaximums: maximums)) }
                times.append(ContinuousClock.now - start)
                try? await store.writer.writeWithoutTransaction { db in try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)") }
                size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
                rows = (try? await store.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM item_attribute") }) ?? 0
                if maximums, run == 0 { after = store }
            }
            let photos = (try? after?.itemCount()) ?? 0
            lines.append("store \(name): import of the three parts median \(times.sorted()[1]), file \(size.formatted()) bytes, \(rows.formatted()) attribute rows (\(photos.formatted()) items)")
        }
        guard let store = after else { return lines.joined(separator: "\n") }

        // Working out the maxima.
        var maximums = LensMaximums.empty
        let workOut = median(5) { maximums = (try? LensMaximums.workOut(store: store)) ?? .empty }
        lines.append("working out the maxima: median of 5 \(workOut)")
        _ = maximums

        // A range tick on Stops down against Focal lengths and Apertures, and the plain chart's re-count.
        lines.append(StatisticsModel.timeRecounts(store: store, sourceId: nil, runs: 21))

        // Choosing Split by Stops down on Lenses and on Years, and a tick of a drag with it on.
        let split = Split(id: "stopsDownSplit")!
        for id in ["lenses", "years"] {
            let statistic = Statistic.standard.first { $0.id == id }!
            var choose: [Duration] = []
            for run in 0..<5 {
                let suite = "time-stops-split-\(run)"
                let defaults = UserDefaults(suiteName: suite)!
                defaults.removePersistentDomain(forName: suite)
                let model = StatisticsModel(store: store, sourceId: nil, sourceName: "", selected: statistic, defaults: defaults)
                model.countsAhead = false
                await model.load()
                let start = ContinuousClock.now
                model.setSplit(split, for: statistic)
                while model.splitSummary(for: statistic) == nil { try? await Task.sleep(for: .milliseconds(1)) }
                choose.append(ContinuousClock.now - start)
                defaults.removePersistentDomain(forName: suite)
            }
            lines.append("choose Split by Stops down on \(id): median of 5 \(choose.sorted()[2])")
        }
        lines.append(StatisticsModel.timeSplitRecounts(store: store, sourceId: nil).split(separator: "\n")
            .filter { $0.hasPrefix("range") || $0.contains("by stopsDownSplit") }.joined(separator: "\n"))
        return lines.joined(separator: "\n")
    }
}
#endif
