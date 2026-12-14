#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import GRDB
import SwiftUI

/// M29-00g: where one range tick's time goes, on the large invented store at the minimum
/// window, with "Smaller items" closed (`-timeTickParts`, isolated runs only). The tick is
/// M28-02's (`SmallerItemsTiming`): `setRange(final: false)`, its re-count, then the window
/// laid out and drawn; here it is cut into its steps with `TickProbe`, and the count is timed
/// on its own with no range, over two years and over nearly all time.
@MainActor
enum RangeTickTiming {
    static func run(store: MediaStore) async -> String {
        guard (try? LargeInventedSource.addAll(to: store)) != nil else { return "no invented store" }
        var lines: [String] = []
        let quick = CommandLine.arguments.contains("-quickTick")
        for id in quick ? ["lenses"] : ["lenses", "cameras"] {
            for wide in quick ? [false] : [false, true] {
                for run in 1...(quick ? 1 : 3) {
                    let line = "\(id) \(wide ? "nearly all time" : "two years      ") run \(run):\n" + (await parts(id, wide: wide, store: store))
                    FileHandle.standardError.write(Data("\(line)\n".utf8))
                    lines.append(line)
                }
            }
        }
        if !quick { lines.append(counts(store: store)) }
        return lines.joined(separator: "\n")
    }

    private static func parts(_ id: String, wide: Bool, store: MediaStore) async -> String {
        let suite = "time-tick-parts-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let statistic = Statistic.standard.first { $0.id == id }!
        let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic, defaults: defaults)
        await model.load()
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: ContentView.minimumSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StatisticsView(model: model)
            .environment(\.accentColors, AccentColors(rgb: AccentChoice.default.rgb)).environment(\.colorScheme, .dark))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let end = model.histogram.end, let first = model.histogram.start else { return "no dated photos" }
        let last = wide ? end : end.advanced(by: -12)
        var steps: [String: [Duration]] = [:]
        var waitParts: [String: [Duration]] = [:], drawParts: [String: [Duration]] = [:]
        var waitCounts: [String: [Int]] = [:], drawCounts: [String: [Int]] = [:]
        for step in 0..<20 {
            let range = DateRange(first: wide ? first.advanced(by: step + 1) : last.advanced(by: -(35 - step)), last: last)
            try? await Task.sleep(for: .milliseconds(120))
            TickProbe.reset()
            TickProbe.on = true
            let start = ContinuousClock.now
            model.setRange(range, final: false)
            let set = ContinuousClock.now
            let kept = model.dateRange
            let limit = ContinuousClock.now + .seconds(5)
            while model.countedRange != kept, ContinuousClock.now < limit { await Task.yield() }
            guard model.countedRange == kept else { return "a tick was not counted in 5 s" }
            let counted = ContinuousClock.now
            let waitTimes = TickProbe.times, waitCount = TickProbe.counts, marks = TickProbe.marks
            TickProbe.reset()
            host.layoutSubtreeIfNeeded()
            let laidOut = ContinuousClock.now
            host.display()
            let drawn = ContinuousClock.now
            let drawTimes = TickProbe.times, drawCount = TickProbe.counts
            TickProbe.on = false
            func add(_ name: String, _ duration: Duration) { steps[name, default: []].append(duration) }
            add("whole tick", drawn - start)
            add("setRange itself", set - start)
            if let begins = marks["recount starts"] { add("setRange to the re-count's start", begins - set) }
            add("re-count (lastRecount: query and hop back)", model.lastRecount ?? .zero)
            add("counted to laid out", laidOut - counted)
            add("laid out to drawn", drawn - laidOut)
            for (name, time) in waitTimes { waitParts[name, default: []].append(time) }
            for (name, time) in drawTimes { drawParts[name, default: []].append(time) }
            for (name, count) in waitCount { waitCounts[name, default: []].append(count) }
            for (name, count) in drawCount { drawCounts[name, default: []].append(count) }
        }
        model.setRange(nil, final: true)
        func median(_ list: [Duration]) -> String { ms(list.sorted()[list.count / 2]) }
        func medianCount(_ list: [Int]) -> Int { list.sorted()[list.count / 2] }
        var out = ["  steps: " + ["whole tick", "setRange itself", "setRange to the re-count's start", "re-count (lastRecount: query and hop back)",
                                   "counted to laid out", "laid out to drawn"].compactMap { name in steps[name].map { "\(name) \(median($0))" } }.joined(separator: "; ")]
        out.append("  before the draw (while waiting for the count): " + waitParts.keys.sorted().map { "\($0) \(median(waitParts[$0]!)) ×\(medianCount(waitCounts[$0] ?? []))" }.joined(separator: "; ")
                   + " | bodies " + waitCounts.keys.filter { waitParts[$0] == nil }.sorted().map { "\($0) ×\(medianCount(waitCounts[$0]!))" }.joined(separator: ", "))
        out.append("  in the draw: " + drawParts.keys.sorted().map { "\($0) \(median(drawParts[$0]!)) ×\(medianCount(drawCounts[$0] ?? []))" }.joined(separator: "; ")
                   + " | bodies " + drawCounts.keys.filter { drawParts[$0] == nil }.sorted().map { "\($0) ×\(medianCount(drawCounts[$0]!))" }.joined(separator: ", "))
        return out.joined(separator: "\n")
    }

    /// The count on its own, as the tick runs it: the statistic's grouped count, then (with a
    /// range) the band's photo count; with no range, over two years and over nearly all time.
    /// Median of seven, after one run to warm the cache. And SQLite's plan for each.
    nonisolated static func counts(store: MediaStore) -> String {
        let statistics = Statistics(store: store)
        let ids = Set(((try? store.sources()) ?? []).map(\.id))
        var filters = FilterSet(sourceIds: ids)
        guard let histogram = try? statistics.monthHistogram(filters: filters), let end = histogram.end, let start = histogram.start else { return "no dated photos" }
        let ranges: [(String, DateRange?)] = [("all time, no range", nil),
                                              ("two years", DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12))),
                                              ("nearly all time", DateRange(first: start.advanced(by: 1), last: end))]
        var lines = ["the count alone (median of 7):"]
        for id in ["lenses", "cameras"] {
            let statistic = Statistic.standard.first { $0.id == id }!
            for (name, range) in ranges {
                filters.dateRange = range
                func time(_ work: () -> Void) -> Duration {
                    work()
                    return (0..<7).map { _ in ContinuousClock().measure(work) }.sorted()[3]
                }
                let grouped = time { _ = try? statistics.groupedCounts(statistic.dimension(lens: nil), filters: filters) }
                let band = range == nil ? Duration.zero : time { _ = try? statistics.groupedCounts(.year, filters: filters) }
                lines.append("  \(id), \(name): grouped count \(ms(grouped)), band count \(range == nil ? "none (the photo count is known)" : ms(band))")
            }
        }
        // The plans, for the statistic's query with and without a range.
        for (name, range) in ranges {
            var conditions = ["m.source_id IN (\(ids.sorted().map(String.init).joined(separator: ",")))", "m.media_kind IN ('photo')"]
            if let range { conditions.append("(m.capture_month >= '\(range.first!.key)' AND m.capture_month <= '\(range.last!.key)')") }
            let sql = "EXPLAIN QUERY PLAN SELECT aster_lens(m.lens) AS key, COUNT(*) FROM media_item m WHERE \(conditions.joined(separator: " AND ")) GROUP BY key"
            let plan = (try? store.writer.read { db in try Row.fetchAll(db, sql: sql).map { $0["detail"] as String? ?? "" } }) ?? []
            lines.append("  plan, \(name): \(plan.joined(separator: " / "))")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated private static func ms(_ duration: Duration) -> String {
        String(format: "%.1f ms", Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000)
    }
}
#endif
