import AsterCore
import Foundation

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

    var selected: Statistic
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

    /// Loads every statistic, the one showing first. Safe to await before rendering.
    func load() async {
        let store = store, sourceId = sourceId
        let filters = await Task.detached { Self.filters(store: store, sourceId: sourceId) }.value
        let first = selected
        // The statistic on screen and the brand ranking, so the chart draws at once.
        let (firstGroups, allBrands) = await Task.detached(priority: .userInitiated) { () -> ([GroupCount], [String]) in
            let statistics = Statistics(store: store)
            // Brand colours come from the ranking of all real sources together, so a
            // brand has one colour whichever source is open.
            let allBrands = (try? statistics.brandOrder()) ?? []
            let groups = (try? statistics.groupedCounts(first.dimension(lens: nil), measure: first.measure, filters: filters)) ?? []
            return (groups, allBrands)
        }.value
        brandOrder = allBrands
        if groups.isEmpty { groups[first.id] = firstGroups }
        let result = await Task.detached(priority: .userInitiated) { () -> ([String: [GroupCount]], [String: String], Int, [String]) in
            let statistics = Statistics(store: store)
            var groups: [String: [GroupCount]] = [first.id: firstGroups]
            for statistic in Statistic.standard where statistic.id != first.id {
                groups[statistic.id] = (try? statistics.groupedCounts(statistic.dimension(lens: nil), measure: statistic.measure, filters: filters)) ?? []
            }
            let brands = (try? statistics.lensBrands(filters: filters)) ?? [:]
            let ids = filters.sourceIds.map(Array.init) ?? ((try? store.sources()) ?? []).map(\.id)
            let photos = ids.reduce(0) { $0 + ((try? store.itemCount(inSource: $1, kind: .photo)) ?? 0) }
            return (groups, brands, photos, allBrands)
        }.value
        groups = result.0
        lensBrands = result.1
        photoCount = result.2
        sourceCount = ((try? store.sources()) ?? []).count
        headerCoverage = await Task.detached { [sourceId] () -> ApplePhotosHeaderPass.Coverage? in
            // Apple Photos camera details come from file headers read in pass two.
            guard let photos = (try? store.sources())?.first(where: { $0.kind == ApplePhotosSource.kind }),
                  sourceId == nil || sourceId == photos.id else { return nil }
            return try? ApplePhotosHeaderPass.coverage(store: store, sourceId: photos.id)
        }.value
        brandOrder = result.3
        lenses = (groups["lenses"] ?? []).filter { !$0.isUnknown }
        if lens != nil { await loadFocalLengths() }
    }

    /// Reloads the focal lengths statistic for the picked lens.
    func loadFocalLengths() async {
        guard let statistic = Statistic.standard.first(where: { $0.id == "focalLengths" }) else { return }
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
