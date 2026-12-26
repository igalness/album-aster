import AsterCore
import Foundation
import SwiftUI

/// The numbers behind the statistics screen for one source: grouped counts
/// for every statistic, worked out off the main thread, plus which statistic
/// and chart style are showing and what the pointer is over.
///
/// Everything that narrows the numbers lives in one `FilterSet` (M14-03): the
/// source, the lens picked on Focal lengths and the date range.
@MainActor @Observable
final class StatisticsModel {
    let store: MediaStore
    /// One source, or `nil` for all sources: which screen this is.
    let sourceId: Int64?
    let sourceName: String
    /// The invented sample library: every screen says so (M6-02).
    let isSample: Bool
    private(set) var photoCount = 0

    var selected: Statistic {
        // While results grow, a statistic is counted afresh when it is picked.
        didSet {
            guard selected != oldValue else { return }
            // M36-04: another view leaves a lens's page; Lenses comes back to its list.
            dropLensPage()
            // M32-03: the picked lens is shared by the views with the lens picker; any other clears it.
            if !selected.hasLensPicker, filters.lens != nil { lens = nil }
            // M32-02: tab 04 opens on the view used last.
            if StripTab.lenses.contains(.statistic(selected)) { defaults.set(selected.id, forKey: Self.lensViewKey) }
            // M29-00a: another statistic's list starts at its top.
            smallerScroll = nil
            // M21-00b: what was counted ahead was for the statistic that was showing.
            discardAhead()
            Task { await countSplitIfNeeded() }
            // M23-05: Over time remembered for it, and not counted for these filters yet.
            Task { await countOverTimeIfNeeded() }
            if isPartial { Task { await refreshLive() } }
            // M15-00: counted for an older range; count it now rather than show old numbers.
            // M20-00c: opening a statistic commits the range for it, series order included.
            else if staleForRange.contains(selected.id) { Task { await recountForRange(keepOrder: false) } }
            // M21-00b: its plain chart is there now: count its splits ahead.
            else { countAhead() }
        }
    }
    /// M28-04: My gear, the ninth place on the strip, is showing. `selected` stays the statistic
    /// last shown, with its range, split and chart kind, for the other tabs.
    var showsGear = false
    /// The place on the strip: a statistic, or My gear.
    var place: StripPlace {
        get { showsGear ? .gear : .statistic(selected) }
        set {
            // M36-04: choosing a view, Lenses itself too, leaves a lens's page.
            closeLensPage()
            switch newValue {
            case .gear:
                // M32-03: another tab clears the picked lens.
                if filters.lens != nil { lens = nil }
                showsGear = true
            case .statistic(let statistic):
                showsGear = false
                selected = statistic
            }
        }
    }

    /// M32-02: the strip's tab showing.
    var tab: StripTab { StripTab.tab(of: place) }

    /// M32-02: opens a tab of the strip (a click on it, or Command-1 to Command-7). 04 Lenses
    /// opens on the view used last, Lenses on a first launch; already on it, it stays on its view.
    func open(_ tab: StripTab) {
        // M36-04: from a lens's page, the tab it is on goes back to the list.
        if tab == self.tab { closeLensPage() }
        guard tab != self.tab || !tab.hasViews else { return }
        place = tab.hasViews ? lastLensView : tab.places[0]
    }

    /// The view of 04 Lenses used last, remembered in the settings (`lensesTab.view`) for every
    /// source and between launches; Reset forgets it. Lenses until one is chosen.
    var lastLensView: StripPlace {
        _ = revision
        let id = defaults.string(forKey: Self.lensViewKey)
        return StripTab.lenses.places.first { $0.id == id } ?? StripTab.lenses.places[0]
    }
    nonisolated static let lensViewKey = "lensesTab.view"
    /// My gear's list and pick for this source.
    @ObservationIgnored private(set) lazy var gear = GearModel(store: store, defaults: defaults)

    /// The key under the pointer, in the list or the chart.
    var hoveredKey: String?
    /// The split segment or legend item under the pointer (M20-02).
    var hoveredSegment: HoveredSegment?
    /// M24-02: Over time's column under the pointer (a cell or a column name), by key.
    var hoveredColumn: String?
    /// M24-02: the hovered cell's numbers, "2023 · 1,204 · 31%", for its row in the list.
    var hoveredCellLine: String?
    /// A range handle has keyboard focus (M17-03): the arrows and the first Escape are its.
    var handleFocused = false
    /// The lens list is open (M17-03): the first Escape closes it.
    var lensListOpen = false
    /// The Split by list is open (M19-04): the first Escape closes it, like the lens list.
    var splitListOpen = false
    /// The Saved list is open (M25-03): the first Escape closes it, like the lens list.
    var savedListOpen = false
    /// Something on the screen holds the keys, so Left and Right do not change statistic.
    var keysHeld: Bool { handleFocused || lensListOpen || splitListOpen || savedListOpen }
    /// A list is open over the screen: the lens, Split by or Saved list.
    var listOpen: Bool { lensListOpen || splitListOpen || savedListOpen }

    /// The source, lens and date range every count is made with. For All
    /// sources the source IDs are refreshed at every load, as sources come and go.
    private(set) var filters: FilterSet

    /// One lens for the statistics with the lens picker (Focal lengths; M32-03: Apertures too),
    /// shared by them; `nil` is all lenses.
    var lens: String? {
        get { filters.lens }
        set {
            guard newValue != filters.lens else { return }
            filters.lens = newValue
            discardAhead()
            Task { await loadLensStatistics() }
        }
    }

    /// The lens a statistic is counted with: the picked one, only where it has the picker.
    func pickedLens(for statistic: Statistic) -> String? { statistic.hasLensPicker ? lens : nil }

    /// The date range (M14-03); `nil` is all time.
    var dateRange: DateRange? { filters.dateRange }

    /// M19-04: the split chosen for each statistic, by statistic id: its split's id. Held
    /// beside the one `FilterSet`, not in it: a split narrows nothing, it only divides
    /// each bar. Years and Years by month are one statistic and share one split.
    /// M20-04: remembered in the app's settings beside the pie or bars choice
    /// (`split.<statistic id>`), for every source, between launches; Reset forgets it.
    private func splitChoice(_ id: String) -> String? {
        _ = revision
        return defaults.string(forKey: "split.\(id)")
    }
    /// Each split statistic's split counts and series order, as last counted with its groups.
    private var splitCounted: [String: SplitCounted] = [:]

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
    private var chosenSplits: [String: Split] {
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

    nonisolated private static func splitCounted(_ statistic: Statistic, split: Split, dimension: AsterCore.Dimension,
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
    // MARK: over time (M23-05)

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
    /// Each statistic drawn over time, as last counted with its groups.
    private var overTimeCounted: [String: OverTimeCounted] = [:]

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

    /// Photos inside the range, from Years' groups counted for Over time: the same numbers
    /// as `rangeCount(store:filters:photoCount:)`, without its query.
    nonisolated static func rangeCount(_ overTime: OverTimeCounted, filters: FilterSet, photoCount: Int) -> Int {
        guard filters.dateRange != nil else { return photoCount }
        return overTime.years.reduce(0) { $0 + Int($1.value) }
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
    private func landOverTime(_ counted: OverTimeCounted, for statistic: Statistic) {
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
    private func overTimeReady(_ statistic: Statistic) -> Bool {
        showsOverTime(statistic) && overTimeCounted[statistic.id].map { $0.dimension == countedBy[statistic.id] } == true
    }

    // MARK: counting ahead (M21-00b)

    /// The model whose statistics are on screen: only it counts ahead. Set by the window;
    /// the models warmed in the background for other sources never do.
    var isOnScreen = false {
        didSet {
            guard isOnScreen != oldValue else { return }
            // M36-04: the screen never comes back on a lens's page.
            if isOnScreen { countAhead() } else { discardAhead(); closeLensPage() }
        }
    }
    /// Off to time the plain chart without counting ahead.
    @ObservationIgnored var countsAhead = true
    /// The allowed splits of the statistic showing, counted ahead in the background, by split
    /// id, for `aheadFilters`. Choosing one draws from it.
    /// None of it is drawn, so views do not observe it.
    @ObservationIgnored private var ahead: [String: SplitCounted] = [:]
    /// M24-03: the statistic's Over time, counted ahead beside its splits for `aheadFilters`.
    @ObservationIgnored private var aheadOverTime: OverTimeCounted?
    @ObservationIgnored private var aheadStatistic: String?
    @ObservationIgnored private var aheadFilters: FilterSet?
    @ObservationIgnored private var aheadTask: Task<Void, Never>?
    /// Bumped at every discard, so a count from before never lands.
    @ObservationIgnored private var aheadSerial = 0
    /// A range handle is being dragged: nothing is counted ahead until it is let go.
    @ObservationIgnored private var dragging = false
    /// A full load is running: counting ahead waits for its end.
    @ObservationIgnored private var fullLoadRunning = false

    /// The count ahead of `split` for `statistic`, if it is for the filters and bars showing.
    private func countedAhead(_ split: Split, for statistic: Statistic) -> SplitCounted? {
        guard aheadStatistic == statistic.id, aheadFilters == filters, !dragging, let counted = ahead[split.id],
              counted.dimension == countedBy[statistic.id], !staleForRange.contains(statistic.id) else { return nil }
        return counted
    }

    /// Over time counted ahead for `statistic`, if it is for the filters and bars showing.
    private func overTimeAhead(for statistic: Statistic) -> OverTimeCounted? {
        guard aheadStatistic == statistic.id, aheadFilters == filters, !dragging, let counted = aheadOverTime,
              counted.dimension == countedBy[statistic.id] else { return nil }
        return counted
    }

    /// Keeps a split's count for the filters showing beside what was counted ahead.
    private func keepAhead(_ counted: SplitCounted, for statistic: Statistic) {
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

    /// The range as last chosen and remembered for this source (M14-05), open
    /// ends kept open. Each load clamps it to the track as it is then.
    private var chosenRange: DateRange?
    private let rangeMemory: DateRangeMemory

    private(set) var groups: [String: [GroupCount]] = [:]
    /// The dimension each statistic's groups were counted by: Years is counted
    /// by month or by year depending on the range.
    private var countedBy: [String: String] = [:]
    private(set) var lensBrands: [String: String] = [:]
    /// Clean brands, largest first: the order brand colours are handed out in.
    private(set) var brandOrder: [String] = []
    /// Photos per month over the source, for the range's track. Ignores the
    /// lens and the range, so it never changes while a handle moves.
    private(set) var histogram = MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
    /// Photos inside the range: the band's count. Equal to `photoCount` with no range.
    private(set) var rangeCount = 0
    /// The range `rangeCount` was counted for (M15-00). The band's label shows
    /// this range with that count, so the two never disagree on screen, even
    /// while the count for a newer range is still being made.
    private(set) var countedRange: DateRange?
    /// Statistics whose groups were counted for an older range: each is counted
    /// again as soon as it is picked, before the full reload lands (M15-00).
    private var staleForRange: Set<String> = []
    /// Bumped whenever the range moves, so a load started for an older range
    /// does not land on top of a newer one.
    private var rangeGeneration = 0
    /// Set by the window while a scan that feeds this view is still running.
    var scanInProgress = false {
        didSet {
            guard scanInProgress != oldValue else { return }
            forgetKnownLenses()
            scanInProgress ? discardAhead() : countAhead()
        }
    }
    /// Set by the window while this view's results are still growing (a first
    /// scan, or Apple Photos pass two): the photo count reads "so far" (M10-01).
    var isPartial = false {
        didSet { if isPartial != oldValue { isPartial ? discardAhead() : countAhead() } }
    }
    /// Sources in the store; none means nothing has been scanned yet.
    private(set) var sourceCount = 0

    /// A range is set and the statistic has no photos inside it (M14-04).
    func isEmptyRange(_ summary: StatisticSummary) -> Bool {
        filters.dateRange != nil && summary.total + summary.unknown == 0 && sourceCount > 0
    }

    /// Photos with no date, which are outside every range: the line under the totals.
    var undatedOutside: Int? {
        filters.dateRange != nil && histogram.undated > 0 ? histogram.undated : nil
    }

    /// M40-06: the last count could not read the store, so nothing drawn does not mean no photos.
    private(set) var readFailed = false

    /// Runs `work` off the main thread, noting in `problems` every read of the store that fails.
    nonisolated private static func counting<T: Sendable>(_ problems: ReadProblems, _ work: @escaping @Sendable () -> T) -> Task<T, Never> {
        Task.detached(priority: .userInitiated) { ReadProblems.$current.withValue(problems, operation: work) }
    }

    private func note(_ problems: ReadProblems) {
        if readFailed != !problems.isEmpty { readFailed = !problems.isEmpty }
        for problem in problems.descriptions.prefix(1) {
            FileHandle.standardError.write(Data("Album Aster: a count could not read the store: \(problem)\n".utf8))
        }
    }

    /// Why a chart has nothing to draw, in plain words.
    func emptyReason(for statistic: Statistic, summary: StatisticSummary? = nil) -> String {
        if readFailed { return "These numbers could not be read. Quit Album Aster and open it again." }
        if let summary, isEmptyRange(summary), !scanInProgress {
            if lens != nil, statistic.hasLensPicker { return "No photos with this lens in this range." }
            if statistic.id == "phoneCameras", rangeCount > 0 { return "None of the photos in this range were taken with a phone." }
            return "No photos in this range"
        }
        if sourceCount == 0 { return "No source yet. Add a Lightroom library, Apple Photos or a folder on the sources screen." }
        if scanInProgress { return "Still scanning. This chart fills in when the scan has read the photos." }
        if lens != nil, statistic.id == "focalLengths" { return "No photos with this lens have a focal length." }
        if lens != nil, statistic.id == "apertures" { return "No photos with this lens record an aperture." }
        if lens != nil, statistic.id == "stopsDown" { return "No photos with this lens have an aperture and a known maximum." }
        if statistic.id == "phoneCameras" { return "No photos here were taken with a phone." }
        // M32-05: with all lenses Apertures leaves phones and tablets out.
        if statistic.id == "apertures", let summary, summary.leftOut > 0, summary.unknown == 0 {
            return "Every photo here was taken with a phone or a tablet. Pick one of its lenses to see its apertures."
        }
        if statistic.id == "stopsDown", let summary, summary.leftOut > 0, summary.unknown == 0 {
            return "Every photo here was taken with a phone or a tablet, always wide open. Pick one of its lenses to see it."
        }
        let field = switch statistic.id {
        case "brands": "a camera brand"
        case "cameras": "a camera model"
        case "lenses": "a lens name"
        case "focalRanges", "focalLengths": "a focal length"
        case "apertures": "an aperture"
        case "stopsDown": "an aperture and a known maximum for its lens"
        case "years": "a capture date"
        default: "a location"
        }
        return "None of these photos records \(field)."
    }

    /// Apple Photos header coverage when this view includes Apple Photos.
    private(set) var headerCoverage: ApplePhotosHeaderPass.Coverage?

    /// A note for statistics that need file headers while some Apple Photos have none.
    func headerNote(for statistic: Statistic) -> String? {
        guard let coverage = headerCoverage, coverage.withDetails < coverage.photos,
              ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "focalLengths", "apertures", "stopsDown"].contains(statistic.id) else { return nil }
        var note = "Apple Photos camera details for \(coverage.withDetails.formatted()) of \(coverage.photos.formatted()) photos"
        if coverage.notLocal > 0 { note += " · \(coverage.notLocal.formatted()) are in iCloud and not read yet" }
        if coverage.pending > 0 { note += " · still reading" }
        return note
    }

    /// Every lens of the source, largest first, for the lens picker.
    private(set) var lenses: [GroupCount] = []

    private let defaults: UserDefaults

    /// `photoCount` is the count the sources screen already knows, shown until the load confirms it.
    init(store: MediaStore, sourceId: Int64?, sourceName: String, isSample: Bool = false, photoCount: Int = 0,
         selected: Statistic = Statistic.standard[0], defaults: UserDefaults = .standard) {
        self.store = store
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.isSample = isSample
        self.photoCount = photoCount
        self.rangeCount = photoCount
        self.selected = selected
        self.defaults = defaults
        filters = FilterSet(sourceIds: sourceId.map { [$0] })
        rangeMemory = DateRangeMemory(defaults: defaults)
        chosenRange = rangeMemory.range(for: sourceId)
    }

    private var loading: Task<Void, Never>?

    /// Loads once; later calls wait for the same load. Used to warm the cache.
    func loadIfNeeded() async {
        if let loading { return await loading.value }
        let task = Task { await load() }
        loading = task
        await task.value
    }

    /// One source, or all sources except the sample library.
    nonisolated private static func sources(store: MediaStore, sourceId: Int64?) -> Set<Int64> {
        if let sourceId { return [sourceId] }
        return ReadProblems.read { try FilterSet.allSources(in: store) }?.sourceIds ?? []
    }

    /// Every full load takes a number. A load, re-count or lens change keeps
    /// its results only if no newer load started meanwhile, so a slow
    /// re-count never lands on top of the reload at the end of a scan.
    private var serial = 0
    /// The same for re-counts among themselves.
    private var liveSerial = 0

    /// The dimension `statistic` is counted by with `filters` on `histogram`:
    /// Years by month for a range of 24 months or fewer (M14-02).
    nonisolated static func dimension(of statistic: Statistic, filters: FilterSet, histogram: MonthHistogram) -> AsterCore.Dimension {
        if statistic.fillsYearGaps, let range = filters.dateRange, range.showsMonths(in: histogram) { return .month }
        return statistic.dimension(lens: statistic.hasLensPicker ? filters.lens : nil)
    }

    /// What one statistic's count needs: the groups, by its dimension, with the
    /// lens only where it applies.
    nonisolated private static func count(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                          statistics: Statistics) -> (groups: [GroupCount], dimension: String) {
        var filters = filters
        if !statistic.hasLensPicker { filters.lens = nil }
        let dimension = dimension(of: statistic, filters: filters, histogram: histogram)
        let groups = ReadProblems.read { try statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters) } ?? []
        return (groups, dimension.id)
    }

    /// Photos inside the range: every dated photo in it, of every kind counted.
    nonisolated private static func rangeCount(store: MediaStore, filters: FilterSet, photoCount: Int) -> Int {
        guard filters.dateRange != nil else { return photoCount }
        var filters = filters
        filters.lens = nil
        return (ReadProblems.read { try Statistics(store: store).groupedCounts(.year, filters: filters) } ?? []).reduce(0) { $0 + Int($1.value) }
    }

    /// Loads every statistic, the one showing first. Safe to await before
    /// rendering. Also the reload when a scan ends or a range is let go: the
    /// selected statistic, chart style and lens stay, and the change is animated.
    func load() async { await load(rangeOnly: false) }

    /// `rangeOnly`: only the range moved (M15-00), so what never depends on it
    /// (the lens picker, lens and brand colours, camera-details coverage, the
    /// number of sources) is kept rather than counted again.
    private func load(rangeOnly: Bool) async {
        serial += 1
        let mine = serial
        // M21-00b: the sources may have changed (a scan ended); count ahead again once it is all counted.
        discardAhead()
        fullLoadRunning = true
        let store = store, sourceId = sourceId
        let problems = ReadProblems()
        let ids = await Self.counting(problems) { Self.sources(store: store, sourceId: sourceId) }.value
        guard mine == serial else { return }
        filters.sourceIds = ids
        // M28-04: a scan or a source changed what My gear counts. M29-03: what it shows stays
        // until it is counted again, ahead at the end of this load or on opening the tab.
        if !rangeOnly { gear.sourcesChanged(); forgetKnownLenses() }
        let filters = filters, chosen = chosenRange
        let first = selected
        let firstSplit = split(for: first), splits = chosenSplits
        // M23-05: the statistics drawn over time, counted with their grids.
        let overTimes = Set(Statistic.standard.filter(showsOverTime).map(\.id))
        let firstLoad = groups.isEmpty
        let generation = rangeGeneration
        // M15-00: the statistic on screen and the band's count first, so the chart and
        // the label move together at once; then everything else. On a first load the
        // brand ranking comes too, so the chart draws in its colours.
        let quick = await Self.counting(problems) { () -> Quick in
            let statistics = Statistics(store: store)
            // Brand colours come from the ranking of all real sources together, so a
            // brand has one colour whichever source is open.
            let allBrands = firstLoad ? ReadProblems.read { try statistics.brandOrder() } ?? [] : nil
            let histogram = ReadProblems.read { try statistics.monthHistogram(filters: filters) } ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
            var ranged = filters
            ranged.dateRange = chosen?.clamped(to: histogram)
            let photoCount = Self.photoCount(store: store, filters: ranged)
            let overTime = overTimes.contains(first.id)
                ? Self.countWithOverTime(first, filters: ranged, histogram: histogram, statistics: statistics) : nil
            return Quick(histogram: histogram,
                         counted: overTime?.0 ?? Self.count(first, filters: ranged, histogram: histogram, statistics: statistics),
                         split: firstSplit.map { Self.countSplit(first, split: $0, filters: ranged, histogram: histogram, statistics: statistics) },
                         overTime: overTime?.1,
                         brandOrder: allBrands, range: ranged.dateRange, photoCount: photoCount,
                         rangeCount: Self.rangeCount(store: store, filters: ranged, photoCount: photoCount))
        }.value
        guard mine == serial, generation == rangeGeneration else { return }
        withAnimation(firstLoad ? nil : Self.change) {
            if let brands = quick.brandOrder { brandOrder = brands }
            histogram = quick.histogram
            self.filters.dateRange = quick.range
            if self.lens == filters.lens || !first.hasLensPicker {
                groups[first.id] = quick.counted.groups
                countedBy[first.id] = quick.counted.dimension
                if splitChoice(first.id) == quick.split?.split { splitCounted[first.id] = quick.split }
                overTimeCounted[first.id] = showsOverTime(first) ? quick.overTime : nil
                staleForRange.remove(first.id)
            }
            photoCount = quick.photoCount
            rangeCount = quick.rangeCount
            countedRange = quick.range
        }
        let rangeOnly = rangeOnly && !firstLoad
        let kept = Loaded(groups: [:], countedBy: [:], splits: [:], overTimes: [:], allLenses: lenses, lensBrands: lensBrands, photoCount: 0, rangeCount: 0,
                          brandOrder: brandOrder, sourceCount: sourceCount, coverage: headerCoverage, lensCropFactor: nil,
                          histogram: histogram, range: nil)
        let result = await Self.counting(problems) { () -> Loaded in
            let statistics = Statistics(store: store)
            let histogram = ReadProblems.read { try statistics.monthHistogram(filters: filters) } ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
            // The remembered range on the track as it is now: clamped after a rescan,
            // an open end reaching whatever is newest.
            var filters = filters
            filters.dateRange = chosen?.clamped(to: histogram)
            var groups: [String: [GroupCount]] = [:]
            var countedBy: [String: String] = [:]
            var splitCounts: [String: SplitCounted] = [:]
            var overTimeCounts: [String: OverTimeCounted] = [:]
            // The statistic showing was counted a moment ago, for the same range.
            for statistic in Statistic.standard where !(rangeOnly && statistic.id == first.id) {
                let counted: (groups: [GroupCount], dimension: String)
                if overTimes.contains(statistic.id) {
                    let overTime: OverTimeCounted
                    (counted, overTime) = Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
                    overTimeCounts[statistic.id] = overTime
                } else {
                    counted = Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics)
                }
                groups[statistic.id] = counted.groups
                countedBy[statistic.id] = counted.dimension
                if let split = splits[statistic.id] {
                    splitCounts[statistic.id] = Self.countSplit(statistic, split: split, filters: filters, histogram: histogram, statistics: statistics)
                }
            }
            var crop: Double?
            if let lens = filters.lens {
                crop = ReadProblems.read { try statistics.cropFactor(forLens: lens, filters: filters) } ?? nil
            }
            var unranged = filters
            unranged.lens = nil
            unranged.dateRange = nil
            let photoCount = Self.photoCount(store: store, filters: filters)
            if rangeOnly {
                var loaded = kept
                loaded.groups = groups
                loaded.countedBy = countedBy
                loaded.splits = splitCounts
                loaded.overTimes = overTimeCounts
                loaded.lensCropFactor = crop
                loaded.photoCount = photoCount
                loaded.rangeCount = Self.rangeCount(store: store, filters: filters, photoCount: photoCount)
                loaded.histogram = histogram
                loaded.range = filters.dateRange
                return loaded
            }
            // The lens picker lists every lens of the source, whatever the range (M14-04).
            let allLenses = filters.dateRange == nil ? groups["lenses"] ?? []
                : ReadProblems.read { try statistics.groupedCounts(.lensName, filters: unranged) } ?? []
            // M33-03: the sources (not the sample) whose photos' maxima are not read yet.
            let toRescan = (ReadProblems.read { try store.sources() } ?? []).filter { filters.sourceIds?.contains($0.id) ?? true }
                .filter { source in source.kind != SampleSource.kind && (ReadProblems.read { try store.needsRescanForMaximums(source.id) } ?? false) }
            return Loaded(groups: groups, countedBy: countedBy, splits: splitCounts, overTimes: overTimeCounts, allLenses: allLenses,
                          // Colours hold still whatever the range: a lens keeps its brand's colour.
                          lensBrands: ReadProblems.read { try statistics.lensBrands(filters: unranged) } ?? [:],
                          photoCount: photoCount,
                          rangeCount: Self.rangeCount(store: store, filters: filters, photoCount: photoCount),
                          brandOrder: ReadProblems.read { try statistics.brandOrder() } ?? [],
                          sourceCount: (ReadProblems.read { try store.sources() } ?? []).count,
                          coverage: Self.coverage(store: store, sourceId: sourceId), lensCropFactor: crop,
                          histogram: histogram, range: filters.dateRange, toRescan: toRescan)
        }.value
        guard mine == serial, generation == rangeGeneration else { return }
        note(problems)
        var loaded = result.groups
        var loadedBy = result.countedBy
        var loadedSplits = result.splits
        var loadedOverTimes = result.overTimes
        if rangeOnly {
            loaded[first.id] = groups[first.id]
            loadedBy[first.id] = countedBy[first.id]
            loadedSplits[first.id] = splitCounted[first.id]
            loadedOverTimes[first.id] = overTimeCounted[first.id]
        }
        // A split chosen or changed while counting is counted on its own.
        for (id, counted) in loadedSplits where splitChoice(id) != counted.split { loadedSplits[id] = nil }
        // Over time chosen or left while counting: counted on its own, or not kept.
        for id in loadedOverTimes.keys where !Statistic.standard.contains(where: { $0.id == id && showsOverTime($0) }) {
            loadedOverTimes[id] = nil
        }
        // The lens changed while counting: its own reload has the right focal lengths and apertures.
        if self.lens != filters.lens {
            for statistic in Statistic.standard where statistic.hasLensPicker {
                loaded[statistic.id] = groups[statistic.id]
                loadedBy[statistic.id] = countedBy[statistic.id]
                loadedOverTimes[statistic.id] = overTimeCounted[statistic.id]
            }
        }
        withAnimation(firstLoad ? nil : Self.change) {
            groups = loaded
            countedBy = loadedBy
            splitCounted = loadedSplits
            overTimeCounted = loadedOverTimes
            lensBrands = result.lensBrands
            photoCount = result.photoCount
            rangeCount = result.rangeCount
            countedRange = result.range
            staleForRange = []
            sourceCount = result.sourceCount
            headerCoverage = result.coverage
            brandOrder = result.brandOrder
            histogram = result.histogram
            self.filters.dateRange = result.range
            lenses = result.allLenses.filter { !$0.isUnknown }
            if self.lens != nil { lensCropFactor = result.lensCropFactor }
            if !rangeOnly { sourcesToRescan = result.toRescan }
        }
        fullLoadRunning = false
        countAhead()
        // M36-04: a scan or a source changed what the page showing counts.
        if !rangeOnly || lensPage?.range != self.filters.dateRange { await recountLensPage() }
        // M23-05: Over time chosen while this load counted.
        await countOverTimeIfNeeded()
    }

    private struct Quick: Sendable {
        var histogram: MonthHistogram
        var counted: (groups: [GroupCount], dimension: String)
        var split: SplitCounted?
        var overTime: OverTimeCounted?
        var brandOrder: [String]?
        var range: DateRange?
        var photoCount: Int
        var rangeCount: Int
    }

    private struct Loaded: Sendable {
        var groups: [String: [GroupCount]]
        var countedBy: [String: String]
        var splits: [String: SplitCounted]
        var overTimes: [String: OverTimeCounted]
        var allLenses: [GroupCount]
        var lensBrands: [String: String]
        var photoCount: Int
        var rangeCount: Int
        var brandOrder: [String]
        var sourceCount: Int
        var coverage: ApplePhotosHeaderPass.Coverage?
        var lensCropFactor: Double?
        var histogram: MonthHistogram
        var range: DateRange?
        /// M33-03: the sources scanned before 1.5.0, for the rescan note on Stops down.
        var toRescan: [SourceRecord] = []
    }

    /// How a re-counted chart moves to its new numbers.
    static let change = Animation.easeInOut(duration: 0.35)

    nonisolated private static func photoCount(store: MediaStore, filters: FilterSet) -> Int {
        let ids = filters.sourceIds.map(Array.init) ?? (ReadProblems.read { try store.sources() } ?? []).map(\.id)
        return ids.reduce(0) { count, id in count + (ReadProblems.read { try store.itemCount(inSource: id, kind: .photo) } ?? 0) }
    }

    /// Apple Photos camera details come from file headers read in pass two.
    nonisolated private static func coverage(store: MediaStore, sourceId: Int64?) -> ApplePhotosHeaderPass.Coverage? {
        guard let photos = ReadProblems.read({ try store.sources() })?.first(where: { $0.kind == ApplePhotosSource.kind }),
              sourceId == nil || sourceId == photos.id else { return nil }
        return ReadProblems.read { try ApplePhotosHeaderPass.coverage(store: store, sourceId: photos.id) }
    }

    // MARK: the date range (M14-03)

    /// While a handle moves the statistic showing re-counts at most this often.
    private var rangeThrottle = RefreshThrottle(interval: .milliseconds(100))
    private var rangeTrailing: Task<Void, Never>?
    /// How long the last re-count while dragging took, for the report.
    private(set) var lastRecount: Duration?

    /// Moves the range. While a handle is dragged (`final == false`) only the
    /// statistic showing and the count re-count, at most about ten times a
    /// second; letting go (`final`) counts everything once more.
    func setRange(_ range: DateRange?, final: Bool) {
        let range = range.flatMap { $0.clamped(to: histogram) }
        // M21-00b: never counted ahead while a handle is dragged; a new range discards what was.
        dragging = !final
        if !final || range != filters.dateRange { discardAhead() }
        if range != filters.dateRange {
            filters.dateRange = range
            // M29-00: a list that recounts keeps where it is scrolled to.
            smallerScroll = nil
            rangeGeneration += 1
            staleForRange = Set(Statistic.standard.map(\.id))
            // All time needs no counting: the label and its count change together now.
            if range == nil {
                rangeCount = photoCount
                countedRange = nil
            }
        }
        if final {
            rangeTrailing?.cancel()
            rangeTrailing = nil
            _ = rangeThrottle.scanEnded(at: .now)
            // M14-05: remembered for this source, open ends as open.
            chosenRange = range
            rangeMemory.save(range, for: sourceId)
            Task {
                // M36-04: a lens's page first, as it is what shows; then everything else.
                if lensPage != nil { await recountLensPage(rangeOnly: !scanInProgress) }
                await load(rangeOnly: true)
            }
            return
        }
        switch rangeThrottle.changed(at: .now) {
        case .now:
            Task { await recountForRange(keepOrder: true) }
        case .after(let wait):
            rangeTrailing = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                self.rangeThrottle.scheduledRefreshRan(at: .now)
                await self.recountForRange(keepOrder: true)
            }
        case .alreadyScheduled:
            break
        }
    }

    /// Sets the range and counts everything for it; for rendering and launch.
    func applyRange(_ range: DateRange?) async {
        chosenRange = range
        rangeMemory.save(range, for: sourceId)
        await load()
    }

    /// Double-click on the track, or Reset: back to all time.
    func resetRange() { setRange(nil, final: true) }

    /// The statistic showing and the band's count, for the range as it is now.
    /// `keepOrder`: a tick of a drag, so a split keeps the series order it has and
    /// nothing changes colour mid-drag (M20-00c); otherwise the order is counted too.
    private func recountForRange(keepOrder: Bool) async {
        guard !groups.isEmpty else { return }
        // M36-04: on a lens's page a tick counts the page alone. The list under it is counted when
        // the handle is let go, or when Back shows it.
        if lensPage != nil { return await recountLensPage(rangeOnly: !scanInProgress) }
        let mine = serial
        liveSerial += 1
        let myLive = liveSerial
        let store = store, statistic = selected, filters = filters, histogram = histogram, photoCount = photoCount
        let generation = rangeGeneration
        // M19-04: a split re-counts with its bars; mid-drag its series order is kept (M20-00c).
        let split = split(for: statistic)
        let order = keepOrder ? splitCounted[statistic.id].flatMap { $0.split == split?.id ? $0.order : nil } : nil
        // M23-05: Over time re-counts with its bars, the grid and the list from one query.
        let overTime = showsOverTime(statistic)
        // M29-00g: the band's count from the month histogram the band already has, the same
        // number as its query, so a tick runs one query, not two. While a scan feeds the store
        // the histogram may be behind it: then the query.
        let fromHistogram = !scanInProgress && !isPartial
        let problems = ReadProblems()
        let start = ContinuousClock.now
        #if DEBUG
        TickProbe.mark("recount starts", at: start)
        #endif
        let result = await Self.counting(problems) { () -> ((groups: [GroupCount], dimension: String), Int, SplitCounted?, OverTimeCounted?) in
            #if DEBUG
            let began = ContinuousClock.now
            defer { Task { @MainActor in TickProbe.mark("query begins", at: began) } }
            #endif
            let statistics = Statistics(store: store)
            if overTime {
                let (counted, overTime) = Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
                return (counted, Self.rangeCount(overTime, filters: filters, photoCount: photoCount), nil, overTime)
            }
            let (counted, splitCounted) = Self.countWithSplit(statistic, split: split, filters: filters, histogram: histogram,
                                                              statistics: statistics, order: order)
            let inRange = fromHistogram ? filters.dateRange.map(histogram.photos(in:)) ?? photoCount
                : Self.rangeCount(store: store, filters: filters, photoCount: photoCount)
            return (counted, inRange, splitCounted, nil)
        }.value
        lastRecount = ContinuousClock.now - start
        #if DEBUG
        TickProbe.mark("back on the main actor")
        #endif
        guard mine == serial, myLive == liveSerial, filters == self.filters, generation == rangeGeneration else { return }
        note(problems)
        groups[statistic.id] = result.0.groups
        countedBy[statistic.id] = result.0.dimension
        splitCounted[statistic.id] = splitChoice(statistic.id) == result.2?.split ? result.2 : nil
        overTimeCounted[statistic.id] = showsOverTime(statistic) ? result.3 : nil
        staleForRange.remove(statistic.id)
        rangeCount = result.1
        countedRange = filters.dateRange
        if !keepOrder { countAhead() }
    }

    #if DEBUG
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
    #endif

    // MARK: live refresh while a scan runs (M10-01)

    private var throttle = RefreshThrottle(interval: .seconds(2))
    private var trailing: Task<Void, Never>?

    /// A scan feeding this view committed more: re-count the statistic on
    /// screen, at most about every two seconds.
    func dataChanged() {
        // M21-00b: no counting ahead while a scan refreshes the chart.
        discardAhead()
        switch throttle.changed(at: .now) {
        case .now:
            Task { await refreshLive() }
        case .after(let wait):
            trailing = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                self.throttle.scheduledRefreshRan(at: .now)
                await self.refreshLive()
            }
        case .alreadyScheduled:
            break
        }
    }

    /// The scan ended: count everything once more, whatever the throttle says.
    func scanEnded() async {
        trailing?.cancel()
        trailing = nil
        _ = throttle.scanEnded(at: .now)
        await load()
    }

    /// Re-counts only the statistic on screen, with the photo count, the
    /// range's track and camera-details coverage; the others are counted when
    /// picked or when the scan ends.
    func refreshLive() async {
        guard !groups.isEmpty else { return await load() }
        discardAhead()
        forgetKnownLenses()
        let mine = serial
        liveSerial += 1
        let myLive = liveSerial
        let store = store, sourceId = sourceId, statistic = selected, split = split(for: selected)
        let overTime = showsOverTime(selected)
        var filters = filters
        let problems = ReadProblems()
        filters.sourceIds = await Self.counting(problems) { Self.sources(store: store, sourceId: sourceId) }.value
        let asked = filters, chosen = chosenRange, generation = rangeGeneration
        let result = await Self.counting(problems) { () -> Refreshed in
            let statistics = Statistics(store: store)
            let histogram = ReadProblems.read { try statistics.monthHistogram(filters: asked) } ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
            // A range set during a first scan is kept as the track grows.
            var filters = asked
            filters.dateRange = chosen?.clamped(to: histogram)
            let withOverTime = overTime ? Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics) : nil
            let counted = withOverTime?.0 ?? Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics)
            let splitCounted = split.map { Self.countSplit(statistic, split: $0, filters: filters, histogram: histogram, statistics: statistics) }
            let photoCount = Self.photoCount(store: store, filters: filters)
            return Refreshed(range: filters.dateRange, counted: counted, split: splitCounted, overTime: withOverTime?.1, photoCount: photoCount,
                             rangeCount: Self.rangeCount(store: store, filters: filters, photoCount: photoCount),
                             coverage: Self.coverage(store: store, sourceId: sourceId),
                             sourceCount: (ReadProblems.read { try store.sources() } ?? []).count, histogram: histogram)
        }.value
        guard mine == serial, myLive == liveSerial, asked.lens == self.filters.lens, chosen == chosenRange,
              generation == rangeGeneration else { return }
        note(problems)
        self.filters.sourceIds = asked.sourceIds
        self.filters.dateRange = result.range
        // M34-01: while a handle moves, the numbers land at once. A 0.35 s move to them, started
        // again by every tick a tenth of a second apart, kept the chart that far behind the handle.
        withAnimation(dragging ? nil : Self.change) {
            groups[statistic.id] = result.counted.groups
            countedBy[statistic.id] = result.counted.dimension
            splitCounted[statistic.id] = splitChoice(statistic.id) == result.split?.split ? result.split : nil
            overTimeCounted[statistic.id] = showsOverTime(statistic) ? result.overTime : nil
            photoCount = result.photoCount
            rangeCount = result.rangeCount
            countedRange = result.range
            headerCoverage = result.coverage
            sourceCount = result.sourceCount
            histogram = result.histogram
        }
        // M29-03: My gear showing refreshes the way lists do: new numbers, no row moving.
        if showsGear { await gear.refresh(filters: self.filters) }
        await recountLensPage()
    }

    private struct Refreshed: Sendable {
        var range: DateRange?
        var counted: (groups: [GroupCount], dimension: String)
        var split: SplitCounted?
        var overTime: OverTimeCounted?
        var photoCount: Int
        var rangeCount: Int
        var coverage: ApplePhotosHeaderPass.Coverage?
        var sourceCount: Int
        var histogram: MonthHistogram
    }

    /// Reloads the statistics with the lens picker for the picked lens (M32-03: Focal lengths
    /// and Apertures): the one showing first, with its Over time where it is drawn so.
    func loadLensStatistics() async {
        let lensed = Statistic.standard.filter(\.hasLensPicker).sorted { a, _ in a == selected }
        let mine = serial
        let store = store, filters = filters, histogram = histogram
        let overTime = Set(lensed.filter(showsOverTime).map(\.id))
        let problems = ReadProblems()
        let (counted, crop) = await Self.counting(problems) {
            () -> ([String: ((groups: [GroupCount], dimension: String), OverTimeCounted?)], Double?) in
            let statistics = Statistics(store: store)
            var counted: [String: ((groups: [GroupCount], dimension: String), OverTimeCounted?)] = [:]
            for statistic in lensed {
                if overTime.contains(statistic.id) {
                    let (groups, grid) = Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
                    counted[statistic.id] = (groups, grid)
                } else {
                    counted[statistic.id] = (Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics), nil)
                }
            }
            let crop = filters.lens.flatMap { lens in ReadProblems.read { try statistics.cropFactor(forLens: lens, filters: filters) } ?? nil }
            return (counted, crop)
        }.value
        guard mine == serial, filters.lens == self.filters.lens else { return }
        note(problems)
        for statistic in lensed {
            guard let (groups, grid) = counted[statistic.id] else { continue }
            self.groups[statistic.id] = groups.groups
            countedBy[statistic.id] = groups.dimension
            overTimeCounted[statistic.id] = showsOverTime(statistic) ? grid : nil
        }
        lensCropFactor = crop
        countAhead()
    }

    /// The crop factor the picked lens was used at, for its prime markers.
    private(set) var lensCropFactor: Double?

    // MARK: Stops down (M33-03)

    /// The sources of this screen last scanned before 1.5.0: Stops down says so for each, with
    /// its Rescan button. Counted when the screen loads.
    private(set) var sourcesToRescan: [SourceRecord] = []

    /// "Stops left on the table": photos at ISO 3,200 or above, two or more stops down, for the
    /// filters showing (the source, the range, the picked lens), from Stops down's own counts.
    var stopsOnTheTable: Int? {
        guard let groups = groups["stopsDown"], countedBy["stopsDown"].flatMap(DimensionRegistry.standard.dimension)?.isStopsDown == true
        else { return nil }
        return StopsDown.foldHighISO(groups).onTheTable
    }

    /// A lens's maximum and where it came from, in the list's small type: "MAX f/1.4 · FROM THE
    /// FILE", "MAX f/2.8–4 · FROM ITS NAME". `nil` for a lens with none (or not worked out yet).
    func maximumLine(for lens: String) -> String? {
        guard let summary = store.maximums.current.summary(scope: isSample ? .sample : .library, lens: lens) else { return nil }
        func f(_ value: Double) -> String {
            let tenth = (value * 10).rounded() / 10
            return tenth == tenth.rounded() ? "\(Int(tenth))" : String(format: "%.1f", tenth)
        }
        let range = abs(summary.narrowest - summary.widest) < 0.05 ? "f/\(f(summary.widest))" : "f/\(f(summary.widest))–\(f(summary.narrowest))"
        return "Max \(range) · \(summary.origin.words)"
    }

    // MARK: chart style, remembered per statistic

    func chartStyle(for statistic: Statistic) -> ChartStyle {
        guard let raw = defaults.string(forKey: "chartStyle.\(statistic.id)"), let style = ChartStyle(rawValue: raw),
              statistic.charts.contains(style) else { return statistic.defaultChart }
        return style
    }

    func setChartStyle(_ style: ChartStyle, for statistic: Statistic) {
        guard statistic.charts.contains(style) else { return }
        // M24-00: the chart showing stays until the grid is counted.
        let showing = drawnStyle(for: statistic)
        if style == .overTime, showing != .overTime { drawnBeforeOverTime[statistic.id] = showing }
        defaults.set(style.rawValue, forKey: "chartStyle.\(statistic.id)")
        revision += 1
        // M23-05: the grid is counted when Over time is chosen, if it is not yet.
        if style == .overTime { Task { await countOverTimeIfNeeded() } }
    }

    /// Bumped when a stored choice changes, so views re-read it.
    private(set) var revision = 0

    // MARK: Smaller items, opened (M28-02)

    /// The list's "Smaller items" shows the rows it folds. Remembered per statistic in the
    /// app's settings (`smallerOpen.<statistic id>`), for every source and between launches;
    /// Reset forgets it with every other setting; a saved view does not hold it.
    func smallerOpen(for statistic: Statistic) -> Bool {
        _ = revision
        return defaults.bool(forKey: Self.smallerOpenKey(statistic))
    }

    func setSmallerOpen(_ open: Bool, for statistic: Statistic) {
        guard open != smallerOpen(for: statistic) else { return }
        if open { defaults.set(true, forKey: Self.smallerOpenKey(statistic)) } else { defaults.removeObject(forKey: Self.smallerOpenKey(statistic)) }
        smallerScrollSerial += 1
        smallerScroll = SmallerScroll(statistic: statistic.id, place: open ? .rowFirst : .endsOnRow, serial: smallerScrollSerial)
        revision += 1
    }

    /// M29-00a/b: where the list stands after "Smaller items" was opened or closed just now, by
    /// its row or the View menu alike. Opened, the row is the first row in view with the rows it
    /// holds under it; closed, the list ends on the row, wherever it was scrolled to. The list's
    /// scroll view goes there and clears it (`smallerScrolled`); a render, which cannot scroll,
    /// draws the rows where the scroll view would put them. A statistic shown with its list
    /// already open starts at its top as usual.
    struct SmallerScroll: Equatable {
        enum Place: Equatable {
            case rowFirst
            case endsOnRow
        }

        let statistic: String
        let place: Place
        let serial: Int
    }

    private(set) var smallerScroll: SmallerScroll?
    @ObservationIgnored private var smallerScrollSerial = 0

    /// The list's scroll view is where `scroll` puts it.
    func smallerScrolled(_ scroll: SmallerScroll) {
        if smallerScroll == scroll { smallerScroll = nil }
    }

    nonisolated static func smallerOpenKey(_ statistic: Statistic) -> String { "smallerOpen.\(statistic.id)" }

    /// The statistic showing has a "Smaller items" row in its list (View › Show Smaller Items).
    var hasSmallerItems: Bool { summary(for: selected)?.smallerRow != nil }

    // MARK: a lens's page (M36-04)

    /// The page of the lens opened from a row of the Lenses list, over the list; `nil` shows the
    /// list. Set only once it is counted, so there is never a blank one. Not remembered: the app
    /// never starts on a page.
    private(set) var lensPage: LensPage?
    /// M37-03: the lens whose page just closed: its row takes the keyboard. Only its value's change counts.
    var rowForKeys: String?
    /// What the page adds up for a range, while it shows.
    @ObservationIgnored private var lensPhotos: LensPhotos?
    /// Bumped at every count of a page and at every way off one, so only the newest lands.
    @ObservationIgnored private var lensPageSerial = 0
    /// The sources' lenses, counted ahead while the Lenses list shows: the same for every page.
    @ObservationIgnored private var knownLenses: KnownLenses?
    @ObservationIgnored private var knownLensesSerial = 0
    @ObservationIgnored private var lensPageCount: Task<(LensPhotos, LensPage)?, Never>?

    /// Opens the page of `lens` (a row of the Lenses list): the list stays until it is counted.
    func openLens(_ lens: String) {
        guard selected.id == "lenses", !showsGear, lensPage == nil,
              groups[selected.id]?.contains(where: { !$0.isUnknown && $0.key == lens }) == true else { return }
        Task { await countLensPage(lens) }
    }

    /// Back to the list, which is as it was left. Its counts follow where the range moved
    /// meanwhile and they have not been made yet.
    func closeLensPage() {
        dropLensPage()
        if staleForRange.contains(selected.id), !dragging { Task { await recountForRange(keepOrder: false) } }
    }

    private func dropLensPage() {
        lensPageSerial += 1
        lensPageCount?.cancel()
        lensPageCount = nil
        lensPhotos = nil
        if lensPage != nil { lensPage = nil }
    }

    /// - Parameter rangeOnly: nothing but the range changed.
    private func recountLensPage(rangeOnly: Bool = false) async {
        if let lens = lensPage?.lens { await countLensPage(lens, reuse: rangeOnly) }
    }

    private func countKnownLensesAhead() {
        guard knownLenses?.covers(filters) != true else { return }
        let store = store, filters = filters, mine = knownLensesSerial
        Task { [weak self] in
            let counted = await Task.detached(priority: .background) { try? Statistics(store: store).knownLenses(filters: filters) }.value
            guard let self, mine == knownLensesSerial, let counted else { return }
            knownLenses = counted
        }
    }

    /// The photos changed, or are changing.
    private func forgetKnownLenses() {
        knownLensesSerial += 1
        knownLenses = nil
        // The page showing too: its next tick asks the store.
        lensPhotos = nil
    }

    /// Counts the page of `lens` in one pass off the main thread, for the filters as they are now.
    private func countLensPage(_ lens: String, reuse: Bool = false) async {
        lensPageSerial += 1
        let mine = lensPageSerial, photosSerial = knownLensesSerial
        lensPageCount?.cancel()
        let store = store, filters = filters, histogram = histogram, photoCount = photoCount
        // A tick adds up the photos already counted; the store is asked when they may have changed.
        let held = reuse ? lensPhotos.flatMap { $0.covers(lens, filters) ? $0 : nil } : nil
        let known = knownLenses.flatMap { $0.covers(filters) ? $0 : nil }
        let count = Task.detached(priority: .userInitiated) { () -> (LensPhotos, LensPage)? in
            guard let photos = try? held ?? Statistics(store: store).lensPhotos(lens, filters: filters, known: known) else { return nil }
            return (photos, photos.page(range: filters.dateRange, track: histogram))
        }
        lensPageCount = count
        guard let (photos, page) = await count.value, mine == lensPageSerial else { return }
        // Held only while they are still the sources' photos.
        lensPhotos = photosSerial == knownLensesSerial ? photos : nil
        // The range or the sources moved meanwhile: counted once more.
        guard filters == self.filters else { return await countLensPage(lens, reuse: reuse) }
        // Any hover ends with the list; the highlight would still be there on Back.
        hoveredKey = nil
        hoveredSegment = nil
        lensPage = page
        // The band's label and count change with the page, as with a chart (M15-00).
        if countedRange != filters.dateRange {
            rangeCount = filters.dateRange.map(histogram.photos(in:)) ?? photoCount
            countedRange = filters.dateRange
        }
    }

    // MARK: saved views (M25-02)

    /// The saved views in this screen's settings, the same list on every source's screen (M25-03).
    var savedViews: SavedViewList { SavedViewList.shared(for: defaults) }

    /// The screen's choices as a saved view without a name: the statistic showing, its
    /// remembered kind (kept while a split draws bars), its split, the date range and, on
    /// Focal lengths, the lens. What Save View… keeps, and what a view's tick is matched against.
    var savedState: SavedView {
        _ = revision
        return SavedView(statistic: selected.id, chartKind: chartStyle(for: selected), split: split(for: selected)?.id,
                         range: filters.dateRange, lens: pickedLens(for: selected))
    }

    /// Opens a saved view: exactly what making its choices by hand would do, through the
    /// setters the controls use, in their order: the statistic, the lens (on Focal lengths),
    /// the range, the split, the chart kind. A part the statistic no longer allows is skipped,
    /// as a stored split is; a range off this source's track is clamped, as a remembered range
    /// is; a lens this source does not have opens Focal lengths with all lenses.
    func apply(_ view: SavedView) {
        guard let statistic = Statistic.standard.first(where: { $0.id == view.statistic }) else { return }
        // M28-04: opened from My gear, it goes to its statistic as usual. M36-04: and from a lens's page.
        showsGear = false
        closeLensPage()
        selected = statistic
        if statistic.hasLensPicker {
            lens = view.lens.flatMap { lens in lenses.contains { $0.key == lens } ? lens : nil }
        }
        // A range already showing is not chosen again, as a hand on the band would not.
        if view.range.flatMap({ $0.clamped(to: histogram) }) != filters.dateRange { setRange(view.range, final: true) }
        if let id = view.split {
            if let split = statistic.splits.first(where: { $0.id == id }) { setSplit(split, for: statistic) }
        } else {
            setSplit(nil, for: statistic)
        }
        // The kind already remembered is not chosen again either.
        if let kind = view.chartKind, statistic.charts.contains(kind), chartStyle(for: statistic) != kind {
            setChartStyle(kind, for: statistic)
        }
    }

    /// The kind the chart panel draws (M24-00): the shown style, except that while Over time's
    /// grid is being counted, the chart that was showing stays (bars, if none was).
    func drawnStyle(for statistic: Statistic) -> ChartStyle {
        let shown = shownStyle(for: statistic)
        guard shown == .overTime, !overTimeReady(statistic) else { return shown }
        return drawnBeforeOverTime[statistic.id] ?? .bar
    }
    /// The kind each statistic was drawn in when Over time was chosen.
    private var drawnBeforeOverTime: [String: ChartStyle] = [:]

    /// The style the statistic is drawn in: bars while a split is on (a pie cannot
    /// show one), else the remembered choice, which a split never overwrites (M19-04).
    func shownStyle(for statistic: Statistic) -> ChartStyle {
        split(for: statistic) != nil ? .bar : chartStyle(for: statistic)
    }

    /// The statistic as it is drawn: Years becomes Month for a short range.
    func shown(_ statistic: Statistic) -> Statistic {
        if statistic.fillsYearGaps, countedBy[statistic.id] == Dimension.month.id { return statistic.byMonth() }
        return statistic
    }

    func summary(for statistic: Statistic) -> StatisticSummary? {
        #if DEBUG
        return TickProbe.measure("summary") { summarised(statistic)?.1 }
        #else
        return summarised(statistic)?.1
        #endif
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

    /// The summary, and the statistic as it was summarised.
    private func summarised(_ statistic: Statistic) -> (Statistic, StatisticSummary)? {
        _ = revision
        guard let groups = groups[statistic.id] else { return nil }
        let shown = shown(statistic)
        let timeAxis = timeAxis(for: statistic, byMonth: shown.dimension.id == Dimension.month.id)
        // Summarised by the dimension actually counted: with all lenses, focal
        // lengths are 35mm equivalents and their long tail folds (M6-06).
        let counted = shown.dimension.id == Dimension.month.id ? shown : shown.withDimension(statistic.dimension(lens: pickedLens(for: statistic)))
        let style = drawnStyle(for: statistic)
        // M32-05: Apertures over time has one row per whole stop, added up from its thirds.
        if style == .overTime, counted.dimension.isAperture {
            let byStop = statistic.withDimension(statistic.dimension(lens: pickedLens(for: statistic), overTime: true))
            return (byStop, StatisticSummary(groups: ApertureScale.byWholeStop(groups), statistic: byStop, chart: style))
        }
        // M33-03: Stops down over time, one row per whole stop, the same way.
        if style == .overTime, counted.dimension.isStopsDown {
            let byStop = statistic.withDimension(statistic.dimension(lens: pickedLens(for: statistic), overTime: true))
            return (byStop, StatisticSummary(groups: StopsDown.byWholeStop(groups), statistic: byStop, chart: style))
        }
        return (counted, StatisticSummary(groups: groups, statistic: counted, chart: style, timeAxis: timeAxis))
    }

    /// With a range, Years folds only what lies before the track, and by month fills the whole
    /// range (M14-02). Also the time axis of Over time's columns (M23-05).
    private func timeAxis(for statistic: Statistic, byMonth: Bool) -> TimeAxis? {
        guard statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start else { return nil }
        return TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }

    var isLoaded: Bool { !groups.isEmpty }

    // MARK: the share image (M16-02)

    /// What the share image of the statistic showing says, from the summary the
    /// screen draws, with the band's count and range. `nil` when the statistic
    /// has nothing to draw. The source's name is never handed to the card.
    func shareCard() -> ShareCard? {
        guard let summary = summary(for: selected), summary.total > 0 else { return nil }
        return ShareCard(statistic: shown(selected), summary: summary,
                         span: ShareCard.span(of: countedRange, in: histogram), isRange: countedRange != nil,
                         isSample: isSample, isPartial: isPartial,
                         lens: pickedLens(for: selected),
                         // M20-06: a split card names its split, once it is counted for the bars showing.
                         split: splitSummary(for: selected)?.split,
                         // M24-04: an Over time card names the kind and takes the tall panel.
                         style: drawnStyle(for: selected))
    }

    /// The Share image button works: the statistic showing has something to draw.
    var canShare: Bool { (summary(for: selected)?.total ?? 0) > 0 }
    /// The lens card of the page showing (M37-04); `nil` with no page, or no photo on it.
    func lensCard() -> LensCard? {
        lensPage.flatMap { LensCard(page: $0, track: histogram, isSample: isSample, isPartial: isPartial) }
    }

    /// Save View… works: a statistic's list or chart shows, with something to draw, and fewer than twenty are saved.
    var canSaveView: Bool { canShare && !showsGear && lensPage == nil && !savedViews.views.isFull }
}

#if DEBUG
extension StatisticsModel {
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
