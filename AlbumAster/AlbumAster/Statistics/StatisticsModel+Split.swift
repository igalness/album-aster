import AsterCore
import Foundation
import SwiftUI

/// Split by: the choice, and counting it.
extension StatisticsModel {
    /// M19-04: the split chosen for each statistic, by statistic id: its split's id. Held
    /// beside the one `FilterSet`, not in it: a split narrows nothing, it only divides
    /// each bar. Years and Years by month are one statistic and share one split.
    /// M20-04: remembered in the app's settings beside the pie or bars choice
    /// (`split.<statistic id>`), for every source, between launches; Reset forgets it.
    func splitChoice(_ id: String) -> String? {
        _ = revision
        return defaults.string(forKey: "split.\(id)")
    }

    /// What one split was counted from: by which split and dimension, so a count for
    /// another split or for Years by year never lands under Years by month.
    struct SplitCounted: Sendable, Equatable {
        let split: String
        let dimension: String
        let counts: [SplitCount]
        let order: SeriesOrder
    }

    /// The split chosen for `statistic`, if it allows one.
    func split(for statistic: Statistic) -> Split? {
        // A stored split the statistic no longer allows is ignored.
        guard let id = splitChoice(statistic.id) else { return nil }
        return statistic.splits.first { $0.id == id }
    }

    /// Chooses a split for `statistic`, or none, and counts it.
    func setSplit(_ split: Split?, for statistic: Statistic) {
        splitListOpen = false
        guard split == nil || statistic.splits.contains(split!) else { return }
        guard self.split(for: statistic) != split else { return }
        if let split { defaults.set(split.id, forKey: "split.\(statistic.id)") } else { defaults.removeObject(forKey: "split.\(statistic.id)") }
        // M21-00b: the split being left, counted for the filters showing, is kept with what
        // was counted ahead, so choosing it again draws at once too.
        if let left = splitCounted[statistic.id] { keepAhead(left, for: statistic) }
        splitCounted[statistic.id] = nil
        revision += 1
        // M23-05: None brings back the remembered kind; Over time is counted if it is not yet.
        guard let split else {
            Task { await countOverTimeIfNeeded() }
            return
        }
        // M21-00b: counted ahead for these filters: drawn from that, with no query.
        if let ready = countedAhead(split, for: statistic) {
            withAnimation(Self.change) { splitCounted[statistic.id] = ready }
            return
        }
        Task { await countSplit(of: statistic) }
    }

    /// M20-04: the split remembered for the statistic showing, counted if it is not yet:
    /// it may have been chosen on another source's screen, or before this one was loaded.
    func countSplitIfNeeded() async {
        let statistic = selected
        guard let split = split(for: statistic), splitCounted[statistic.id]?.split != split.id, !groups.isEmpty else { return }
        await countSplit(of: statistic)
    }

    /// Chooses a split and waits until it is counted: for rendering and checks.
    func applySplit(_ split: Split?, for statistic: Statistic) async {
        setSplit(split, for: statistic)
        await countSplit(of: statistic)
    }

    /// The splits chosen, as splits, for counting off the main thread.
    var chosenSplits: [String: Split] {
        Dictionary(uniqueKeysWithValues: Statistic.standard.compactMap { statistic in split(for: statistic).map { (statistic.id, $0) } })
    }

    /// Counts the chosen split of `statistic` for the filters as they are.
    private func countSplit(of statistic: Statistic) async {
        guard let split = split(for: statistic) else { return }
        if splitCounted[statistic.id]?.split == split.id { return }
        let mine = serial
        let store = store, filters = filters, histogram = histogram
        let problems = ReadProblems()
        let counted = await Self.counting(problems) {
            Self.countSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: Statistics(store: store))
        }.value
        guard mine == serial, filters == self.filters, splitChoice(statistic.id) == split.id else { return }
        note(problems)
        // Counted ahead meanwhile: the same numbers, already showing.
        if splitCounted[statistic.id] == nil { withAnimation(Self.change) { splitCounted[statistic.id] = counted } }
        countAhead()
    }

    /// A statistic's groups and, with a split, its split counts. With a split the bars
    /// are added up from the split counts (`Statistics.groups(from:)`, the same numbers
    /// as `groupedCounts`), so a re-count while a handle moves is one query, not two.
    nonisolated static func countWithSplit(_ statistic: Statistic, split: Split?, filters: FilterSet, histogram: MonthHistogram,
                                           statistics: Statistics, order: SeriesOrder? = nil)
        -> ((groups: [GroupCount], dimension: String), SplitCounted?) {
        guard let split else { return (count(statistic, filters: filters, histogram: histogram, statistics: statistics), nil) }
        let counted = countSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: statistics, order: order)
        var unlensed = filters
        if !statistic.hasLensPicker { unlensed.lens = nil }
        let dimension = dimension(of: statistic, filters: unlensed, histogram: histogram)
        return ((Statistics.groups(from: counted.counts, dimension: dimension), dimension.id), counted)
    }

    /// The split query and, unless one is given (between the ticks of a drag the order
    /// is kept, so nothing changes colour), the series order, by the dimension the
    /// statistic is counted by. The series order honours the range (M20-00c) and is
    /// added up from the split counts (M20-07); each bar's own needs none.
    nonisolated static func countSplit(_ statistic: Statistic, split: Split, filters: FilterSet, histogram: MonthHistogram,
                                       statistics: Statistics, order: SeriesOrder? = nil) -> SplitCounted {
        let (dimension, filters) = splitQuery(statistic, filters: filters, histogram: histogram)
        let counts = ReadProblems.read { try statistics.splitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters) } ?? []
        return splitCounted(statistic, split: split, dimension: dimension, counts: counts, order: order)
    }

    /// M21-00b: `countSplit` as a count ahead does it: the same query, the same filters and
    /// the same assembly, only cancellable, so it stops mid-query when it is no longer wanted.
    nonisolated static func countSplitAhead(_ statistic: Statistic, split: Split, filters: FilterSet, histogram: MonthHistogram,
                                            statistics: Statistics) async throws -> SplitCounted {
        let (dimension, filters) = splitQuery(statistic, filters: filters, histogram: histogram)
        let counts = try await statistics.cancellableSplitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
        return splitCounted(statistic, split: split, dimension: dimension, counts: counts, order: nil)
    }

    /// The dimension a split of `statistic` is counted by, and its filters: the lens only on Focal lengths.
    nonisolated private static func splitQuery(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram)
        -> (AsterCore.Dimension, FilterSet) {
        var filters = filters
        if !statistic.hasLensPicker { filters.lens = nil }
        return (dimension(of: statistic, filters: filters, histogram: histogram), filters)
    }

    nonisolated static func splitCounted(_ statistic: Statistic, split: Split, dimension: AsterCore.Dimension,
                                                 counts: [SplitCount], order: SeriesOrder?) -> SplitCounted {
        let none = SeriesOrder(values: [], unknown: 0)
        guard statistic.splitRule(split) == .sharedSeries else {
            return SplitCounted(split: split.id, dimension: dimension.id, counts: counts, order: none)
        }
        // M20-07: the order for the range is added up from the split counts (the same photos), so
        // choosing a split or letting go of a handle costs one query, like a tick of a drag.
        let order = order ?? SeriesOrder(counts: counts)
        return SplitCounted(split: split.id, dimension: dimension.id, counts: counts, order: order)
    }

    /// The statistic's split numbers, lined up with its bars (M19-04); `nil` with no
    /// split, or until the split is counted for the bars showing.
    func splitSummary(for statistic: Statistic) -> SplitSummary? {
        guard let split = split(for: statistic), let counted = splitCounted[statistic.id], counted.split == split.id,
              counted.dimension == countedBy[statistic.id], let (summarisedBy, summary) = summarised(statistic) else { return nil }
        #if DEBUG
        return TickProbe.measure("split summary") { SplitSummary(statistic: summarisedBy, summary: summary, counts: counted.counts, order: counted.order, split: split) }
        #else
        return SplitSummary(statistic: summarisedBy, summary: summary, counts: counted.counts, order: counted.order, split: split)
        #endif
    }
}
