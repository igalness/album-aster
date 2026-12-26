import AsterCore
import SwiftUI

struct StatisticList: View {
    let model: StatisticsModel
    let statistic: Statistic
    let summary: StatisticSummary
    let colors: [String: Color]
    var rescanSource: (Int64) -> (() -> Void)? = { _ in nil }
    var rescanSources: ([Int64]) -> (() -> Void)? = { _ in nil }
    /// M20-01: with a split, each row's strip and "mostly" line.
    var split: SplitSummary?
    var splitColors: [String: Color] = [:]
    /// M24-01: with Over time drawn, each row's strip of cells and its span line.
    var overTime: OverTimeSummary?
    var addICloudDetails: (() -> Void)?
    var scrolls = true
    var atEnd = false

    @Environment(\.accentColors) private var accent

    /// M15-00: the column is laid out by `ListColumnLayout`, which ends the
    /// list on a whole row with its rule, and steps the headline down at short
    /// window heights so at least four whole rows always show.
    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("list body")
        #endif
        ListColumnLayout(atEnd: atEnd) {
            // The headline in steps, largest first; the layout offers the height left after four rows.
            ViewThatFits(in: .vertical) {
                ForEach(Self.headlineSteps, id: \.headline) { step in
                    header(step)
                }
            }
            // The note and the lens picker; the picker's label moves beside it when rows need the room.
            ViewThatFits(in: .vertical) {
                extras(compact: false)
                extras(compact: true)
            }
            // The only part of the screen that scrolls; when the rows fit, the layout gives it their
            // height and it does not scroll. M34-01: not a choice between the rows and a scroll view
            // any more, which laid every row out once more on each change only to find they did not fit.
            // M28-02: with "Smaller items" open, up to 200 more rows: a lazy list that always
            // scrolls, so only the rows in view are made.
            Group {
                if isOpen && scrolls {
                    scrollingRows(lazy: true)
                } else if scrolls {
                    scrollingRows(lazy: false)
                } else {
                    ViewThatFits(in: .vertical) {
                        rows(lazy: false)
                        // A render cannot scroll: the rows stand where the scroll view
                        // would put them (M29-00a: after a real open or close too).
                        ScrolledRows(place: renderedPlace) { rowList(nil) }
                            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                    }
                }
            }
            // The rule above the totals: the last whole row's own rule, kept while the list scrolls.
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
            VStack(spacing: 6) {
                totalLine(model.pickedLens(for: model.selected) == nil ? "Photos in this chart" : "Photos with this lens", summary.total)
                    .accessibilityIdentifier("statistics.total")
                if summary.unknown > 0 { totalLine(statistic.unknownLabel, summary.unknown) }
                // M23-05: Over time has no column for undated photos; they stay in the rows' counts.
                if let undated = model.overTimeSummary(for: model.selected)?.undated, undated > 0 {
                    Text(undated == 1 ? "1 undated photo is not on this chart" : "\(undated.formatted()) undated photos are not on this chart")
                        .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("statistics.undatedOffChart")
                }
                // M14-04: undated photos are outside every range.
                if let undated = model.undatedOutside {
                    Text(undated == 1 ? "1 undated photo is outside the range" : "\(undated.formatted()) undated photos are outside the range")
                        .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("statistics.undatedOutside")
                }
            }
            // Each row once more, hidden, so the layout knows where whole rows end. M28-02: of the
            // opened rows, only as many as can fill a window: the rest are never made.
            ForEach(summary.listRows + openedRows.prefix(Self.measuredOpenedRows)) { row in
                ListRow(statistic: statistic, row: row, color: colors[row.key] ?? Theme.ink,
                        lensBrand: model.lensBrands[row.key], hovered: false, split: splitLine(row, hover: false),
                        overTime: overTimeLine(row, hover: false), smaller: smallerLine(row), measuring: true)
                    .hidden()
                    .accessibilityHidden(true)
            }
            if isOpen, let beyond = summary.smallerBeyond, summary.smallerRows.count <= Self.measuredOpenedRows {
                beyondLine(beyond).hidden().accessibilityHidden(true)
            }
        }
    }

    /// "Photos by" and the headline at each step: the design's 96 points down
    /// to 32 at the smallest window with the most above the list. The last two
    /// set "Photos by" on the headline's line.
    static let headlineSteps: [(serif: CGFloat, headline: CGFloat, inline: Bool)] =
        [(28, 96, false), (26, 76, false), (24, 60, false), (22, 48, false), (22, 40, true), (20, 32, true)]

    @ViewBuilder private func header(_ step: (serif: CGFloat, headline: CGFloat, inline: Bool)) -> some View {
        // Never truncated: a long headline scales down to fit the column.
        let headline = Text(statistic.headline).headlineText(step.headline)
            .accessibilityIdentifier("statistics.headline")
            .foregroundStyle(accent.accent).lineLimit(1).minimumScaleFactor(0.4)
            .fixedSize(horizontal: false, vertical: true)
        if step.inline {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Photos by").font(Typography.serif(step.serif)).fixedSize()
                headline
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("Photos by").font(Typography.serif(step.serif)).padding(.bottom, step.serif * 0.2)
                headline
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func extras(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = model.headerNote(for: statistic) {
                HStack(alignment: .center, spacing: 14) {
                    Text(note).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // M9-02: beside "in iCloud and not read yet", the step that reads them. Passed
                    // only while linking the file could still add details (M10-03): once it is
                    // linked, the note stays without the button.
                    if let addICloudDetails, (model.headerCoverage?.notLocal ?? 0) > 0 {
                        AddICloudDetailsButton(action: addICloudDetails).fixedSize()
                    }
                }
            }
            // M33-03: on Stops down, a source scanned before 1.5.0 says so, with its Rescan button.
            // M34-00a: on All sources one note names them all, and its one button rescans them in turn.
            // M36-02: and on Cameras while it is split by Stops down.
            if statistic.id == "stopsDown" || (statistic.id == "cameras" && split?.split.id == Dimension.stopsDownSplit.id),
               !model.sourcesToRescan.isEmpty {
                if model.sourceId == nil {
                    RescanNote(name: RescanNote.names(model.sourcesToRescan.map(\.name)),
                               rescan: rescanSources(model.sourcesToRescan.map(\.id)))
                } else if let source = model.sourcesToRescan.first {
                    RescanNote(name: nil, rescan: rescanSource(source.id))
                }
            }
            // M32-03: on every view with the lens picker; one picked lens shared by them.
            if statistic.hasLensPicker {
                LensPicker(model: model, inline: compact)
            }
            // M33-03: the picked lens's maximum and where it came from.
            if statistic.id == "stopsDown", let lens = model.lens, let line = model.maximumLine(for: lens) {
                Text(line).labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                    .accessibilityIdentifier("statistics.lensMaximum")
            }
            // M20-05: no photo has a value for the split; the chart is all Unknown grey.
            if let split, split.nothingToSplit {
                HStack(alignment: .center, spacing: 14) {
                    Text(split.split.noneHave).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("statistics.nothingToSplit")
                    Button { model.setSplit(nil, for: model.selected) } label: {
                        Text("Remove split").labelText(12, tracking: 0.1)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 30)
                            .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                            .frame(minHeight: Theme.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("statistics.removeSplit")
                }
            }
        }
    }

    /// M28-02: the list's "Smaller items" is open on this statistic.
    private var isOpen: Bool { summary.smallerRow != nil && model.smallerOpen(for: model.selected) }
    /// The rows "Smaller items" shows while open.
    private var openedRows: [SummaryRow] { isOpen ? summary.smallerRows : [] }
    /// Enough rows to fill the tallest window: the layout measures no more of the opened rows.
    static let measuredOpenedRows = 40

    @ViewBuilder private func rows(lazy: Bool, proxy: ScrollViewProxy? = nil) -> some View {
        if lazy {
            LazyVStack(spacing: 0) { rowList(proxy) }
        } else {
            VStack(spacing: 0) { rowList(proxy) }
        }
    }

    /// The list's rows: "Smaller items" a button, and while open the rows it folds under it,
    /// then, past 200, one line for the rest.
    @ViewBuilder private func rowList(_ proxy: ScrollViewProxy?) -> some View {
        ForEach(summary.listRows) { row in
            if row.isOther {
                smallerButton(row)
            } else {
                listRow(row, proxy)
            }
        }
        if isOpen {
            ForEach(summary.smallerRows) { row in listRow(row, proxy) }
            if let beyond = summary.smallerBeyond { beyondLine(beyond) }
        }
    }

    /// The rows in a scroll view, the only part of the screen that scrolls.
    ///
    /// M29-00a/b: opening "Smaller items" (its row or the View menu) makes the open list, a
    /// lazy list, anew: it scrolls so that the row is the first row in view, with the rows it
    /// holds under it. Closing makes the closed list anew: where it scrolls, it ends on the row,
    /// in view, wherever it was scrolled to (a closed list ends on that row). Each scroll view
    /// takes only the move made for it, once, as it appears.
    private func scrollingRows(lazy: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) { rows(lazy: lazy, proxy: proxy) }
                .scrollIndicators(.automatic)
                .onChange(of: model.smallerScroll, initial: true) { _, scroll in
                    guard let scroll, scroll.statistic == model.selected.id, scroll.place == (lazy ? .rowFirst : .endsOnRow) else { return }
                    Task { @MainActor in
                        proxy.scrollTo(SummaryRow.otherKey, anchor: lazy ? .top : .bottom)
                        model.smallerScrolled(scroll)
                    }
                }
        }
        // A new scroll view per statistic, so each one opens at the top.
        .id(statistic.id)
    }

    /// Where a render's rows stand: where the scroll view would be after the open or close
    /// just made (`StatisticsModel.smallerScroll`); else at the top, or at the end for a render
    /// of a list scrolled down.
    private var renderedPlace: ScrolledRows.Place {
        if let scroll = model.smallerScroll, scroll.statistic == model.selected.id,
           let index = summary.listRows.firstIndex(where: \.isOther) {
            switch scroll.place {
            case .rowFirst where isOpen: return .rowFirst(index)
            case .endsOnRow where !isOpen: return .rowLast(index)
            default: break
            }
        }
        return atEnd ? .end : .top
    }

    /// M36-04: a lens's row is a button that opens the lens's page, with every chart kind and split.
    @ViewBuilder private func listRow(_ row: SummaryRow, _ proxy: ScrollViewProxy?) -> some View {
        if statistic.id == "lenses" {
            Button { model.openLens(row.key) } label: { drawnRow(row) }
                .buttonStyle(.plain)
                .modifier(RowKeys(model: model, lens: row.key, proxy: proxy))
                .onHover { inside in hover(row, inside) }
                .accessibilityLabel(spoken(row))
                .accessibilityHint("Opens this lens")
        } else {
            drawnRow(row).onHover { inside in hover(row, inside) }
        }
    }

    /// "XF23mmF2 R WR, 204 photos, 15 percent", and with a split or Over time the row's second line.
    private func spoken(_ row: SummaryRow) -> String {
        let second = splitLine(row, hover: false)?.text.map { [$0.lead, $0.name, $0.numbers].compactMap { $0 }.joined(separator: " ") }
            ?? overTimeLine(row, hover: false)?.forms.first
        return [row.spokenRow, second].compactMap { $0 }.joined(separator: ", ")
    }

    private func drawnRow(_ row: SummaryRow) -> some View {
        ListRow(statistic: statistic, row: row, color: colors[row.key] ?? Theme.ink,
                lensBrand: model.lensBrands[row.key], hovered: isHovered(row), split: splitLine(row, hover: true),
                overTime: overTimeLine(row, hover: true))
            // M33-00a: the whole row takes the pointer. Inside the list's scroll view a row took it
            // only where something is drawn, so its empty middle, between the name and the count,
            // did nothing; outside a scroll view the row's whole frame always did.
            .contentShape(Rectangle())
    }

    /// "Smaller items": a button that opens and closes it (M28-02). Its row says how many items
    /// it holds and what a click does; VoiceOver reads its name, the items, the photos and
    /// whether it is open.
    private func smallerButton(_ row: SummaryRow) -> some View {
        let open = isOpen
        return Button { model.setSmallerOpen(!open, for: model.selected) } label: {
            ListRow(statistic: statistic, row: row, color: colors[row.key] ?? Theme.ink,
                    lensBrand: nil, hovered: isHovered(row), split: splitLine(row, hover: true),
                    overTime: overTimeLine(row, hover: true), smaller: smallerLine(row))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hover(row, inside) }
        // M29-00c: the Button itself is the element, so its press (VoiceOver's VO-Space) is the
        // click's action. In M28 `.accessibilityElement(children: .ignore)` put a new element in
        // its place, with the button trait added but no action: a press was taken and did nothing.
        .accessibilityLabel("Smaller items, \(summary.smallerCount) other \(statistic.itemNoun), \(row.value.formatted()) \(row.value == 1 ? "photo" : "photos")")
        .accessibilityValue(open ? "Open" : "Closed")
        .accessibilityIdentifier("statistics.smallerItems")
        .id(SummaryRow.otherKey)
    }

    /// The words "Smaller items" adds to its row: how many it holds, and what a click does.
    private func smallerLine(_ row: SummaryRow) -> ListRow.SmallerLine? {
        guard row.isOther, summary.smallerCount > 0 else { return nil }
        return ListRow.SmallerLine(items: "\(summary.smallerCount.formatted()) other \(statistic.itemNoun)", action: isOpen ? "Show fewer" : "Show all")
    }

    /// Past 200 opened rows: how many more and their photos. It does not open.
    private func beyondLine(_ beyond: StatisticSummary.Beyond) -> some View {
        Text("And \(beyond.items.formatted()) more · \(beyond.photos.formatted()) \(beyond.photos == 1 ? "photo" : "photos")")
            .labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
            .accessibilityIdentifier("statistics.smallerBeyond")
    }

    private func hover(_ row: SummaryRow, _ inside: Bool) {
        // A list row lights its whole bar (M20-02).
        model.hoveredSegment = nil
        // M24-02: a list row lights its row of the grid, no column.
        model.hoveredColumn = nil
        model.hoveredCellLine = nil
        if inside { model.hoveredKey = row.key } else if model.hoveredKey == row.key { model.hoveredKey = nil }
    }

    /// A row's strip of cells and its span line with Over time drawn (M24-01).
    private func overTimeLine(_ row: SummaryRow, hover: Bool) -> ListRow.OverTimeLine? {
        // M28-01: a row the grid folds, and the list's "Smaller items", have lines of their own.
        guard let overTime, let line = overTime.listRow(row, of: summary.listRows) else { return nil }
        let ramp = ChartPalette.ramp(accent)
        let cells = line.levels.map { $0 > 0 ? ramp[min($0, ramp.count) - 1] : nil }
        // M24-02: while one of the row's cells is hovered, the line gives that cell's numbers.
        if hover, model.hoveredKey == row.key, let cell = model.hoveredCellLine {
            return ListRow.OverTimeLine(cells: cells, forms: [cell])
        }
        return ListRow.OverTimeLine(cells: cells, forms: overTime.spanLine(for: line)?.shorter ?? [])
    }

    /// A row's strip and second line with a split on (M20-01). While a segment of the
    /// row's own bar is hovered, the line gives that segment's numbers (M20-02).
    private func splitLine(_ row: SummaryRow, hover: Bool) -> ListRow.SplitLine? {
        guard let split else { return nil }
        var hovered: SplitSummary.Segment?
        if hover, let segment = model.hoveredSegment, model.hoveredKey == row.key {
            hovered = split.segments(for: row).first { $0.series == segment.series && $0.value > 0 }
        }
        return ListRow.SplitLine(row: row, split: split, colors: splitColors, hovered: hovered)
    }

    /// A list row lights for its own key, and "Smaller items" for any folded key the list does
    /// not show; M28-02: while open, a folded key lights its own row. With no "Smaller items"
    /// in the list (a fold of one is listed), the chart's "Smaller items" lights the one item.
    private func isHovered(_ row: SummaryRow) -> Bool {
        guard let hovered = model.hoveredKey else { return false }
        if row.key == hovered { return true }
        if row.isOther { return !summary.listRows.contains { $0.key == hovered } && !openedRows.contains { $0.key == hovered } }
        return hovered == SummaryRow.otherKey && summary.smallerRow == nil && !summary.chartRows.contains { $0.key == row.key }
    }

    private func totalLine(_ label: String, _ value: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value.formatted()).monospacedDigit()
        }
        .labelText(12.5, weight: .regular, tracking: 0.06)
        .foregroundStyle(Theme.inkSecondary)
        .accessibilityElement(children: .combine)
    }
}

/// M37-03: a lens row's keyboard. Tab reaches it whatever the keyboard navigation setting, as a
/// range handle; Return and Space open its page. The row holds its own focus: held by the screen,
/// every move of it made the whole screen again, a quarter of the time a page takes to open.
private struct RowKeys: ViewModifier {
    let model: StatisticsModel
    let lens: String
    let proxy: ScrollViewProxy?
    @FocusState private var focused: Bool
    /// A key put the keyboard here: the row has the accent's outline and is in view. Not after a
    /// click, where the pointer shows the row.
    @State private var byKey = false
    /// As `focused`, which is already false when the row goes.
    @State private var held = false
    @Environment(\.accentColors) private var accent
    @Environment(ScreenKeys.self) private var screenKeys: ScreenKeys?

    func body(content: Content) -> some View {
        content
            .overlay {
                if focused, byKey {
                    Rectangle().strokeBorder(accent.accent, lineWidth: 2).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .focusable(interactions: .edit)
            .focused($focused)
            .onKeyPress(keys: [.return, .space]) { _ in
                model.openLens(lens)
                return .handled
            }
            .onChange(of: focused) { _, focused in
                byKey = focused && NSApp.currentEvent?.type == .keyDown
                if byKey { proxy?.scrollTo(lens) }
                held = focused
            }
            // Its row goes, or is made again ("Smaller items" opens): the screen has the keyboard.
            .onDisappear { if held { screenKeys?.take() } }
            // Its page closed.
            .onChange(of: model.rowForKeys) { _, row in if row == lens { focused = true } }
    }
}

/// M29-00a: a render's stand-in for the list's scroll view, which an off-screen render cannot
/// draw. The rows are stacked as the scroll view stacks them, then moved up as `scrollTo` would:
/// so that a row is the first in view (anchor top) or the last (anchor bottom), or to the end,
/// never past either end of the list.
struct ScrolledRows: Layout {
    enum Place: Equatable {
        case top
        case end
        case rowFirst(Int)
        case rowLast(Int)
    }

    var place: Place

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let total = heights(subviews, width: width).reduce(0, +)
        return CGSize(width: width, height: min(proposal.height ?? total, total))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(subviews, width: bounds.width)
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            tops.append(y)
            y += height
        }
        let furthest = max(0, y - bounds.height)
        let offset: CGFloat = switch place {
        case .top: 0
        case .end: furthest
        case .rowFirst(let index): index < tops.count ? min(furthest, tops[index]) : 0
        case .rowLast(let index): index < tops.count ? min(furthest, max(0, tops[index] + heights[index] - bounds.height)) : 0
        }
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + tops[index] - offset), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: heights[index]))
        }
    }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }
}

/// The list column (M15-00): headline, the note and lens picker, the list and
/// the totals, from the top, 10 points apart. Its subviews are, in order, the
/// header (a `ViewThatFits` of headline steps), the extras, the list, the
/// totals, then a hidden copy of every row for measuring.
///
/// - The header gets the height left once the extras, the totals and the first
///   `minimumRows` whole rows are set aside, so a short window shows a smaller
///   headline rather than fewer rows.
/// - The list gets the height of as many whole rows as fit, from the top (or
///   from the end, for a rendered list scrolled to its end), so its visible
///   area never ends inside a row. The totals sit right under it.
struct ListColumnLayout: Layout {
    var atEnd = false
    var minimumRows = 4
    var spacing: CGFloat = 10

    #if DEBUG
    /// Whole rows the last layout showed, and of how many: for the rendered checks.
    nonisolated(unsafe) static var lastVisibleRows = (shown: 0, of: 0)
    #endif

    struct Frames {
        var header: CGFloat = 0, extras: CGFloat = 0, list: CGFloat = 0, totals: CGFloat = 0
        var visibleRows = 0
    }

    func frames(width: CGFloat, height: CGFloat?, subviews: Subviews) -> Frames {
        guard subviews.count >= 4 else { return Frames() }
        #if DEBUG
        MainActor.assumeIsolated { TickProbe.count("list frames") }
        #endif
        let free = ProposedViewSize(width: width, height: nil)
        var frames = Frames()
        frames.extras = subviews[1].sizeThatFits(free).height
        frames.totals = subviews[3].sizeThatFits(free).height
        #if DEBUG
        let start = ContinuousClock.now
        let rows = subviews.dropFirst(4).map { $0.sizeThatFits(free).height }
        let took = ContinuousClock.now - start
        MainActor.assumeIsolated { TickProbe.add("list frames: measuring rows", took) }
        #else
        let rows = subviews.dropFirst(4).map { $0.sizeThatFits(free).height }
        #endif
        let allRows = rows.reduce(0, +)
        let gaps = spacing * (frames.extras > 0 ? 3 : 2)
        guard let height else {
            frames.header = subviews[0].sizeThatFits(free).height
            frames.list = allRows
            frames.visibleRows = rows.count
            return frames
        }
        let reserved = rows.prefix(minimumRows).reduce(0, +)
        // The extras take their compact form only when the smallest headline would not leave room for the rows.
        let smallestHeader = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: 0)).height
        if frames.extras > 0 {
            let room = height - frames.totals - gaps - reserved - smallestHeader
            frames.extras = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: max(0, room))).height
        }
        let available = max(0, height - frames.extras - frames.totals - gaps)
        frames.header = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: max(0, available - reserved))).height
        let forList = max(0, available - frames.header)
        if allRows <= forList + 0.5 {
            frames.list = allRows
            frames.visibleRows = rows.count
        } else {
            var shown: CGFloat = 0
            for row in atEnd ? rows.reversed() : rows {
                guard shown + row <= forList + 0.5 else { break }
                shown += row
                frames.visibleRows += 1
            }
            frames.list = frames.visibleRows > 0 ? shown : forList
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 430
        if let height = proposal.height, height.isFinite { return CGSize(width: width, height: height) }
        let frames = frames(width: width, height: nil, subviews: subviews)
        let gaps = spacing * (frames.extras > 0 ? 3 : 2)
        return CGSize(width: width, height: frames.header + frames.extras + frames.list + frames.totals + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 4 else { return }
        let frames = frames(width: bounds.width, height: bounds.height, subviews: subviews)
        #if DEBUG
        Self.lastVisibleRows = (frames.visibleRows, subviews.count - 4)
        #endif
        var y = bounds.minY
        func place(_ index: Int, _ height: CGFloat) {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
        place(0, frames.header)
        y += spacing
        if frames.extras > 0 {
            place(1, frames.extras)
            y += spacing
        } else {
            subviews[1].place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: 0))
        }
        place(2, frames.list)
        y += spacing
        place(3, frames.totals)
        // The hidden measuring rows take no room.
        for probe in subviews.dropFirst(4) {
            probe.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
