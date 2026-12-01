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
    /// One source, not the sample, and nothing scanning.
    let rescan: (() -> Void)?
    let copyShareImage: () -> Void
    let openShareSheet: () -> Void

    var selected: Statistic { model.selected }
    func select(_ statistic: Statistic) { model.selected = statistic }

    /// Left and Right change statistic; not while a range handle has the keys or the lens list is open.
    var arrowsFree: Bool { !model.keysHeld }

    private var index: Int { Statistic.standard.firstIndex(of: selected) ?? 0 }
    /// The statistic before the one showing; `nil` at the first.
    var previous: Statistic? { index > 0 ? Statistic.standard[index - 1] : nil }
    /// The statistic after the one showing; `nil` at the last.
    var next: Statistic? { index + 1 < Statistic.standard.count ? Statistic.standard[index + 1] : nil }

    /// Pie and bars, where the statistic can be drawn both ways.
    /// Not while a split is on: the chart is bars then (M19-04).
    var canToggleChart: Bool { selected.charts.contains(.pie) && selected.charts.contains(.bar) && model.split(for: selected) == nil }
    func toggleChart() {
        let statistic = model.selected
        let other: ChartStyle = model.chartStyle(for: statistic) == .pie ? .bar : .pie
        if statistic.charts.contains(other) { model.setChartStyle(other, for: statistic) }
    }

    /// M20-03: the splits the statistic showing allows (none on Focal lengths), the one
    /// chosen, and choosing one.
    var splits: [Split] { selected.splits }
    var split: Split? { model.split(for: selected) }
    func setSplit(_ split: Split?) { model.setSplit(split, for: selected) }

    /// A date range is set.
    var canResetRange: Bool { model.dateRange != nil }
    func resetRange() { model.resetRange() }

    /// The statistic has something to draw.
    var canShare: Bool { model.canShare }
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
            Divider()
            // A menu item takes its key even while disabled, so the arrows are the menu's
            // only while they change statistic; otherwise they stay with the grid or a handle.
            Button("Previous Statistic") { if commands?.arrowsFree == true, let previous = commands?.previous { commands?.select(previous) } }
                .keyboardShortcut(arrowsFree ? KeyboardShortcut(.leftArrow, modifiers: []) : nil)
                .disabled(!arrowsFree || commands?.previous == nil)
            Button("Next Statistic") { if commands?.arrowsFree == true, let next = commands?.next { commands?.select(next) } }
                .keyboardShortcut(arrowsFree ? KeyboardShortcut(.rightArrow, modifiers: []) : nil)
                .disabled(!arrowsFree || commands?.next == nil)
            ForEach(Statistic.standard) { statistic in
                Button(statistic.title) { commands?.select(statistic) }
                    .keyboardShortcut(KeyEquivalent(Character(String(statistic.number))), modifiers: .command)
                    .disabled(commands == nil)
            }
            Divider()
            Button("Switch Pie and Bars") { commands?.toggleChart() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(commands?.canToggleChart != true)
            // M20-03: None and the statistic's splits, the current one ticked. No key
            // equivalent. Disabled with the other items, and on Focal lengths.
            // AppKit enables an item with a submenu whenever it updates the menu, so the
            // items inside are disabled too: on the grid and on Focal lengths only None shows, greyed.
            Menu("Split By") {
                splitItem("None", nil)
                ForEach(commands?.splits ?? []) { split in splitItem(split.name, split) }
            }
            .disabled(commands?.splits.isEmpty != false)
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

    private func splitItem(_ title: String, _ split: Split?) -> some View {
        Toggle(title, isOn: Binding(get: { commands != nil && commands?.split == split }, set: { if $0 { commands?.setSplit(split) } }))
            .disabled(commands?.splits.isEmpty != false)
    }
}
