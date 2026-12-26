#if DEBUG
// Debug builds only.
import AsterCore
import Foundation
import SwiftUI

/// The model's timing runs and stand-ins, for the command line and for renders.
extension StatisticsModel {
    /// M14-03: how long one re-count while a handle moves takes (the statistic
    /// showing and the band's count), for every statistic, over a range of
    /// `months` months ending a year before the newest photo. Median of `runs`.
    nonisolated static func timeRecounts(store: MediaStore, sourceId: Int64?, months: Int = 24, runs: Int = 7) -> String {
        var filters = FilterSet(sourceIds: sources(store: store, sourceId: sourceId))
        let statistics = Statistics(store: store)
        guard let histogram = try? statistics.monthHistogram(filters: filters), let end = histogram.end else { return "no dated photos" }
        let photos = photoCount(store: store, filters: filters)
        filters.dateRange = DateRange(first: end.advanced(by: -(months + 11)), last: end.advanced(by: -12))
        var lines = ["range \(filters.dateRange!.first!.key) to \(filters.dateRange!.last!.key), \(photos) photos in the source"]
        for statistic in Statistic.standard {
            var times: [Duration] = []
            var counted = 0
            for _ in 0..<runs {
                let start = ContinuousClock.now
                counted = count(statistic, filters: filters, histogram: histogram, statistics: statistics).groups.count
                _ = rangeCount(store: store, filters: filters, photoCount: photos)
                times.append(ContinuousClock.now - start)
            }
            times.sort()
            lines.append("\(statistic.id): median \(times[runs / 2]), slowest \(times[runs - 1]), \(counted) groups")
        }
        let start = ContinuousClock.now
        _ = try? statistics.monthHistogram(filters: filters)
        lines.append("histogram: \(ContinuousClock.now - start)")
        return lines.joined(separator: "\n")
    }

    /// M19-04: one re-count while a handle moves on a split chart (the statistic, its
    /// split counts with the series order kept, as while dragging, and the band's count),
    /// for every allowed pair over the same two-year range as `timeRecounts`. Median of `runs`,
    /// slowest pair first.
    nonisolated static func timeSplitRecounts(store: MediaStore, sourceId: Int64?, months: Int = 24, runs: Int = 7) -> String {
        var filters = FilterSet(sourceIds: sources(store: store, sourceId: sourceId))
        let statistics = Statistics(store: store)
        guard let histogram = try? statistics.monthHistogram(filters: filters), let end = histogram.end else { return "no dated photos" }
        let photos = photoCount(store: store, filters: filters)
        filters.dateRange = DateRange(first: end.advanced(by: -(months + 11)), last: end.advanced(by: -12))
        var timed: [(String, Duration, Duration)] = []
        func median(_ work: () -> Void) -> Duration {
            var times: [Duration] = []
            for _ in 0..<runs {
                let start = ContinuousClock.now
                work()
                times.append(ContinuousClock.now - start)
            }
            return times.sorted()[runs / 2]
        }
        for statistic in Statistic.standard {
            for split in statistic.splits {
                let order = countSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: statistics).order
                // A tick of a drag: the series order kept.
                let tick = median {
                    _ = countWithSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: statistics, order: order)
                    _ = rangeCount(store: store, filters: filters, photoCount: photos)
                }
                // M20-00c: letting go, the same with the series order counted for the range.
                let release = median {
                    _ = countWithSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: statistics)
                    _ = rangeCount(store: store, filters: filters, photoCount: photos)
                }
                timed.append(("\(statistic.id) by \(split.id) (\(["sharedSeries": "shared", "eachBarsOwn": "each bar's own", "ordered": "ordered"]["\(statistic.splitRule(split))"] ?? ""))", tick, release))
            }
        }
        let lines = timed.sorted { $0.1 > $1.1 }.map { "\($0.0): tick median \($0.1), release median \($0.2)" }
        return (["range \(filters.dateRange!.first!.key) to \(filters.dateRange!.last!.key), \(photos) photos"] + lines).joined(separator: "\n")
    }

    /// M23-05: a tick of a drag on an Over time chart, for every statistic that has one: the
    /// re-count (`countWithOverTime`, the statistic by year or month, and Years' groups), the
    /// photos in the range, and the grid built from them as the screen builds it. Two ranges
    /// ending a year before the last photo: `months` (24 or fewer: months as columns) and
    /// three years (years as columns). Median of `runs`, slowest first.
    nonisolated static func timeOverTimeRecounts(store: MediaStore, sourceId: Int64?, months: Int = 24, runs: Int = 7) -> String {
        let base = FilterSet(sourceIds: sources(store: store, sourceId: sourceId))
        let statistics = Statistics(store: store)
        guard let histogram = try? statistics.monthHistogram(filters: base), let end = histogram.end, let start = histogram.start else {
            return "no dated photos"
        }
        let photos = photoCount(store: store, filters: base)
        var lines: [(String, Duration)] = []
        for span in [months, 36] {
            var filters = base
            filters.dateRange = DateRange(first: end.advanced(by: -(span + 11)), last: end.advanced(by: -12))
            for statistic in Statistic.standard where statistic.hasOverTime {
                var times: [Duration] = []
                var shape = ""
                for _ in 0..<runs {
                    let begin = ContinuousClock.now
                    let (counted, overTime) = countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
                    let inRange = rangeCount(overTime, filters: filters, photoCount: photos)
                    assert(inRange == rangeCount(store: store, filters: filters, photoCount: photos))
                    let byMonth = overTime.time == Dimension.month.id
                    let summary = StatisticSummary(groups: counted.groups, statistic: statistic, chart: .overTime)
                    let years = StatisticSummary(groups: overTime.years, statistic: byMonth ? Self.years.byMonth() : Self.years, chart: .bar,
                                                 timeAxis: TimeAxis(start: start, months: byMonth ? filters.dateRange!.resolved(in: histogram) : nil))
                    let grid = OverTimeSummary(summary: summary, years: years, counts: overTime.counts)
                    times.append(ContinuousClock.now - begin)
                    shape = "\(grid.rows.count) × \(grid.columns.count)"
                }
                let range = filters.dateRange!
                lines.append(("\(statistic.id) over time, \(range.first!.key) to \(range.last!.key) (\(shape))", times.sorted()[runs / 2]))
            }
        }
        return (["\(photos) photos"] + lines.sorted { $0.1 > $1.1 }.map { "\($0.0): tick median \($0.1)" }).joined(separator: "\n")
    }

    /// M20-00: on the screen's own model, for every allowed pair: choosing a split on a loaded
    /// chart until its split summary is there to draw, and letting a handle go on a two-year
    /// range until the chart showing is split for it (its series order counted for the range).
    /// Median of `runs`, slowest first.
    static func timeSplitChoice(store: MediaStore, sourceId: Int64?, runs: Int = 5) async -> String {
        var lines: [(String, Duration, Duration, Duration, Duration)] = []
        for statistic in Statistic.standard {
            for split in statistic.splits {
                var choose: [Duration] = [], release: [Duration] = []
                for _ in 0..<runs {
                    let suite = "time-split-choice"
                    let defaults = UserDefaults(suiteName: suite)!
                    defaults.removePersistentDomain(forName: suite)
                    let model = StatisticsModel(store: store, sourceId: sourceId, sourceName: "", selected: statistic, defaults: defaults)
                    await model.load()
                    guard let end = model.histogram.end else { return "no dated photos" }
                    var start = ContinuousClock.now
                    model.setSplit(split, for: statistic)
                    while model.splitSummary(for: statistic) == nil { try? await Task.sleep(for: .milliseconds(1)) }
                    choose.append(ContinuousClock.now - start)
                    let range = DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12))
                    start = ContinuousClock.now
                    model.setRange(range, final: true)
                    while model.countedRange != range || model.staleForRange.contains(statistic.id) || model.splitSummary(for: statistic) == nil {
                        try? await Task.sleep(for: .milliseconds(1))
                    }
                    release.append(ContinuousClock.now - start)
                    while model.loading(range) { try? await Task.sleep(for: .milliseconds(1)) }
                    defaults.removePersistentDomain(forName: suite)
                }
                // What choosing costs in the core, at all time: the split query and the series order query.
                let filters = FilterSet(sourceIds: sources(store: store, sourceId: sourceId))
                let statistics = Statistics(store: store)
                let histogram = (try? statistics.monthHistogram(filters: filters)) ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
                let dimension = dimension(of: statistic, filters: filters, histogram: histogram)
                var start = ContinuousClock.now
                _ = try? statistics.splitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
                let query = ContinuousClock.now - start
                start = ContinuousClock.now
                if statistic.splitRule(split) == .sharedSeries { _ = try? statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: filters) }
                let order = ContinuousClock.now - start
                lines.append(("\(statistic.id) by \(split.id)", choose.sorted()[runs / 2], release.sorted()[runs / 2], query, order))
            }
        }
        return lines.sorted { $0.1 > $1.1 }
            .map { "\($0.0): choose \($0.1), release \($0.2); all time split query \($0.3), series order \($0.4)" }.joined(separator: "\n")
    }

    /// M21-00b: what counting ahead costs and gives, on the screen's model, median of `runs`:
    /// - opening the screen (a fresh model's load) until the first chart, and until everything
    ///   is counted, with and without counting ahead;
    /// - opening each statistic from the one before it while that one is being counted ahead
    ///   (cancelled by the switch), until its plain chart is there, and with its split
    ///   remembered, until the split is there too, with and without counting ahead;
    /// - choosing each split once the count ahead has finished, until the split summary is there;
    /// - M24-03: choosing Over time once the count ahead has finished, and on demand.
    static func timeCountAhead(store: MediaStore, sourceId: Int64?, runs: Int = 5) async -> String {
        let suite = "time-count-ahead"
        let defaults = UserDefaults(suiteName: suite)!
        func fresh(_ statistic: Statistic, ahead: Bool) -> StatisticsModel {
            let model = StatisticsModel(store: store, sourceId: sourceId, sourceName: "", selected: statistic, defaults: defaults)
            model.countsAhead = ahead
            model.isOnScreen = true
            return model
        }
        func median(_ times: [Duration]) -> Duration { times.sorted()[times.count / 2] }
        var lines: [String] = []
        func wait(_ done: () -> Bool) async {
            let end = ContinuousClock.now + .seconds(120)
            while !done() {
                if ContinuousClock.now > end { lines.append("TIMED OUT waiting"); return }
                try? await Task.sleep(for: .microseconds(200))
            }
        }
        defaults.removePersistentDomain(forName: suite)

        // Opening the screen.
        for ahead in [false, true] {
            var first: [Duration] = [], all: [Duration] = []
            for _ in 0..<runs {
                let model = fresh(Statistic.standard[1], ahead: ahead)
                let start = ContinuousClock.now
                let loading = Task { await model.load() }
                await wait { model.summary(for: model.selected) != nil }
                first.append(ContinuousClock.now - start)
                await loading.value
                all.append(ContinuousClock.now - start)
                model.isOnScreen = false
            }
            lines.append("open the screen (Cameras), counting ahead \(ahead ? "on " : "off"): first chart \(median(first)), everything \(median(all))")
        }

        // Opening each statistic from the one before it, plain and with a remembered split.
        let split = Statistic.standard.filter { !$0.splits.isEmpty }
        for remembered in [false, true] {
            for ahead in [false, true] {
                var times: [String: [Duration]] = [:]
                for _ in 0..<runs {
                    defaults.removePersistentDomain(forName: suite)
                    // From Focal lengths, which has no split, so the first statistic opened is a change too.
                    let model = fresh(Statistic.standard.first { $0.splits.isEmpty }!, ahead: ahead)
                    await model.load()
                    for statistic in split {
                        if remembered, let first = statistic.splits.first { defaults.set(first.id, forKey: "split.\(statistic.id)") }
                        // The statistic before is being counted ahead (with counting ahead on).
                        model.countAhead()
                        try? await Task.sleep(for: .milliseconds(20))
                        let start = ContinuousClock.now
                        model.selected = statistic
                        await wait { model.summary(for: statistic) != nil && (!remembered || model.splitSummary(for: statistic) != nil) }
                        times[statistic.id, default: []].append(ContinuousClock.now - start)
                    }
                    model.isOnScreen = false
                }
                let each = split.map { "\($0.id) \(median(times[$0.id]!))" }.joined(separator: ", ")
                lines.append("open a statistic\(remembered ? " with its first split remembered" : ""), counting ahead \(ahead ? "on " : "off"): \(each)")
            }
        }

        // Choosing a split after the count ahead has finished.
        defaults.removePersistentDomain(forName: suite)
        var choose: [(String, Duration, Duration)] = []
        for statistic in split {
            let model = fresh(statistic, ahead: true)
            await model.load()
            let start = ContinuousClock.now
            await wait { model.aheadFinished }
            let background = ContinuousClock.now - start
            for split in statistic.splits {
                var times: [Duration] = []
                for _ in 0..<runs {
                    let start = ContinuousClock.now
                    model.setSplit(split, for: statistic)
                    await wait { model.splitSummary(for: statistic) != nil }
                    times.append(ContinuousClock.now - start)
                    model.setSplit(nil, for: statistic)
                }
                choose.append(("\(statistic.id) by \(split.id)", median(times), background))
            }
            model.isOnScreen = false
            defaults.removePersistentDomain(forName: suite)
        }
        lines += choose.sorted { $0.1 > $1.1 }.map { "choose \($0.0) after the count ahead: \($0.1) (the count ahead of the statistic took \($0.2))" }

        // M24-03: choosing Over time once the count ahead has finished, and with counting ahead
        // off (counted on demand), until the grid is there.
        for statistic in Statistic.standard where statistic.hasOverTime {
            var line = "choose Over time on \(statistic.id):"
            for ahead in [true, false] {
                var times: [Duration] = [], background: [Duration] = []
                for _ in 0..<runs {
                    defaults.removePersistentDomain(forName: suite)
                    let model = fresh(statistic, ahead: ahead)
                    await model.load()
                    if ahead {
                        let start = ContinuousClock.now
                        await wait { model.aheadFinished }
                        background.append(ContinuousClock.now - start)
                    }
                    let start = ContinuousClock.now
                    model.setChartStyle(.overTime, for: statistic)
                    await wait { model.overTimeSummary(for: statistic) != nil }
                    times.append(ContinuousClock.now - start)
                    model.isOnScreen = false
                }
                line += ahead ? " after the count ahead \(median(times)) (the count ahead took \(median(background)))"
                              : "; on demand \(median(times))"
            }
            lines.append(line)
        }
        defaults.removePersistentDomain(forName: suite)
        return lines.joined(separator: "\n")
    }

    /// M15-00: for each statistic, let a handle go on a two-year range, then
    /// press Reset. Times how long until the band's label and the chart showing
    /// are on the new range, and until every statistic is.
    static func timeRelease(store: MediaStore, sourceId: Int64?) async -> String {
        let defaults = UserDefaults(suiteName: "time-release")!
        defaults.removePersistentDomain(forName: "time-release")
        var lines: [String] = []
        for statistic in Statistic.standard {
            let model = StatisticsModel(store: store, sourceId: sourceId, sourceName: "", selected: statistic, defaults: defaults)
            await model.load()
            guard let end = model.histogram.end else { return "no dated photos" }
            let range = DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12))
            for (what, target) in [("release", range as DateRange?), ("reset", nil)] {
                let start = ContinuousClock.now
                model.setRange(target, final: true)
                var shown: Duration?
                while model.loading(target) {
                    if shown == nil, model.countedRange == target, !model.staleForRange.contains(statistic.id) { shown = ContinuousClock.now - start }
                    try? await Task.sleep(for: .milliseconds(1))
                }
                let all = ContinuousClock.now - start
                lines.append("\(statistic.id) \(what): label and chart \(shown ?? all), everything \(all)")
            }
        }
        defaults.removePersistentDomain(forName: "time-release")
        return lines.joined(separator: "\n")
    }

    /// Rendered screenshots: the Apple Photos camera-details note, without Apple Photos.
    func simulateHeaderCoverage(_ coverage: ApplePhotosHeaderPass.Coverage) { headerCoverage = coverage }
    /// Rendered screenshots: undated photos, for the line under the totals.
    func simulateUndated(_ count: Int) {
        histogram = MonthHistogram(counts: histogram.counts, start: histogram.start, end: histogram.end,
                                   earlier: histogram.earlier, undated: count)
    }

    /// M15-00: what a full load spends its time on, with and without a range.
    nonisolated static func timeLoadParts(store: MediaStore, sourceId: Int64?) -> String {
        let filters = FilterSet(sourceIds: sources(store: store, sourceId: sourceId))
        let statistics = Statistics(store: store)
        guard let histogram = try? statistics.monthHistogram(filters: filters), let end = histogram.end else { return "no dated photos" }
        var lines: [String] = []
        for range in [DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12)), nil] {
            var ranged = filters
            ranged.dateRange = range
            func time(_ name: String, _ work: () -> Void) {
                let start = ContinuousClock.now
                work()
                lines.append("\(range == nil ? "all time" : "range") \(name): \(ContinuousClock.now - start)")
            }
            time("histogram") { _ = try? statistics.monthHistogram(filters: ranged) }
            for statistic in Statistic.standard {
                time(statistic.id) { _ = count(statistic, filters: ranged, histogram: histogram, statistics: statistics) }
            }
            var unranged = filters
            unranged.dateRange = nil
            time("lens picker (all time)") { _ = try? statistics.groupedCounts(.lensName, filters: unranged) }
            time("lens brands (all time)") { _ = try? statistics.lensBrands(filters: unranged) }
            time("brand order") { _ = try? statistics.brandOrder() }
            time("photo count") { _ = photoCount(store: store, filters: ranged) }
            time("range count") { _ = rangeCount(store: store, filters: ranged, photoCount: 0) }
            time("header coverage") { _ = coverage(store: store, sourceId: sourceId) }
        }
        return lines.joined(separator: "\n")
    }

    /// Something is still being counted for `range`.
    private func loading(_ range: DateRange?) -> Bool {
        countedRange != range || !staleForRange.isEmpty
    }

    /// M36-04: opens a lens's page and waits for it, for the renders and checks.
    func openLensAndWait(_ lens: String) async {
        openLens(lens)
        let limit = ContinuousClock.now + .seconds(10)
        while lensPage?.lens != lens, ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(1)) }
    }

    /// M34-01: a full or range-only load is running (for the interaction timing).
    var timingLoadRunning: Bool { fullLoadRunning }
}
#endif
