import AsterCore
import Foundation

/// The ninth place on the strip (M28-04): the eight statistics, then My gear. `Statistic.standard`
/// stays eight; only the strip, Previous and Next, the View menu and Command-9 walk these.
enum StripPlace: Hashable, Identifiable {
    case statistic(Statistic)
    case gear

    static var all: [StripPlace] { Statistic.standard.map(StripPlace.statistic) + [.gear] }

    var id: String {
        switch self {
        case .statistic(let statistic): statistic.id
        case .gear: "gear"
        }
    }

    /// 1 to 9: the strip's number and the Command key.
    var number: Int {
        switch self {
        case .statistic(let statistic): statistic.number
        case .gear: Statistic.standard.count + 1
        }
    }

    var title: String {
        switch self {
        case .statistic(let statistic): statistic.title
        case .gear: "My gear"
        }
    }

    /// The strip's nine names and SAVED stay on one line, at the minimum window too: the space
    /// between names shrinks from 22 to no less than 14; then "My gear" reads "Gear". The type
    /// never shrinks.
    static let steps: [(spacing: CGFloat, short: Bool)] = [(22, false), (20, false), (18, false), (16, false), (14, false), (14, true)]

    /// The title at the minimum window when the names do not fit otherwise.
    var shortTitle: String {
        switch self {
        case .statistic(let statistic): statistic.title
        case .gear: "Gear"
        }
    }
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

    /// Counts the gear of `filters`' sources (its date range plays no part) unless counted for
    /// them already, then puts the list in order as on opening the tab.
    func open(filters: FilterSet) async {
        if uses == nil || countedSources != filters.sourceIds {
            let store = store
            var counted = filters
            counted.dateRange = nil
            counted.lens = nil
            let today = today
            let (uses, panel) = await Task.detached(priority: .userInitiated) {
                let statistics = Statistics(store: store)
                return ((try? statistics.gearUse(filters: counted, today: today)) ?? [], try? statistics.gearPanelCounts(filters: counted))
            }.value
            self.uses = uses
            panelCounts = panel
            countedSources = filters.sourceIds
            owned = memory.load()
            list = GearList(uses: uses, owned: owned)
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

    /// A scan changed the source: count again when the tab opens next.
    func sourcesChanged() {
        uses = nil
        panelCounts = nil
        countedSources = nil
    }

    /// Mine, Cameras or Lenses, put in order now.
    func show(_ view: ListView) {
        self.view = view
        arrange()
    }

    private func arrange() {
        guard let list else { sections = []; return }
        switch view {
        case .cameras:
            sections = [Section(title: "Cameras", count: list.cameras.count + list.camerasBeyond, ids: list.cameras.map(\.id), beyond: list.camerasBeyond)]
        case .lenses:
            sections = [Section(title: "Lenses", count: list.lenses.count + list.lensesBeyond, ids: list.lenses.map(\.id), beyond: list.lensesBeyond)]
        case .mine:
            sections = [Section(title: nil, count: list.mine.count, ids: list.mine.map(\.id), beyond: 0)]
        }
    }

    func row(id: String) -> GearList.Row? { list?.row(id: id) }

    /// Ticks or unticks a row, written to the settings at once. No row moves or goes.
    /// M29-02: the pick stays what it is, except that unticking the pick itself moves it on.
    func toggle(_ row: GearList.Row) {
        let before = currentPick
        let step = step
        owned.set(row.mark, owned: !owned.contains(row.mark))
        memory.save(owned)
        rebuild()
        if let now = currentPick { self.step = TakeOut.step(from: before, at: step, to: now) }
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

    private func rebuild() {
        guard let uses else { return }
        list = GearList(uses: uses, owned: owned)
        step = 0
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

    func another() {
        guard case .pick(let pick) = takeOut else { return }
        step = pick.next(after: step)
    }
}
