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

    /// Each split statistic's split counts and series order, as last counted with its groups.
    var splitCounted: [String: SplitCounted] = [:]

    // MARK: over time (M23-05)

    /// Each statistic drawn over time, as last counted with its groups.
    var overTimeCounted: [String: OverTimeCounted] = [:]

    /// Photos inside the range, from Years' groups counted for Over time: the same numbers
    /// as `rangeCount(store:filters:photoCount:)`, without its query.
    nonisolated static func rangeCount(_ overTime: OverTimeCounted, filters: FilterSet, photoCount: Int) -> Int {
        guard filters.dateRange != nil else { return photoCount }
        return overTime.years.reduce(0) { $0 + Int($1.value) }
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
    @ObservationIgnored var ahead: [String: SplitCounted] = [:]
    /// M24-03: the statistic's Over time, counted ahead beside its splits for `aheadFilters`.
    @ObservationIgnored var aheadOverTime: OverTimeCounted?
    @ObservationIgnored var aheadStatistic: String?
    @ObservationIgnored var aheadFilters: FilterSet?
    @ObservationIgnored var aheadTask: Task<Void, Never>?
    /// Bumped at every discard, so a count from before never lands.
    @ObservationIgnored var aheadSerial = 0
    /// A range handle is being dragged: nothing is counted ahead until it is let go.
    @ObservationIgnored var dragging = false
    /// A full load is running: counting ahead waits for its end.
    @ObservationIgnored var fullLoadRunning = false

    /// The range as last chosen and remembered for this source (M14-05), open
    /// ends kept open. Each load clamps it to the track as it is then.
    private var chosenRange: DateRange?
    private let rangeMemory: DateRangeMemory

    var groups: [String: [GroupCount]] = [:]
    /// The dimension each statistic's groups were counted by: Years is counted
    /// by month or by year depending on the range.
    var countedBy: [String: String] = [:]
    private(set) var lensBrands: [String: String] = [:]
    /// Clean brands, largest first: the order brand colours are handed out in.
    private(set) var brandOrder: [String] = []
    /// Photos per month over the source, for the range's track. Ignores the
    /// lens and the range, so it never changes while a handle moves.
    var histogram = MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
    /// Photos inside the range: the band's count. Equal to `photoCount` with no range.
    var rangeCount = 0
    /// The range `rangeCount` was counted for (M15-00). The band's label shows
    /// this range with that count, so the two never disagree on screen, even
    /// while the count for a newer range is still being made.
    var countedRange: DateRange?
    /// Statistics whose groups were counted for an older range: each is counted
    /// again as soon as it is picked, before the full reload lands (M15-00).
    var staleForRange: Set<String> = []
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
    nonisolated static func counting<T: Sendable>(_ problems: ReadProblems, _ work: @escaping @Sendable () -> T) -> Task<T, Never> {
        Task.detached(priority: .userInitiated) { ReadProblems.$current.withValue(problems, operation: work) }
    }

    func note(_ problems: ReadProblems) {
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
    var headerCoverage: ApplePhotosHeaderPass.Coverage?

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

    let defaults: UserDefaults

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
    nonisolated static func sources(store: MediaStore, sourceId: Int64?) -> Set<Int64> {
        if let sourceId { return [sourceId] }
        return ReadProblems.read { try FilterSet.allSources(in: store) }?.sourceIds ?? []
    }

    /// Every full load takes a number. A load, re-count or lens change keeps
    /// its results only if no newer load started meanwhile, so a slow
    /// re-count never lands on top of the reload at the end of a scan.
    var serial = 0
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
    nonisolated static func count(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                          statistics: Statistics) -> (groups: [GroupCount], dimension: String) {
        var filters = filters
        if !statistic.hasLensPicker { filters.lens = nil }
        let dimension = dimension(of: statistic, filters: filters, histogram: histogram)
        let groups = ReadProblems.read { try statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters) } ?? []
        return (groups, dimension.id)
    }

    /// Photos inside the range: every dated photo in it, of every kind counted.
    nonisolated static func rangeCount(store: MediaStore, filters: FilterSet, photoCount: Int) -> Int {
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

    nonisolated static func photoCount(store: MediaStore, filters: FilterSet) -> Int {
        let ids = filters.sourceIds.map(Array.init) ?? (ReadProblems.read { try store.sources() } ?? []).map(\.id)
        return ids.reduce(0) { count, id in count + (ReadProblems.read { try store.itemCount(inSource: id, kind: .photo) } ?? 0) }
    }

    /// Apple Photos camera details come from file headers read in pass two.
    nonisolated static func coverage(store: MediaStore, sourceId: Int64?) -> ApplePhotosHeaderPass.Coverage? {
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
    func recountForRange(keepOrder: Bool) async {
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

    /// The crop factor the picked lens was used at, for its prime markers.
    var lensCropFactor: Double?

    // MARK: Stops down (M33-03)

    /// The sources of this screen last scanned before 1.5.0: Stops down says so for each, with
    /// its Rescan button. Counted when the screen loads.
    private(set) var sourcesToRescan: [SourceRecord] = []

    // MARK: chart style, remembered per statistic

    /// Bumped when a stored choice changes, so views re-read it.
    var revision = 0

    // MARK: Smaller items, opened (M28-02)

    var smallerScroll: SmallerScroll?
    @ObservationIgnored var smallerScrollSerial = 0

    // MARK: a lens's page (M36-04)

    /// The page of the lens opened from a row of the Lenses list, over the list; `nil` shows the
    /// list. Set only once it is counted, so there is never a blank one. Not remembered: the app
    /// never starts on a page.
    var lensPage: LensPage?
    /// M37-03: the lens whose page just closed: its row takes the keyboard. Only its value's change counts.
    var rowForKeys: String?
    /// What the page adds up for a range, while it shows.
    @ObservationIgnored var lensPhotos: LensPhotos?
    /// Bumped at every count of a page and at every way off one, so only the newest lands.
    @ObservationIgnored var lensPageSerial = 0
    /// The sources' lenses, counted ahead while the Lenses list shows: the same for every page.
    @ObservationIgnored var knownLenses: KnownLenses?
    @ObservationIgnored var knownLensesSerial = 0
    @ObservationIgnored var lensPageCount: Task<(LensPhotos, LensPage)?, Never>?

    // MARK: saved views (M25-02)

    /// The kind each statistic was drawn in when Over time was chosen.
    var drawnBeforeOverTime: [String: ChartStyle] = [:]
}
