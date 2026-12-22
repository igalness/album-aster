import AsterCore
import Foundation

/// Where the screen is (M28-04): a statistic, or My gear. M32-02: what the arrows walk, in
/// order: every statistic, the four views of 04 Lenses among them, then My gear. The strip
/// shows these by their tab (`StripTab`).
enum StripPlace: Hashable, Identifiable {
    case statistic(Statistic)
    case gear

    /// In the order Left and Right walk them: Brands to Countries, then My gear.
    static var all: [StripPlace] { Statistic.standard.map(StripPlace.statistic) + [.gear] }

    var id: String {
        switch self {
        case .statistic(let statistic): statistic.id
        case .gear: "gear"
        }
    }

    /// The tab's number on the strip: 1 to 7.
    var number: Int { StripTab.tab(of: self).number }

    var title: String {
        switch self {
        case .statistic(let statistic): statistic.title
        case .gear: "My gear"
        }
    }

    /// The strip's seven names and SAVED stay on one line, at the minimum window too: the space
    /// between names shrinks from 22 to no less than 14; then "My gear" reads "Gear". The type
    /// never shrinks.
    static let steps: [(spacing: CGFloat, short: Bool)] = [(22, false), (20, false), (18, false), (16, false), (14, false), (14, true)]
}

/// M32-02: the seven places on the strip, 01 Brands to 07 My gear. Each tab is one place to go
/// to, except 04 Lenses, whose views (Lenses, Focal ranges, Focal lengths, Apertures; Stops down
/// from M33) are chosen on a second row under the strip. Command-1 to Command-7 open them.
struct StripTab: Identifiable, Hashable {
    /// The strip button's id, `statistic.<id>`: the statistic's id, "lenses" for tab 04, "gear".
    let id: String
    /// 1 to 7: the strip's number and the Command key.
    let number: Int
    let title: String
    /// The title at the minimum window when the names do not fit otherwise.
    let shortTitle: String
    /// The places the tab shows; more than one only on 04 Lenses, in the row's order.
    let places: [StripPlace]

    var hasViews: Bool { places.count > 1 }

    /// The views of 04 Lenses, in the row's order. M33 adds Stops down at the end.
    static let lensViewIds = ["lenses", "focalRanges", "focalLengths", "apertures", "stopsDown"]
    /// The row's five names in M33, for checking now that the row has room for them.
    static let lensViewTitlesWithStopsDown = ["Lenses", "Focal ranges", "Focal lengths", "Apertures", "Stops down"]

    static let all: [StripTab] = {
        let byId = Dictionary(uniqueKeysWithValues: Statistic.standard.map { ($0.id, $0) })
        func one(_ id: String) -> StripTab {
            let statistic = byId[id]!
            return StripTab(id: id, number: statistic.number, title: statistic.title, shortTitle: statistic.title,
                            places: [.statistic(statistic)])
        }
        let lenses = StripTab(id: "lenses", number: 4, title: "Lenses", shortTitle: "Lenses",
                              places: lensViewIds.map { .statistic(byId[$0]!) })
        let gear = StripTab(id: "gear", number: 7, title: "My gear", shortTitle: "Gear", places: [.gear])
        return [one("brands"), one("cameras"), one("phoneCameras"), lenses, one("years"), one("countries"), gear]
    }()

    static var lenses: StripTab { all[3] }

    /// The tab a place is on.
    static func tab(of place: StripPlace) -> StripTab {
        all.first { $0.places.contains(place) } ?? all[0]
    }

    func contains(_ place: StripPlace) -> Bool { places.contains(place) }
}

/// My gear's state on one screen (M28-04): the gear of the open source with the user's ticks,
/// the view of the list (Mine, Cameras or Lenses) and its order, and Another's step. Everything it
/// shows is the core's `GearList`; this keeps what the screen adds: an order that stays put
/// while ticks change, and the step.
@MainActor @Observable
final class GearModel {
    /// M29-00d: three views, in this order. Cameras and Lenses each hold everything of their
    /// kind, most photos first; Mine the ticked gear, longest unused first.
    enum ListView: String, CaseIterable {
        case mine
        case cameras
        case lenses

        var title: String {
            switch self {
            case .mine: "Mine"
            case .cameras: "Cameras"
            case .lenses: "Lenses"
            }
        }
    }

    /// A group of rows in the order set when the tab opened or the switch changed.
    struct Section: Identifiable {
        /// "Cameras" or "Lenses" on those views; none on Mine.
        let title: String?
        /// How many there are, past the rows shown too.
        let count: Int
        let ids: [String]
        /// Past 500 rows: how many more.
        let beyond: Int
        var id: String { title ?? "mine" }
    }

    private let store: MediaStore
    private let memory: OwnedGearMemory
    private(set) var owned: OwnedGear
    /// What the one gear query gave for the open source; `nil` until counted.
    private(set) var uses: [GearUse]?
    /// M29-01: the panel's years and "mostly", counted with the gear; `nil` until counted.
    private(set) var panelCounts: GearPanelCounts?
    private(set) var list: GearList?
    var view: ListView = .cameras
    private(set) var sections: [Section] = []
    /// Another's step through the candidates; not remembered, back to the first on opening.
    private(set) var step = 0
    /// Renders and tests: the day taken as today (a Debug launch argument, `-today 2026-12-07`).
    var fixedToday: Day?
    @ObservationIgnored private var countedSources: Set<Int64>?

    init(store: MediaStore, defaults: UserDefaults) {
        self.store = store
        memory = OwnedGearMemory(defaults: defaults)
        owned = memory.load()
        fixedToday = Self.launchToday
    }

    var today: Day { fixedToday ?? Day.today() }

    private static var launchToday: Day? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "-today"), index + 1 < arguments.count { return Day(key: arguments[index + 1]) }
        #endif
        return nil
    }

    /// M29-03: the count running, for which sources, and a number that only its own landing has.
    @ObservationIgnored private var counting: Task<Void, Never>?
    @ObservationIgnored private var countingSources: Set<Int64>?
    @ObservationIgnored private var countSerial = 0
    /// A scan changed the sources since the last count: what is shown stays until the next lands.
    @ObservationIgnored private var stale = false

    private struct Counted: Sendable {
        let uses: [GearUse]
        let panel: GearPanelCounts?
    }

    /// M29-03: counts the gear of `filters`' sources ahead (when the statistics screen opens and
    /// when the sources change, with the screen's other counts), unless it is counted or counting.
    func countAhead(filters: FilterSet) {
        _ = count(filters, priority: .utility)
    }

    /// The count for `filters`' sources: `nil` when it is counted already, else the one running,
    /// started if need be. The date range and lens play no part.
    private func count(_ filters: FilterSet, priority: TaskPriority) -> Task<Void, Never>? {
        if uses != nil, !stale, countedSources == filters.sourceIds { return nil }
        if let counting, countingSources == filters.sourceIds { return counting }
        counting?.cancel()
        countSerial += 1
        let mine = countSerial, store = store, today = today, sources = filters.sourceIds
        var counted = filters
        counted.dateRange = nil
        counted.lens = nil
        let task = Task.detached(priority: priority) { [weak self] in
            let statistics = Statistics(store: store)
            guard let uses = try? statistics.gearUse(filters: counted, today: today), !Task.isCancelled else { return }
            let panel = try? await statistics.cancellableGearPanelCounts(filters: counted)
            guard !Task.isCancelled else { return }
            await self?.land(Counted(uses: uses, panel: panel), sources: sources, serial: mine)
        }
        counting = task
        countingSources = sources
        #if DEBUG
        countsStarted += 1
        #endif
        return task
    }

    #if DEBUG
    /// For `-checkCountAhead`: counts started, and whether the sources' count is in and current.
    @ObservationIgnored private(set) var countsStarted = 0
    var countedAhead: Bool { uses != nil && !stale && counting == nil }
    #endif

    /// A count lands: the numbers and last use are new, ticks are kept, and no row moves: gear new
    /// to a view is put at its end. The pick stays, unless its gear is no longer a candidate.
    private func land(_ counted: Counted, sources: Set<Int64>?, serial: Int) {
        guard serial == countSerial else { return }
        counting = nil
        countingSources = nil
        let before = currentPick, step = step
        uses = counted.uses
        panelCounts = counted.panel
        countedSources = sources
        stale = false
        // Ticks made meanwhile under another source are the same ticks: they start the pick over.
        let stored = memory.load(), ticksChanged = stored != owned
        owned = stored
        list = GearList(uses: counted.uses, owned: owned)
        self.step = ticksChanged ? TakeOut.stepAfterTicksChange
            : currentPick.map { TakeOut.step(from: before, at: step, to: $0) } ?? 0
        guard !sections.isEmpty else { return }
        let fresh = ordered()
        sections = fresh.map { section in
            guard let shown = sections.first(where: { $0.id == section.id }) else { return section }
            let kept = Set(shown.ids)
            return Section(title: section.title, count: section.count, ids: shown.ids + section.ids.filter { !kept.contains($0) },
                           beyond: section.beyond)
        }
    }

    /// Counts the gear of `filters`' sources unless counted for them already (waiting for a count
    /// ahead still running rather than starting another), then puts the list in order as on
    /// opening the tab.
    func open(filters: FilterSet) async {
        if let running = count(filters, priority: .userInitiated) {
            await running.value
        } else {
            // Ticks made under another source are the same ticks.
            reloadTicks()
        }
        guard let list else { return }
        // With nothing ticked it opens on Cameras, otherwise on Mine; not remembered.
        view = list.opensOnMine ? .mine : .cameras
        step = 0
        arrange()
    }

    /// A scan changed the sources: what was counted is shown until the count again lands.
    func sourcesChanged() {
        stale = true
        counting?.cancel()
        counting = nil
        countingSources = nil
        countSerial += 1
    }

    /// M29-03: during a scan, while the tab shows, counted again the way lists refresh.
    func refresh(filters: FilterSet) async {
        if counting == nil { stale = true }
        await count(filters, priority: .userInitiated)?.value
    }

    /// Mine, Cameras or Lenses, put in order now.
    func show(_ view: ListView) {
        self.view = view
        arrange()
    }

    private func arrange() { sections = ordered() }

    /// The view's rows in the list's own order.
    private func ordered() -> [Section] {
        guard let list else { return [] }
        switch view {
        case .cameras:
            return [Section(title: "Cameras", count: list.cameras.count + list.camerasBeyond, ids: list.cameras.map(\.id), beyond: list.camerasBeyond)]
        case .lenses:
            return [Section(title: "Lenses", count: list.lenses.count + list.lensesBeyond, ids: list.lenses.map(\.id), beyond: list.lensesBeyond)]
        case .mine:
            return [Section(title: nil, count: list.mine.count, ids: list.mine.map(\.id), beyond: 0)]
        }
    }

    func row(id: String) -> GearList.Row? { list?.row(id: id) }

    /// Ticks or unticks a row, written to the settings at once. No row moves or goes.
    /// M30-00b: the ticks changed, so the pick is the first candidate again and Another starts
    /// over (`rebuild`).
    func toggle(_ row: GearList.Row) {
        owned.set(row.mark, owned: !owned.contains(row.mark))
        memory.save(owned)
        rebuild()
    }

    private var currentPick: TakeOut.Pick? {
        guard case .pick(let pick) = takeOut else { return nil }
        return pick
    }

    private func reloadTicks() {
        let stored = memory.load()
        guard stored != owned else { return }
        owned = stored
        rebuild()
    }

    /// The ticks changed: the list again, and the pick back to the first candidate.
    private func rebuild() {
        guard let uses else { return }
        list = GearList(uses: uses, owned: owned)
        step = TakeOut.stepAfterTicksChange
    }

    /// The panel: today's pick (at Another's step), or why there is none; `nil` until counted.
    var takeOut: TakeOut? { list?.takeOut(today: today) }

    /// The candidate showing.
    var pick: GearList.Row? {
        guard case .pick(let pick) = takeOut else { return nil }
        return pick.candidate(at: step)
    }

    var position: String? {
        guard case .pick(let pick) = takeOut, pick.candidates.count > 1 else { return nil }
        return pick.position(at: step)
    }

    /// The panel's "mostly" for `row`; `nil` until counted, or none known.
    func mostly(for row: GearList.Row) -> GearPartner? { panelCounts.flatMap { row.mostly(in: $0) } }

    /// The panel's years row for `row`; `nil` until counted, or with no dated photo.
    func years(for row: GearList.Row) -> GearYears? { panelCounts.flatMap { GearYears(row: row, counts: $0) } }

    /// M29-04: "Another, 2 of 6".
    var anotherSpoken: String? {
        guard case .pick(let pick) = takeOut, pick.candidates.count > 1 else { return nil }
        return pick.another(at: step)
    }

    func another() {
        guard case .pick(let pick) = takeOut else { return }
        step = pick.next(after: step)
    }
}

#if DEBUG
extension GearModel {
    /// M34-01: My gear's count is running (for the interaction timing).
    var timingCounting: Bool { counting != nil }
}
#endif
