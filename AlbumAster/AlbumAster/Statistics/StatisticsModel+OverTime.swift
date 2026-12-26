import AsterCore
import Foundation
import SwiftUI

/// Over time (M23-05): what it counts, and what it draws.
extension StatisticsModel {
    /// The Years statistic, whose bars are Over time's columns.
    nonisolated static let years = Statistic.standard.first { $0.fillsYearGaps }!

    /// What one statistic's Over time was counted from: the statistic by its own key and by
    /// the year or month (the split query with `Dimension.year` or `.month`), and Years' groups
    /// for the same filters, from which the columns come.
    struct OverTimeCounted: Sendable, Equatable {
        /// The dimension the statistic was counted by.
        let dimension: String
        /// `year`, or `month` for a range of 24 months or fewer: as Years is counted.
        let time: String
        let counts: [SplitCount]
        let years: [GroupCount]
    }
    /// The two reads of `countOverTime` run side by side, each writing its own field once.
    private final class OverTimeReads: @unchecked Sendable {
        var counts: [SplitCount] = []
        var years: [GroupCount] = []
    }

    /// Over time for `statistic`: the split query by the time dimension Years is counted by for
    /// these filters (months for a range of 24 months or fewer), and Years' own groups.
    nonisolated static func countOverTime(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                          statistics: Statistics) -> OverTimeCounted {
        let plan = overTimePlan(statistic, filters: filters, histogram: histogram)
        // Years' groups added up from the same counts: one query in all.
        if plan.yearsFromCounts {
            let counts = ReadProblems.read { try statistics.splitCounts(plan.counted, by: plan.time, measure: statistic.measure, filters: plan.filters) } ?? []
            return plan.assemble(counts: counts, years: nil)
        }
        // A statistic that counts only some photos (Phone cameras: phones only) needs Years' own
        // query; the two read side by side (the app's store allows reads at the same time).
        let both = OverTimeReads()
        let problems = ReadProblems.current
        DispatchQueue.concurrentPerform(iterations: 2) { index in ReadProblems.$current.withValue(problems) {
            if index == 0 {
                both.counts = ReadProblems.read { try statistics.splitCounts(plan.counted, by: plan.time, measure: statistic.measure, filters: plan.filters) } ?? []
            } else {
                both.years = ReadProblems.read { try statistics.groupedCounts(plan.time, measure: years.measure, filters: plan.yearsFilters) } ?? []
            }
        } }
        return plan.assemble(counts: both.counts, years: both.years)
    }

    /// M24-03: `countOverTime` as a count ahead does it: the same plan, the same two queries
    /// (`cancellableSplitCounts`, `cancellableGroupedCounts`) and the same assembly, only
    /// cancellable, one after the other at the lowest priority.
    nonisolated static func countOverTimeAhead(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                               statistics: Statistics) async throws -> OverTimeCounted {
        let plan = overTimePlan(statistic, filters: filters, histogram: histogram)
        let counts = try await statistics.cancellableSplitCounts(plan.counted, by: plan.time, measure: statistic.measure, filters: plan.filters)
        if plan.yearsFromCounts { return plan.assemble(counts: counts, years: nil) }
        let years = try await statistics.cancellableGroupedCounts(plan.time, measure: years.measure, filters: plan.yearsFilters)
        return plan.assemble(counts: counts, years: years)
    }

    /// What Over time reads, on demand or ahead: the statistic's dimension and Years' (year
    /// or month) for the filters with no lens, and whether Years' groups add up from the counts.
    struct OverTimePlan: Sendable {
        let counted: AsterCore.Dimension
        let time: AsterCore.Dimension
        /// The statistic's filters: with the lens where it has the picker (M32-03).
        let filters: FilterSet
        /// Years' filters: never a lens, as Years is counted.
        let yearsFilters: FilterSet
        let yearsFromCounts: Bool

        /// Years' groups from the counts when they add up to them, else from their own query.
        func assemble(counts: [SplitCount], years: [GroupCount]?) -> OverTimeCounted {
            OverTimeCounted(dimension: counted.id, time: time.id, counts: counts,
                            years: years ?? Statistics.splitGroups(from: counts, split: time))
        }
    }

    nonisolated static func overTimePlan(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram) -> OverTimePlan {
        var filters = filters
        if !statistic.hasLensPicker { filters.lens = nil }
        var yearsFilters = filters
        yearsFilters.lens = nil
        let counted = dimension(of: statistic, filters: filters, histogram: histogram)
        return OverTimePlan(counted: counted, time: dimension(of: years, filters: yearsFilters, histogram: histogram), filters: filters,
                            yearsFilters: yearsFilters,
                            yearsFromCounts: counted.inclusion == nil && statistic.measure == years.measure && filters.lens == nil)
    }

    /// A statistic's groups with its Over time: the bars added up from the over-time counts
    /// (`Statistics.groups(from:)`, the same numbers as `groupedCounts`), so the grid and the
    /// list always agree and a re-count while a handle moves is one query for the chart.
    nonisolated static func countWithOverTime(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                              statistics: Statistics) -> ((groups: [GroupCount], dimension: String), OverTimeCounted) {
        let counted = countOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
        var unlensed = filters
        if !statistic.hasLensPicker { unlensed.lens = nil }
        let dimension = dimension(of: statistic, filters: unlensed, histogram: histogram)
        return ((Statistics.groups(from: counted.counts, dimension: dimension), dimension.id), counted)
    }

    /// The statistic is drawn over time: chosen, and no split on.
    func showsOverTime(_ statistic: Statistic) -> Bool { shownStyle(for: statistic) == .overTime }

    /// M23-05: Over time chosen for the statistic showing (here, on another source's screen,
    /// or by None turning a split off), counted if it is not yet.
    func countOverTimeIfNeeded() async {
        let statistic = selected
        guard showsOverTime(statistic), overTimeCounted[statistic.id] == nil, !groups.isEmpty else { return }
        // M24-03: counted ahead for these filters: drawn from that, with no query.
        if let ready = overTimeAhead(for: statistic) {
            withAnimation(Self.change) { landOverTime(ready, for: statistic) }
            return
        }
        let mine = serial
        let store = store, filters = filters, histogram = histogram
        let problems = ReadProblems()
        let (counted, overTime) = await Self.counting(problems) {
            Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: Statistics(store: store))
        }.value
        guard mine == serial, filters == self.filters, showsOverTime(statistic), overTimeCounted[statistic.id] == nil else { return }
        note(problems)
        withAnimation(Self.change) {
            groups[statistic.id] = counted.groups
            countedBy[statistic.id] = counted.dimension
            overTimeCounted[statistic.id] = overTime
        }
    }

    /// Over time counted (on demand or ahead) for the filters showing, drawn: its bars added up
    /// from its counts, as `countWithOverTime` gives them.
    func landOverTime(_ counted: OverTimeCounted, for statistic: Statistic) {
        var unlensed = filters
        if !statistic.hasLensPicker { unlensed.lens = nil }
        let dimension = Self.dimension(of: statistic, filters: unlensed, histogram: histogram)
        groups[statistic.id] = Statistics.groups(from: counted.counts, dimension: dimension)
        countedBy[statistic.id] = dimension.id
        overTimeCounted[statistic.id] = counted
    }

    /// The grid of the statistic drawn over time, lined up with its bars; `nil` when it is not
    /// drawn over time, or until it is counted.
    func overTimeSummary(for statistic: Statistic) -> OverTimeSummary? {
        guard overTimeReady(statistic), let counted = overTimeCounted[statistic.id], let (_, summary) = summarised(statistic) else { return nil }
        // Years summarised as Years is: the same folding, gaps, Earlier and months.
        let byMonth = counted.time == Dimension.month.id
        let years = StatisticSummary(groups: counted.years, statistic: byMonth ? Self.years.byMonth() : Self.years, chart: .bar,
                                     timeAxis: timeAxis(for: Self.years, byMonth: byMonth))
        // M32-05: Apertures is counted in thirds; its grid has one row per whole stop.
        let counts = statistic.id == "apertures" ? ApertureScale.byWholeStop(counted.counts)
            : statistic.id == "stopsDown" ? StopsDown.byWholeStop(counted.counts) : counted.counts
        return OverTimeSummary(summary: summary, years: years, counts: counts)
    }

    /// Over time is shown and its counts are there for the bars showing.
    func overTimeReady(_ statistic: Statistic) -> Bool {
        showsOverTime(statistic) && overTimeCounted[statistic.id].map { $0.dimension == countedBy[statistic.id] } == true
    }

    /// With a range, Years folds only what lies before the track, and by month fills the whole
    /// range (M14-02). Also the time axis of Over time's columns (M23-05).
    func timeAxis(for statistic: Statistic, byMonth: Bool) -> TimeAxis? {
        guard statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start else { return nil }
        return TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }
}
