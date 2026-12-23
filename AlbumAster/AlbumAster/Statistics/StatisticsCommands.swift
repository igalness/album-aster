import AsterCore
import SwiftUI

/// What the statistics screen offers the keyboard and the View menu (M17-03).
/// The screen publishes it while it shows and no sheet is up; each action is
/// `nil` where it does not apply, and the menu item is then disabled.
@MainActor
struct StatisticsCommands {
    /// Read when a command runs or the menu is drawn, never kept from earlier: the
    /// published value can lag behind the screen (seen under XCUI, with a button focused).
    let model: StatisticsModel
    let back: () -> Void
    /// Escape's step: from a lens's page to the list, else to the sources (M36-04).
    let stepBack: () -> Void
    /// One source, not the sample, and nothing scanning.
    let rescan: (() -> Void)?
    let copyShareImage: () -> Void
    let openShareSheet: () -> Void
    /// M25-03: the Save view sheet for the screen's choices.
    let openSaveSheet: () -> Void

    var selected: Statistic { model.selected }
    /// M28-04: the place on the strip, a statistic or My gear; what walks the strip walks these.
    var place: StripPlace { model.place }
    func select(_ place: StripPlace) { model.place = place }
    /// M32-02: a tab of the strip, as a click on it does: 04 Lenses opens on the view used last.
    func open(_ tab: StripTab) { model.open(tab) }
    /// My gear shows: no chart, split, range, share image or saved view to make here.
    private var onGear: Bool { model.showsGear }
    /// M36-04: a lens's page shows: it has no chart kind, split, Smaller items or saved view, and
    /// no share image until M37.
    var onLensPage: Bool { model.lensPage != nil }
    private var noList: Bool { onGear || onLensPage }

    /// Left and Right change statistic; not while a range handle has the keys or the lens list is open.
    var arrowsFree: Bool { !model.keysHeld }

    private var index: Int { StripPlace.all.firstIndex(of: place) ?? 0 }
    /// The place before the one showing; `nil` at the first.
    var previous: StripPlace? { index > 0 ? StripPlace.all[index - 1] : nil }
    /// The place after the one showing; `nil` at the last, My gear.
    var next: StripPlace? { index + 1 < StripPlace.all.count ? StripPlace.all[index + 1] : nil }

    /// M24-02: the next of the kinds the statistic has, in the switch's order, where it has
    /// more than one. Not while a split is on: the chart is bars then (M19-04).
    var canNextChartKind: Bool { !noList && selected.switchKinds.count > 1 && model.split(for: selected) == nil }
    func nextChartKind() {
        let statistic = model.selected
        guard canNextChartKind, let next = statistic.nextChartKind(after: model.chartStyle(for: statistic)) else { return }
        model.setChartStyle(next, for: statistic)
    }

    /// M28-02: the list's "Smaller items" opens and closes; not where the list has none.
    var hasSmallerItems: Bool { !noList && model.hasSmallerItems }
    var smallerOpen: Bool { model.smallerOpen(for: selected) }
    func toggleSmallerItems() {
        guard hasSmallerItems else { return }
        model.setSmallerOpen(!smallerOpen, for: selected)
    }

    /// M20-03: the splits the statistic showing allows (none on Focal lengths), the one
    /// chosen, and choosing one.
    var splits: [Split] { noList ? [] : selected.splits }
    var split: Split? { model.split(for: selected) }
    func setSplit(_ split: Split?) { model.setSplit(split, for: selected) }

    /// A date range is set.
    var canResetRange: Bool { !onGear && model.dateRange != nil }
    func resetRange() { model.resetRange() }

    /// The statistic has something to draw.
    var canShare: Bool { !noList && model.canShare }

    /// M25-03: Save View… works: something to draw, and fewer than twenty views saved.
    var canSaveView: Bool { !noList && model.canShare && !model.savedViews.views.isFull }
    /// The saved views, in the order saved, and the one the screen matches.
    var savedViews: [SavedView] { model.savedViews.views.views }
    var tickedView: String? { model.savedViews.views.matching(model.savedState)?.name }
    /// Opening a view: not while a list is open over the screen.
    var canOpenView: Bool { !model.listOpen }
    func open(_ view: SavedView) { if canOpenView { model.apply(view) } }
}

extension FocusedValues {
    @Entry var statisticsCommands: StatisticsCommands?
}

/// The View menu's statistics items, with their shortcuts (M17-03). Escape also
/// goes back; it is the screen's own key, so the menu shows Command-[.
struct ViewCommands: Commands {
    @FocusedValue(\.statisticsCommands) private var commands

    private var arrowsFree: Bool { commands?.arrowsFree == true }

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Back to Sources") { commands?.back() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(commands == nil)
            // M36-04: from a lens's page to the list. Escape is the menu's only on a page with nothing
            // else holding the keys, as for the arrows below. Should the menu lag behind the
            // screen, the key does what it does on the screen.
            Button("All Lenses") { commands?.stepBack() }
                .keyboardShortcut(commands?.onLensPage == true && arrowsFree ? KeyboardShortcut(.escape, modifiers: []) : nil)
                .disabled(commands?.onLensPage != true)
            Divider()
            // A menu item takes its key even while disabled, so the arrows are the menu's
            // only while they change statistic; otherwise they stay with the grid or a handle.
            Button("Previous Statistic") { if commands?.arrowsFree == true, let previous = commands?.previous { commands?.select(previous) } }
                .keyboardShortcut(arrowsFree ? KeyboardShortcut(.leftArrow, modifiers: []) : nil)
                .disabled(!arrowsFree || commands?.previous == nil)
            Button("Next Statistic") { if commands?.arrowsFree == true, let next = commands?.next { commands?.select(next) } }
                .keyboardShortcut(arrowsFree ? KeyboardShortcut(.rightArrow, modifiers: []) : nil)
                .disabled(!arrowsFree || commands?.next == nil)
            // M32-02: the seven places on Command-1 to Command-7, the views of 04 Lenses under it,
            // set in. Command-8 and Command-9 do nothing.
            ForEach(StripTab.all) { tab in
                Button(tab.title) { commands?.open(tab) }
                    .keyboardShortcut(KeyEquivalent(Character(String(tab.number))), modifiers: .command)
                    .disabled(commands == nil)
                if tab.hasViews {
                    ForEach(tab.places) { place in
                        Button(Self.viewTitle(place.title)) { commands?.select(place) }
                            .disabled(commands == nil)
                    }
                }
            }
            Divider()
            Button("Next Chart Kind") { commands?.nextChartKind() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(commands?.canNextChartKind != true)
            // M28-02: reads Hide while the rows show; disabled where the list has no "Smaller items". No shortcut.
            Button(commands?.hasSmallerItems == true && commands?.smallerOpen == true ? "Hide Smaller Items" : "Show Smaller Items") {
                commands?.toggleSmallerItems()
            }
            .disabled(commands?.hasSmallerItems != true)
            // M20-03: None and the statistic's splits, the current one ticked. No key
            // equivalent. Disabled with the other items, and on Focal lengths.
            // AppKit enables an item with a submenu whenever it updates the menu, so the
            // items inside are disabled too: on the grid and on Focal lengths only None shows, greyed.
            Menu("Split By") {
                splitItem("None", nil)
                ForEach(commands?.splits ?? []) { split in splitItem(split.name, split) }
            }
            .disabled(commands?.splits.isEmpty != false)
            // M25-03: Save View… and the saved views, the current one ticked. Disabled with the
            // other items; Save View… also at twenty views and with nothing to draw. AppKit keeps
            // a submenu's item enabled, so its items are disabled too.
            Button("Save View…") { if commands?.canSaveView == true { commands?.openSaveSheet() } }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(commands?.canSaveView != true)
            Menu("Saved Views") {
                if commands?.savedViews.isEmpty != false {
                    Button("No Saved Views") {}.disabled(true)
                }
                ForEach(Array((commands?.savedViews ?? []).enumerated()), id: \.element.name) { _, view in
                    Toggle(view.name, isOn: Binding(get: { commands?.tickedView == view.name },
                                                    set: { if $0, let view = commands?.savedViews.first(where: { $0.name == view.name }) { commands?.open(view) } }))
                        .disabled(commands?.canOpenView != true)
                }
            }
            .disabled(commands == nil || commands?.savedViews.isEmpty != false)
            Button("Reset Date Range") { commands?.resetRange() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(commands?.canResetRange != true)
            Button("Rescan Source") { commands?.rescan?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(commands?.rescan == nil)
            Divider()
            Button("Copy Share Image") { if commands?.canShare == true { commands?.copyShareImage() } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(commands?.canShare != true)
            Button("Share Image…") { if commands?.canShare == true { commands?.openShareSheet() } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(commands?.canShare != true)
            Divider()
        }
    }

    /// A view of 04 Lenses in the menu, set in under the tab: the menu has no indent of its own.
    static func viewTitle(_ title: String) -> String { "\u{2003}\(title)" }

    private func splitItem(_ title: String, _ split: Split?) -> some View {
        Toggle(title, isOn: Binding(get: { commands != nil && commands?.split == split }, set: { if $0 { commands?.setSplit(split) } }))
            .disabled(commands?.splits.isEmpty != false)
    }
}
