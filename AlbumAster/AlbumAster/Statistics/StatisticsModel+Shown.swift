import AsterCore
import Foundation
import SwiftUI

/// What the screen shows of the counts: chart styles, Smaller items, saved views, the share cards.
extension StatisticsModel {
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

    /// The list's scroll view is where `scroll` puts it.
    func smallerScrolled(_ scroll: SmallerScroll) {
        if smallerScroll == scroll { smallerScroll = nil }
    }

    nonisolated static func smallerOpenKey(_ statistic: Statistic) -> String { "smallerOpen.\(statistic.id)" }

    /// The statistic showing has a "Smaller items" row in its list (View › Show Smaller Items).
    var hasSmallerItems: Bool { summary(for: selected)?.smallerRow != nil }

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

    /// The summary, and the statistic as it was summarised.
    func summarised(_ statistic: Statistic) -> (Statistic, StatisticSummary)? {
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

    var isLoaded: Bool { !groups.isEmpty }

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
