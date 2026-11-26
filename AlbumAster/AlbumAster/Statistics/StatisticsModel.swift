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
        didSet { if isPartial, selected != oldValue { Task { await refreshLive() } } }
    }
    /// The key under the pointer, in the list or the chart.
    var hoveredKey: String?

    /// The source, lens and date range every count is made with. For All
    /// sources the source IDs are refreshed at every load, as sources come and go.
    private(set) var filters: FilterSet

    /// One lens for the focal lengths statistic; `nil` is all lenses.
    var lens: String? {
        get { filters.lens }
        set {
            guard newValue != filters.lens else { return }
            filters.lens = newValue
            Task { await loadFocalLengths() }
        }
    }

    /// The date range (M14-03); `nil` is all time.
    var dateRange: DateRange? { filters.dateRange }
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
    /// Set by the window while a scan that feeds this view is still running.
    var scanInProgress = false
    /// Set by the window while this view's results are still growing (a first
    /// scan, or Apple Photos pass two): the photo count reads "so far" (M10-01).
    var isPartial = false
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

    /// Why a chart has nothing to draw, in plain words.
    func emptyReason(for statistic: Statistic, summary: StatisticSummary? = nil) -> String {
        if let summary, isEmptyRange(summary), !scanInProgress {
            if lens != nil, statistic.id == "focalLengths" { return "No photos with this lens in this range." }
            if statistic.id == "phoneCameras", rangeCount > 0 { return "None of the photos in this range were taken with a phone." }
            return "No photos in this range"
        }
        if sourceCount == 0 { return "No source yet. Add a Lightroom library, Apple Photos or a folder on the sources screen." }
        if scanInProgress { return "Still scanning. This chart fills in when the scan has read the photos." }
        if lens != nil, statistic.id == "focalLengths" { return "No photos with this lens have a focal length." }
        if statistic.id == "phoneCameras" { return "No photos here were taken with a phone." }
        let field = switch statistic.id {
        case "brands": "a camera brand"
        case "cameras": "a camera model"
        case "lenses": "a lens name"
        case "focalRanges", "focalLengths": "a focal length"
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
              ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "focalLengths"].contains(statistic.id) else { return nil }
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
        return (try? FilterSet.allSources(in: store))?.sourceIds ?? []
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
        return statistic.dimension(lens: statistic.id == "focalLengths" ? filters.lens : nil)
    }

    /// What one statistic's count needs: the groups, by its dimension, with the
    /// lens only where it applies.
    nonisolated private static func count(_ statistic: Statistic, filters: FilterSet, histogram: MonthHistogram,
                                          statistics: Statistics) -> (groups: [GroupCount], dimension: String) {
        var filters = filters
        if statistic.id != "focalLengths" { filters.lens = nil }
        let dimension = dimension(of: statistic, filters: filters, histogram: histogram)
        let groups = (try? statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters)) ?? []
        return (groups, dimension.id)
    }

    /// Photos inside the range: every dated photo in it, of every kind counted.
    nonisolated private static func rangeCount(store: MediaStore, filters: FilterSet, photoCount: Int) -> Int {
        guard filters.dateRange != nil else { return photoCount }
        var filters = filters
        filters.lens = nil
        return ((try? Statistics(store: store).groupedCounts(.year, filters: filters)) ?? []).reduce(0) { $0 + Int($1.value) }
    }

    /// Loads every statistic, the one showing first. Safe to await before
    /// rendering. Also the reload when a scan ends or a range is let go: the
    /// selected statistic, chart style and lens stay, and the change is animated.
    func load() async {
        serial += 1
        let mine = serial
        let store = store, sourceId = sourceId
        let ids = await Task.detached { Self.sources(store: store, sourceId: sourceId) }.value
        guard mine == serial else { return }
        filters.sourceIds = ids
        let filters = filters, chosen = chosenRange
        let first = selected
        let firstLoad = groups.isEmpty
        if firstLoad {
            // The statistic on screen and the brand ranking, so the chart draws at once.
            let quick = await Task.detached(priority: .userInitiated) { () -> (MonthHistogram, (groups: [GroupCount], dimension: String), [String], DateRange?) in
                let statistics = Statistics(store: store)
                // Brand colours come from the ranking of all real sources together, so a
                // brand has one colour whichever source is open.
                let allBrands = (try? statistics.brandOrder()) ?? []
                let histogram = (try? statistics.monthHistogram(filters: filters)) ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
                var ranged = filters
                ranged.dateRange = chosen?.clamped(to: histogram)
                return (histogram, Self.count(first, filters: ranged, histogram: histogram, statistics: statistics), allBrands, ranged.dateRange)
            }.value
            guard mine == serial else { return }
            brandOrder = quick.2
            histogram = quick.0
            self.filters.dateRange = quick.3
            if groups.isEmpty {
                groups[first.id] = quick.1.groups
                countedBy[first.id] = quick.1.dimension
            }
        }
        let result = await Task.detached(priority: .userInitiated) { () -> Loaded in
            let statistics = Statistics(store: store)
            let histogram = (try? statistics.monthHistogram(filters: filters)) ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
            // The remembered range on the track as it is now: clamped after a rescan,
            // an open end reaching whatever is newest.
            var filters = filters
            filters.dateRange = chosen?.clamped(to: histogram)
            var groups: [String: [GroupCount]] = [:]
            var countedBy: [String: String] = [:]
            for statistic in Statistic.standard {
                let counted = Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics)
                groups[statistic.id] = counted.groups
                countedBy[statistic.id] = counted.dimension
            }
            var crop: Double?
            if let lens = filters.lens {
                crop = try? statistics.cropFactor(forLens: lens, filters: filters)
            }
            var unranged = filters
            unranged.lens = nil
            unranged.dateRange = nil
            let photoCount = Self.photoCount(store: store, filters: filters)
            // The lens picker lists every lens of the source, whatever the range (M14-04).
            let allLenses = filters.dateRange == nil ? groups["lenses"] ?? []
                : (try? statistics.groupedCounts(.lensName, filters: unranged)) ?? []
            return Loaded(groups: groups, countedBy: countedBy, allLenses: allLenses,
                          // Colours hold still whatever the range: a lens keeps its brand's colour.
                          lensBrands: (try? statistics.lensBrands(filters: unranged)) ?? [:],
                          photoCount: photoCount,
                          rangeCount: Self.rangeCount(store: store, filters: filters, photoCount: photoCount),
                          brandOrder: (try? statistics.brandOrder()) ?? [],
                          sourceCount: ((try? store.sources()) ?? []).count,
                          coverage: Self.coverage(store: store, sourceId: sourceId), lensCropFactor: crop,
                          histogram: histogram, range: filters.dateRange)
        }.value
        guard mine == serial else { return }
        var loaded = result.groups
        var loadedBy = result.countedBy
        // The lens changed while counting: its own reload has the right focal lengths.
        if self.lens != filters.lens {
            loaded["focalLengths"] = groups["focalLengths"]
            loadedBy["focalLengths"] = countedBy["focalLengths"]
        }
        withAnimation(firstLoad ? nil : Self.change) {
            groups = loaded
            countedBy = loadedBy
            lensBrands = result.lensBrands
            photoCount = result.photoCount
            rangeCount = result.rangeCount
            sourceCount = result.sourceCount
            headerCoverage = result.coverage
            brandOrder = result.brandOrder
            histogram = result.histogram
            self.filters.dateRange = result.range
            lenses = result.allLenses.filter { !$0.isUnknown }
            if self.lens != nil { lensCropFactor = result.lensCropFactor }
        }
    }

    private struct Loaded: Sendable {
        var groups: [String: [GroupCount]]
        var countedBy: [String: String]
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
    }

    /// How a re-counted chart moves to its new numbers.
    static let change = Animation.easeInOut(duration: 0.35)

    nonisolated private static func photoCount(store: MediaStore, filters: FilterSet) -> Int {
        let ids = filters.sourceIds.map(Array.init) ?? ((try? store.sources()) ?? []).map(\.id)
        return ids.reduce(0) { $0 + ((try? store.itemCount(inSource: $1, kind: .photo)) ?? 0) }
    }

    /// Apple Photos camera details come from file headers read in pass two.
    nonisolated private static func coverage(store: MediaStore, sourceId: Int64?) -> ApplePhotosHeaderPass.Coverage? {
        guard let photos = (try? store.sources())?.first(where: { $0.kind == ApplePhotosSource.kind }),
              sourceId == nil || sourceId == photos.id else { return nil }
        return try? ApplePhotosHeaderPass.coverage(store: store, sourceId: photos.id)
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
        if range != filters.dateRange {
            filters.dateRange = range
        }
        if final {
            rangeTrailing?.cancel()
            rangeTrailing = nil
            _ = rangeThrottle.scanEnded(at: .now)
            // M14-05: remembered for this source, open ends as open.
            chosenRange = range
            rangeMemory.save(range, for: sourceId)
            Task { await load() }
            return
        }
        switch rangeThrottle.changed(at: .now) {
        case .now:
            Task { await recountForRange() }
        case .after(let wait):
            rangeTrailing = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                self.rangeThrottle.scheduledRefreshRan(at: .now)
                await self.recountForRange()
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
    private func recountForRange() async {
        guard !groups.isEmpty else { return }
        let mine = serial
        liveSerial += 1
        let myLive = liveSerial
        let store = store, statistic = selected, filters = filters, histogram = histogram, photoCount = photoCount
        let start = ContinuousClock.now
        let result = await Task.detached(priority: .userInitiated) { () -> ((groups: [GroupCount], dimension: String), Int) in
            let counted = Self.count(statistic, filters: filters, histogram: histogram, statistics: Statistics(store: store))
            return (counted, Self.rangeCount(store: store, filters: filters, photoCount: photoCount))
        }.value
        lastRecount = ContinuousClock.now - start
        guard mine == serial, myLive == liveSerial, filters == self.filters else { return }
        groups[statistic.id] = result.0.groups
        countedBy[statistic.id] = result.0.dimension
        rangeCount = result.1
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
    #endif

    // MARK: live refresh while a scan runs (M10-01)

    private var throttle = RefreshThrottle(interval: .seconds(2))
    private var trailing: Task<Void, Never>?

    /// A scan feeding this view committed more: re-count the statistic on
    /// screen, at most about every two seconds.
    func dataChanged() {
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
        let mine = serial
        liveSerial += 1
        let myLive = liveSerial
        let store = store, sourceId = sourceId, statistic = selected
        var filters = filters
        filters.sourceIds = await Task.detached { Self.sources(store: store, sourceId: sourceId) }.value
        let asked = filters, chosen = chosenRange
        let result = await Task.detached(priority: .userInitiated) { () -> Refreshed in
            let statistics = Statistics(store: store)
            let histogram = (try? statistics.monthHistogram(filters: filters)) ?? MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 0)
            // A range set during a first scan is kept as the track grows.
            var filters = filters
            filters.dateRange = chosen?.clamped(to: histogram)
            let counted = Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics)
            let photoCount = Self.photoCount(store: store, filters: filters)
            return Refreshed(range: filters.dateRange, counted: counted, photoCount: photoCount,
                             rangeCount: Self.rangeCount(store: store, filters: filters, photoCount: photoCount),
                             coverage: Self.coverage(store: store, sourceId: sourceId),
                             sourceCount: ((try? store.sources()) ?? []).count, histogram: histogram)
        }.value
        guard mine == serial, myLive == liveSerial, asked.lens == self.filters.lens, chosen == chosenRange else { return }
        self.filters.sourceIds = asked.sourceIds
        self.filters.dateRange = result.range
        withAnimation(Self.change) {
            groups[statistic.id] = result.counted.groups
            countedBy[statistic.id] = result.counted.dimension
            photoCount = result.photoCount
            rangeCount = result.rangeCount
            headerCoverage = result.coverage
            sourceCount = result.sourceCount
            histogram = result.histogram
        }
    }

    private struct Refreshed: Sendable {
        var range: DateRange?
        var counted: (groups: [GroupCount], dimension: String)
        var photoCount: Int
        var rangeCount: Int
        var coverage: ApplePhotosHeaderPass.Coverage?
        var sourceCount: Int
        var histogram: MonthHistogram
    }

    /// Reloads the focal lengths statistic for the picked lens.
    func loadFocalLengths() async {
        guard let statistic = Statistic.standard.first(where: { $0.id == "focalLengths" }) else { return }
        let mine = serial
        let store = store, filters = filters, histogram = histogram
        let (counted, crop) = await Task.detached(priority: .userInitiated) { () -> ((groups: [GroupCount], dimension: String), Double?) in
            let statistics = Statistics(store: store)
            let counted = Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics)
            let crop = filters.lens.flatMap { try? statistics.cropFactor(forLens: $0, filters: filters) }
            return (counted, crop)
        }.value
        guard mine == serial, filters.lens == self.filters.lens else { return }
        groups[statistic.id] = counted.groups
        countedBy[statistic.id] = counted.dimension
        lensCropFactor = crop
    }

    /// The crop factor the picked lens was used at, for its prime markers.
    private(set) var lensCropFactor: Double?

    // MARK: chart style, remembered per statistic

    func chartStyle(for statistic: Statistic) -> ChartStyle {
        guard let raw = defaults.string(forKey: "chartStyle.\(statistic.id)"), let style = ChartStyle(rawValue: raw),
              statistic.charts.contains(style) else { return statistic.defaultChart }
        return style
    }

    func setChartStyle(_ style: ChartStyle, for statistic: Statistic) {
        guard statistic.charts.contains(style) else { return }
        defaults.set(style.rawValue, forKey: "chartStyle.\(statistic.id)")
        revision += 1
    }

    /// Bumped when a stored choice changes, so views re-read it.
    private(set) var revision = 0

    /// The statistic as it is drawn: Years becomes Month for a short range.
    func shown(_ statistic: Statistic) -> Statistic {
        if statistic.fillsYearGaps, countedBy[statistic.id] == Dimension.month.id { return statistic.byMonth() }
        return statistic
    }

    func summary(for statistic: Statistic) -> StatisticSummary? {
        _ = revision
        guard let groups = groups[statistic.id] else { return nil }
        let shown = shown(statistic)
        // With a range, Years folds only what lies before the track, and by month fills the whole range.
        var timeAxis: TimeAxis?
        if statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start {
            timeAxis = TimeAxis(start: start, months: shown.dimension.id == Dimension.month.id ? range.resolved(in: histogram) : nil)
        }
        // Summarised by the dimension actually counted: with all lenses, focal
        // lengths are 35mm equivalents and their long tail folds (M6-06).
        let counted = shown.dimension.id == Dimension.month.id ? shown : shown.withDimension(statistic.dimension(lens: lens))
        return StatisticSummary(groups: groups, statistic: counted, chart: chartStyle(for: statistic), timeAxis: timeAxis)
    }

    var isLoaded: Bool { !groups.isEmpty }
}
