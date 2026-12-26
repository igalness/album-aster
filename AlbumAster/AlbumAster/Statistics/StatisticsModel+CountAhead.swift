import AsterCore
import Foundation
import SwiftUI

/// Counting ahead (M21-00b): the choices of the statistic showing, before they are made.
extension StatisticsModel {
    /// The count ahead of `split` for `statistic`, if it is for the filters and bars showing.
    func countedAhead(_ split: Split, for statistic: Statistic) -> SplitCounted? {
        guard aheadStatistic == statistic.id, aheadFilters == filters, !dragging, let counted = ahead[split.id],
              counted.dimension == countedBy[statistic.id], !staleForRange.contains(statistic.id) else { return nil }
        return counted
    }

    /// Over time counted ahead for `statistic`, if it is for the filters and bars showing.
    func overTimeAhead(for statistic: Statistic) -> OverTimeCounted? {
        guard aheadStatistic == statistic.id, aheadFilters == filters, !dragging, let counted = aheadOverTime,
              counted.dimension == countedBy[statistic.id] else { return nil }
        return counted
    }

    /// Keeps a split's count for the filters showing beside what was counted ahead.
    func keepAhead(_ counted: SplitCounted, for statistic: Statistic) {
        guard aheadStatistic == statistic.id, aheadFilters == filters, !dragging, counted.dimension == countedBy[statistic.id],
              !staleForRange.contains(statistic.id) else { return }
        ahead[counted.split] = counted
    }

    /// Cancels a count ahead and forgets what it counted: the statistic, the source, the
    /// lens or the committed range changed, a handle moves, or a scan refreshes the chart.
    func discardAhead() {
        aheadTask?.cancel()
        aheadTask = nil
        aheadSerial += 1
        ahead = [:]
        aheadOverTime = nil
        aheadStatistic = nil
        aheadFilters = nil
    }

    /// Counts the allowed splits of the statistic showing for the filters showing, one at a
    /// time, off the main thread at the lowest priority, once its plain chart is there.
    /// Each count is `countSplit`'s own query, so choosing one then gives exactly what
    /// counting it on demand gives.
    func countAhead() {
        guard countsAhead, isOnScreen, !dragging, !fullLoadRunning, !isPartial, !scanInProgress else { return }
        // M29-03: My gear, counted once for the sources (its range and statistic play no part),
        // so the tab draws at once.
        if !groups.isEmpty { gear.countAhead(filters: filters) }
        if selected.id == "lenses" { countKnownLensesAhead() }
        guard aheadTask == nil else { return }
        let statistic = selected
        guard groups[statistic.id] != nil, countedBy[statistic.id] != nil, !staleForRange.contains(statistic.id) else { return }
        // A chosen split still being counted is the chart being drawn: its count calls this when it lands.
        let chosen = split(for: statistic)
        if let chosen, splitCounted[statistic.id]?.split != chosen.id { return }
        if aheadStatistic != statistic.id || aheadFilters != filters {
            ahead = [:]
            aheadOverTime = nil
            aheadStatistic = statistic.id
            aheadFilters = filters
        }
        // The chosen split is counted with the chart, or on demand right now: kept, not counted again.
        if let counted = splitCounted[statistic.id], counted.dimension == countedBy[statistic.id], ahead[counted.split] == nil {
            ahead[counted.split] = counted
        }
        // M24-03: Over time, where the statistic has it and it is not the chart showing; counted
        // on demand already for these filters, it is kept.
        if aheadOverTime == nil, let counted = overTimeCounted[statistic.id], counted.dimension == countedBy[statistic.id],
           countedRange == filters.dateRange {
            aheadOverTime = counted
        }
        let overTime = statistic.hasOverTime && !showsOverTime(statistic) && aheadOverTime == nil
        let missing = statistic.splits.filter { ahead[$0.id] == nil && $0 != chosen }
        guard overTime || !missing.isEmpty else { return }
        let store = store, filters = filters, histogram = histogram, mine = aheadSerial
        aheadTask = Task.detached(priority: .background) { [weak self] in
            let statistics = Statistics(store: store)
            // Over time first: the switch's third choice is one click away.
            if overTime {
                guard !Task.isCancelled,
                      let counted = try? await Self.countOverTimeAhead(statistic, filters: filters, histogram: histogram,
                                                                       statistics: statistics) else { return }
                await self?.landOverTimeAhead(counted, statistic: statistic, filters: filters, serial: mine)
            }
            for split in missing {
                guard !Task.isCancelled,
                      let counted = try? await Self.countSplitAhead(statistic, split: split, filters: filters, histogram: histogram,
                                                                    statistics: statistics) else { return }
                await self?.landAhead(counted, statistic: statistic, filters: filters, serial: mine)
            }
            await self?.aheadEnded(serial: mine)
        }
    }

    private func landAhead(_ counted: SplitCounted, statistic: Statistic, filters: FilterSet, serial: Int) {
        guard serial == aheadSerial, filters == self.filters, aheadStatistic == statistic.id else { return }
        ahead[counted.split] = counted
        // Chosen while it was being counted ahead, and not counted on demand yet: drawn now.
        if splitChoice(statistic.id) == counted.split, splitCounted[statistic.id] == nil, counted.dimension == countedBy[statistic.id] {
            withAnimation(Self.change) { splitCounted[statistic.id] = counted }
        }
    }

    private func landOverTimeAhead(_ counted: OverTimeCounted, statistic: Statistic, filters: FilterSet, serial: Int) {
        guard serial == aheadSerial, filters == self.filters, aheadStatistic == statistic.id else { return }
        aheadOverTime = counted
        // Chosen while it was being counted ahead, and not counted on demand yet: drawn now.
        if showsOverTime(statistic), overTimeCounted[statistic.id] == nil, counted.dimension == countedBy[statistic.id] {
            withAnimation(Self.change) { landOverTime(counted, for: statistic) }
        }
    }

    private func aheadEnded(serial: Int) {
        guard serial == aheadSerial else { return }
        aheadTask = nil
    }

    #if DEBUG
    /// The count ahead has finished for the statistic showing: every allowed split is counted.
    var aheadFinished: Bool {
        let chosen = split(for: selected)
        return aheadTask == nil && aheadStatistic == selected.id && aheadFilters == filters
            && selected.splits.allSatisfy { ahead[$0.id] != nil || $0 == chosen }
            && (!selected.hasOverTime || showsOverTime(selected) || aheadOverTime != nil)
    }
    /// What was counted ahead of Over time for the statistic showing, for the checks.
    func aheadOverTimeCount() -> OverTimeCounted? { overTimeAhead(for: selected) }
    /// What was counted ahead of `split` for the statistic showing, for the checks.
    func aheadCount(of split: Split) -> SplitCounted? { countedAhead(split, for: selected) }
    #endif
}
