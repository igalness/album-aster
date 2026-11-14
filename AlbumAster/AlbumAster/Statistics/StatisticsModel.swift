import AsterCore
import Foundation
import SwiftUI

/// The numbers behind the statistics screen for one source: grouped counts
/// for every statistic, worked out off the main thread, plus which statistic
/// and chart style are showing and what the pointer is over.
@MainActor @Observable
final class StatisticsModel {
    let store: MediaStore
    /// One source, or `nil` for all sources.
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
    /// One lens for the focal lengths statistic; `nil` is all lenses.
    var lens: String? {
        didSet { if lens != oldValue { Task { await loadFocalLengths() } } }
    }

    private(set) var groups: [String: [GroupCount]] = [:]
    private(set) var lensBrands: [String: String] = [:]
    /// Clean brands, largest first: the order brand colours are handed out in.
    private(set) var brandOrder: [String] = []
    /// Set by the window while a scan that feeds this view is still running.
    var scanInProgress = false
    /// Set by the window while this view's results are still growing (a first
    /// scan, or Apple Photos pass two): the photo count reads "so far" (M10-01).
    var isPartial = false
    /// Sources in the store; none means nothing has been scanned yet.
    private(set) var sourceCount = 0

    /// Why a chart has nothing to draw, in plain words.
    func emptyReason(for statistic: Statistic) -> String {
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
        self.selected = selected
        self.defaults = defaults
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
    nonisolated private static func filters(store: MediaStore, sourceId: Int64?) -> FilterSet {
        if let sourceId { return FilterSet(sourceIds: [sourceId]) }
        return (try? FilterSet.allSources(in: store)) ?? FilterSet(sourceIds: [])
    }

    /// Every full load takes a number. A load, re-count or lens change keeps
    /// its results only if no newer load started meanwhile, so a slow
    /// re-count never lands on top of the reload at the end of a scan.
    private var serial = 0
    /// The same for re-counts among themselves.
    private var liveSerial = 0

    /// Loads every statistic, the one showing first. Safe to await before
    /// rendering. Also the reload when a scan ends: the selected statistic,
    /// chart style and lens stay, and the change is animated.
    func load() async {
        serial += 1
        let mine = serial
        let store = store, sourceId = sourceId, lens = lens
        let filters = await Task.detached { Self.filters(store: store, sourceId: sourceId) }.value
        let first = selected
        let firstLoad = groups.isEmpty
        if firstLoad {
            // The statistic on screen and the brand ranking, so the chart draws at once.
            let (firstGroups, allBrands) = await Task.detached(priority: .userInitiated) { () -> ([GroupCount], [String]) in
                let statistics = Statistics(store: store)
                // Brand colours come from the ranking of all real sources together, so a
                // brand has one colour whichever source is open.
                let allBrands = (try? statistics.brandOrder()) ?? []
                let groups = (try? statistics.groupedCounts(first.dimension(lens: nil), measure: first.measure, filters: filters)) ?? []
                return (groups, allBrands)
            }.value
            guard mine == serial else { return }
            brandOrder = allBrands
            if groups.isEmpty, first.id != "focalLengths" || lens == nil { groups[first.id] = firstGroups }
        }
        let result = await Task.detached(priority: .userInitiated) { () -> Loaded in
            let statistics = Statistics(store: store)
            var groups: [String: [GroupCount]] = [:]
            for statistic in Statistic.standard {
                groups[statistic.id] = (try? statistics.groupedCounts(statistic.dimension(lens: nil), measure: statistic.measure, filters: filters)) ?? []
            }
            var crop: Double?
            if let lens, let focal = Statistic.standard.first(where: { $0.id == "focalLengths" }) {
                var lensFilters = filters
                lensFilters.lens = lens
                groups[focal.id] = (try? statistics.groupedCounts(focal.dimension(lens: lens), measure: focal.measure, filters: lensFilters)) ?? []
                crop = try? statistics.cropFactor(forLens: lens, filters: lensFilters)
            }
            return Loaded(groups: groups, lensBrands: (try? statistics.lensBrands(filters: filters)) ?? [:],
                          photoCount: Self.photoCount(store: store, filters: filters),
                          brandOrder: (try? statistics.brandOrder()) ?? [],
                          sourceCount: ((try? store.sources()) ?? []).count,
                          coverage: Self.coverage(store: store, sourceId: sourceId), lensCropFactor: crop)
        }.value
        guard mine == serial else { return }
        var loaded = result.groups
        // The lens changed while counting: its own reload has the right focal lengths.
        if self.lens != lens { loaded["focalLengths"] = groups["focalLengths"] }
        withAnimation(firstLoad ? nil : Self.change) {
            groups = loaded
            lensBrands = result.lensBrands
            photoCount = result.photoCount
            sourceCount = result.sourceCount
            headerCoverage = result.coverage
            brandOrder = result.brandOrder
            lenses = (result.groups["lenses"] ?? []).filter { !$0.isUnknown }
            if lens != nil { lensCropFactor = result.lensCropFactor }
        }
    }

    private struct Loaded: Sendable {
        var groups: [String: [GroupCount]]
        var lensBrands: [String: String]
        var photoCount: Int
        var brandOrder: [String]
        var sourceCount: Int
        var coverage: ApplePhotosHeaderPass.Coverage?
        var lensCropFactor: Double?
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

    /// Re-counts only the statistic on screen, with the photo count and
    /// camera-details coverage; the others are counted when picked or when the scan ends.
    func refreshLive() async {
        guard !groups.isEmpty else { return await load() }
        let mine = serial
        liveSerial += 1
        let myLive = liveSerial
        let store = store, sourceId = sourceId, statistic = selected, lens = statistic.id == "focalLengths" ? lens : nil
        let result = await Task.detached(priority: .userInitiated) { () -> ([GroupCount], Int, ApplePhotosHeaderPass.Coverage?, Int) in
            var filters = Self.filters(store: store, sourceId: sourceId)
            filters.lens = lens
            let groups = (try? Statistics(store: store).groupedCounts(statistic.dimension(lens: lens), measure: statistic.measure, filters: filters)) ?? []
            filters.lens = nil
            return (groups, Self.photoCount(store: store, filters: filters), Self.coverage(store: store, sourceId: sourceId),
                    ((try? store.sources()) ?? []).count)
        }.value
        guard mine == serial, myLive == liveSerial, lens == (statistic.id == "focalLengths" ? self.lens : nil) else { return }
        withAnimation(Self.change) {
            groups[statistic.id] = result.0
            photoCount = result.1
            headerCoverage = result.2
            sourceCount = result.3
        }
    }

    /// Reloads the focal lengths statistic for the picked lens.
    func loadFocalLengths() async {
        guard let statistic = Statistic.standard.first(where: { $0.id == "focalLengths" }) else { return }
        let mine = serial
        let store = store, sourceId = sourceId
        var filters = await Task.detached { Self.filters(store: store, sourceId: sourceId) }.value
        filters.lens = lens
        let lens = lens
        let (groups, crop) = await Task.detached(priority: .userInitiated) { () -> ([GroupCount], Double?) in
            let statistics = Statistics(store: store)
            let groups = (try? statistics.groupedCounts(statistic.dimension(lens: lens), measure: statistic.measure, filters: filters)) ?? []
            let crop = lens.flatMap { try? statistics.cropFactor(forLens: $0, filters: filters) }
            return (groups, crop)
        }.value
        guard mine == serial else { return }
        self.groups[statistic.id] = groups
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

    func summary(for statistic: Statistic) -> StatisticSummary? {
        _ = revision
        guard let groups = groups[statistic.id] else { return nil }
        // Summarised by the dimension actually counted: with all lenses, focal
        // lengths are 35mm equivalents and their long tail folds (M6-06).
        return StatisticSummary(groups: groups, statistic: statistic.withDimension(statistic.dimension(lens: lens)),
                                chart: chartStyle(for: statistic))
    }

    var isLoaded: Bool { !groups.isEmpty }
}
