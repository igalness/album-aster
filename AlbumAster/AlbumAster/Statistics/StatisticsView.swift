import AsterCore
import SwiftUI

/// Step two: one statistic at a time, as in `StatsPie.dc.html` and `StatsBar.dc.html`.
struct StatisticsView: View {
    @Bindable var model: StatisticsModel
    var back: () -> Void = {}
    /// Links the Photos library file for iCloud camera details (M9-02); `nil` when there is nothing to add.
    var addICloudDetails: (() -> Void)? = nil
    /// Scans running for this screen's sources (M10-01), and how to stop one.
    var activities: [ScanActivity] = []
    var stop: (ScanActivity) -> Void = { _ in }
    /// Rescans the open source (Command-R, M17-03); `nil` for the sample, All sources, or while a scan runs.
    var rescan: (() -> Void)? = nil
    /// M33-03: rescans one source by its id, for Stops down's rescan note; `nil` while it cannot.
    var rescanSource: (Int64) -> (() -> Void)? = { _ in nil }
    /// M34-00a: rescans the sources one after another, for the note on All sources; `nil` while it cannot.
    var rescanSources: ([Int64]) -> (() -> Void)? = { _ in nil }
    /// Scroll the list when its rows do not fit; off for rendered
    /// screenshots, which cannot scroll and show the rows clipped instead.
    var scrolls = true
    /// Rendered screenshots: show the end of a list that does not fit, as if scrolled down.
    var listAtEnd = false

    @Environment(\.accentColors) private var accent
    /// The Share image sheet's image while it is open (M16-03).
    @State private var share: ShareImage?
    /// The Save view sheet while it is open (M25-03).
    @State private var saveRequest: SaveViewRequest?
    @Environment(\.savedListDrawnOpen) private var savedDrawnOpen
    @Environment(\.savedListDrawnHover) private var savedDrawnHover
    /// The screen itself has the keyboard (M17-03): Escape and the arrows are its own.
    @State private var screenKeys = ScreenKeys()

    /// M14-03: a fixed layout that fills the window. The header, the strip,
    /// the scan progress, the range band, the headline, the note and the
    /// totals stay put; the chart panel takes the height left and draws the
    /// whole chart; only the list scrolls, and only when its rows do not fit.
    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("screen body")
        #endif
        VStack(alignment: .leading, spacing: 14) {
            topBar
            // M32-02: on tab 04, the row of its views right under the strip: the screen gives up
            // the row's own height and nothing more.
            VStack(alignment: .leading, spacing: 0) {
                StatisticStrip(place: model.place, select: { model.open($0) }) {
                    // M25-03: the Saved list, at the strip's right end.
                    SavedPicker(model: model, openSheet: { openSaveSheet() })
                }
                if model.tab.hasViews {
                    LensViewsRow(place: model.place) { model.place = $0 }
                }
            }
            if let activity = activities.first {
                ScanProgressRow(activity: activity, others: activities.count - 1,
                                showsName: model.sourceId == nil) { stop(activity) }
            }
            // M28-04: My gear has no date band; the range stays set for the other tabs.
            if !model.showsGear {
                RangeBand(model: model, releaseFocus: { screenKeys.take() })
            }
            if model.showsGear {
                GearScreen(model: model, scrolls: scrolls)
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            } else if let summary = model.summary(for: model.selected) {
                ListOrLensPage(model: model, takeKeys: takeKeys, share: { openShareSheet() }) { content(summary) }
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    // M17-03 had a short cross-fade from one statistic to the next; M34-01: the next
                    // statistic shows at once, since the fade's 0.2 s was part of the wait.
                    .id(model.selected)
            } else {
                Text("Counting…").labelText().foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Rendered screenshots: the Saved list open, over the screen (M25-05).
        .overlayPreferenceValue(SavedButtonBounds.self) { anchor in
            if savedDrawnOpen, let anchor {
                GeometryReader { geometry in
                    SavedList.drawnOpen(model: model, under: geometry[anchor], hovered: savedDrawnHover)
                }
            }
        }
        .padding(EdgeInsets(top: 18, leading: 36, bottom: 24, trailing: 36))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        .task {
            await model.loadIfNeeded()
            await model.countSplitIfNeeded()
        }
        .onChange(of: model.selected) {
            model.hoveredKey = nil
            model.hoveredSegment = nil
            model.hoveredColumn = nil
            model.hoveredCellLine = nil
        }
        .sheet(item: $share) { image in
            ShareImageSheet(share: image) { share = nil }
        }
        .sheet(item: $saveRequest) { request in
            SaveViewSheet(request: request, exists: { model.savedViews.views.contains(named: $0) },
                          save: { name in
                              model.savedViews.save(request.state, as: name)
                              saveRequest = nil
                          },
                          cancel: { saveRequest = nil })
        }
        // M17-03: the keyboard. Escape steps out one level at a time: a focused range
        // handle gives up the keys first (its own Escape), the open lens list closes,
        // and then the screen goes back. The arrows go to a focused handle first.
        .modifier(ScreenKeysHolder(keys: screenKeys))
        .environment(screenKeys)
        .onKeyPress(.escape) {
            // A key a sheet's text field leaves reaches the screen behind it (M25-03): the sheet's.
            guard share == nil, saveRequest == nil else { return .ignored }
            if model.keysHeld {
                model.lensListOpen = false
                model.splitListOpen = false
                model.savedListOpen = false
                screenKeys.take()
            } else {
                stepBack()
            }
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard !model.keysHeld, share == nil, saveRequest == nil, let commands else { return .ignored }
            if let next = press.key == .leftArrow ? commands.previous : commands.next { commands.select(next) }
            return .handled
        }
        // The View menu's items, while no sheet is up.
        .focusedSceneValue(\.statisticsCommands, share == nil && saveRequest == nil ? commands : nil)
    }

    /// M37-03: a page that opens leaves the keyboard with the screen, once it is drawn: moving the
    /// focus lays the screen out again (M37-05). One that closes gives it back to the row it was
    /// opened from, once the list can take it; with no such row in the list now, it stays with the
    /// screen.
    private func takeKeys(_ closed: String?) {
        model.rowForKeys = nil
        if closed != nil { screenKeys.take() }
        Task {
            guard let closed else { return screenKeys.take() }
            if model.lensPage == nil { model.rowForKeys = closed }
        }
    }

    /// Escape: from a lens's page to the list (M36-04), else to the sources.
    private func stepBack() {
        if model.lensPage != nil { model.closeLensPage() } else { back() }
    }

    /// What the keyboard and the View menu can do here (M17-03).
    private var commands: StatisticsCommands? {
        StatisticsCommands(
            model: model,
            back: back,
            stepBack: stepBack,
            rescan: rescan,
            copyShareImage: { [model, accent] in ShareImage.make(model: model, accent: accent)?.copy() },
            openShareSheet: { openShareSheet() },
            openSaveSheet: { openSaveSheet() }
        )
    }

    /// Opens the Save view sheet for the screen's choices (M25-03): not at twenty views, nor
    /// while there is nothing to draw.
    func openSaveSheet() {
        guard model.canSaveView else { return }
        let state = model.savedState
        saveRequest = SaveViewRequest(state: state, suggested: state.suggestedName(in: model.histogram),
                                      kept: state.keptLine(in: model.histogram))
    }

    /// Opens the Share image sheet for the statistic showing (M16-03).
    func openShareSheet() {
        share = ShareImage.make(model: model, accent: accent)
    }

    private var topBar: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 8) {
                    Text("←").accessibilityHidden(true)
                    Text("Sources")
                }
                .labelText(13, tracking: 0.1)
                .frame(minHeight: Theme.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("back")
            Spacer()
            VStack(spacing: 4) {
                Text(model.sourceName).displayText(20).tracking(0.8)
                    .accessibilityIdentifier("statistics.source")
                if model.isSample {
                    Text("Sample data, not your photos").labelText(11, tracking: 0.12)
                        .foregroundStyle(accent.accent)
                        .accessibilityIdentifier("statistics.sampleNote")
                }
            }
            Spacer()
            Text(model.isPartial ? "\(model.photoCount.formatted()) photos so far" : "\(model.photoCount.formatted()) photos")
                .labelText(12, weight: .regular, tracking: 0.12)
                .foregroundStyle(Theme.inkSecondary)
                .contentTransition(.numericText())
                .accessibilityIdentifier("statistics.photoCount")
        }
    }

    private func content(_ summary: StatisticSummary) -> some View {
        // Years with a short range is drawn by month (M14-02).
        let statistic = model.shown(model.selected)
        // Bars while a split is on; the remembered style comes back without it (M19-04). M24-00:
        // the chart showing stays until Over time's grid is counted; the switch shows the choice.
        let chosen = model.shownStyle(for: model.selected)
        let style = model.drawnStyle(for: model.selected)
        let palette = ChartPalette(accent: accent, statistic: statistic, brandOrder: model.brandOrder, lensBrands: model.lensBrands)
        #if DEBUG
        TickProbe.count("screen content")
        let colors = TickProbe.measure("colours") {
            palette.colors(for: summary.chartRows, style: style)
                .merging(palette.colors(for: summary.listRows + summary.smallerRows, style: style)) { chart, _ in chart }
        }
        #else
        // M28-02: the rows "Smaller items" opens into are coloured as the list goes on.
        let colors = palette.colors(for: summary.chartRows, style: style)
            .merging(palette.colors(for: summary.listRows + summary.smallerRows, style: style)) { chart, _ in chart }
        #endif
        let split = model.splitSummary(for: model.selected)
        let splitColors = palette.splitColors(split)
        return HStack(alignment: .top, spacing: 32) {
            StatisticList(model: model, statistic: statistic, summary: summary, colors: colors, rescanSource: rescanSource,
                          rescanSources: rescanSources,
                          split: style == .bar ? split : nil, splitColors: splitColors,
                          overTime: style == .overTime ? model.overTimeSummary(for: model.selected) : nil,
                          addICloudDetails: addICloudDetails, scrolls: scrolls, atEnd: listAtEnd)
                .frame(width: 430)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            ChartPanel(model: model, statistic: statistic, style: style, chosen: chosen, summary: summary, colors: colors,
                       split: split, splitColors: splitColors, splitTextColors: palette.splitTextColors(split),
                       share: model.canShare ? { openShareSheet() } : nil)
                .frame(minHeight: 0, maxHeight: .infinity)
        }
    }
}

// MARK: scan progress (M10-01)

/// A thin accent bar under the strip while a scan feeds this screen, with
/// the tile's status line and its Cancel (or Pause) button.
struct ScanProgressRow: View {
    let activity: ScanActivity
    /// More scans running for All sources.
    var others = 0
    /// All sources names the source scanning.
    var showsName = false
    let stop: () -> Void

    @Environment(\.accentColors) private var accent

    private var line: String {
        var parts = [activity.status]
        if showsName { parts.insert(activity.name, at: 0) }
        if others > 0 { parts.append(others == 1 ? "1 more source scanning" : "\(others) more sources scanning") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text(line).labelText(12, weight: .regular, tracking: 0.08)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("statistics.scanStatus")
                Spacer(minLength: 0)
                Button(action: stop) {
                    Text(activity.stopTitle).labelText(12, tracking: 0.1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 30)
                        .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                        .frame(minHeight: Theme.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("statistics.stopScan")
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.rule)
                    Rectangle().fill(accent.accent).frame(width: geometry.size.width * (activity.fraction ?? 0))
                }
            }
            .frame(height: 3)
            .animation(.linear(duration: 0.3), value: activity.fraction)
            .accessibilityElement()
            .accessibilityLabel("Scan progress")
            .accessibilityValue(activity.fraction.map { "\(Int($0 * 100)) percent" } ?? "starting")
        }
        .transition(.opacity)
    }
}

// MARK: strip

/// The numbered strip of statistics across the top, and at its right end what the screen
/// puts there (M25-03: the Saved list).
///
/// M30-00c: the strip chooses its step by arithmetic, not by a `ViewThatFits` that measured
/// six steps of nine names on every layout of the screen. The nine names and SAVED's place are
/// constants: each name is measured once (`StripMetrics`), and the first step whose total
/// width fits what the strip has beside SAVED is the only one drawn. The strip's own width and
/// SAVED's are read as they change; a range tick changes neither.
struct StatisticStrip<Trailing: View>: View {
    /// M32-02: the place showing; its tab is the one lit.
    let place: StripPlace
    /// A tab pressed: 04 Lenses opens on the view used last.
    var select: (StripTab) -> Void
    @ViewBuilder var trailing: Trailing
    @Environment(\.accentColors) private var accent
    /// The strip's width and SAVED's, as laid out; `nil` until first laid out.
    @State private var stripWidth: CGFloat?
    @State private var trailingWidth: CGFloat?

    /// What the names have: the strip less the spacer's 14 points and SAVED, as the `HStack`
    /// gives its first, higher-priority child.
    private var available: CGFloat? {
        guard let stripWidth, let trailingWidth else { return nil }
        return stripWidth - StripMetrics.spacerMinimum - trailingWidth
    }

    var body: some View {
        let step = StripMetrics.step(fitting: available)
        #if DEBUG
        let _ = StripFit.drawnStep = step
        #endif
        HStack(spacing: 0) {
            names(StripPlace.steps[step])
                .layoutPriority(1)
            Spacer(minLength: StripMetrics.spacerMinimum)
            trailing.fixedSize()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { trailingWidth = $0 }
        }
        // The width the strip is offered, whatever the names drawn take: with both a minimum and
        // a maximum, the frame always takes the width proposed to it, so a step drawn too wide
        // (before the first measure, or as the window narrows) cannot make itself look as if it fits.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { stripWidth = $0 }
        #if DEBUG
        // `-onlyStripSteps`: the `ViewThatFits` this replaces, drawn unseen over the strip with
        // the same proposal, so the check can compare the steps the two choose.
        .overlay { if StripFit.comparing { reference } }
        #endif
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
    }

    private func names(_ step: (spacing: CGFloat, short: Bool)) -> some View {
        #if DEBUG
        let _ = TickProbe.count("strip step built")
        #endif
        return HStack(spacing: step.spacing) {
            ForEach(StripTab.all) { item in
                let on = item.contains(place)
                Button { select(item) } label: {
                    StripLabel(number: item.number, title: step.short ? item.shortTitle : item.title)
                        .foregroundStyle(on ? accent.accent : Theme.ink)
                        .frame(minHeight: Theme.minHitTarget)
                        .overlay(alignment: .bottom) { if on { Rectangle().fill(accent.accent).frame(height: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("statistic.\(item.id)")
            }
        }
        .fixedSize()
    }

    #if DEBUG
    /// The strip as M28 and M29 drew it, for the check only: unseen, untouchable, not read.
    private var reference: some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(StripPlace.steps.enumerated()), id: \.offset) { index, step in
                    names(step)
                        .onAppear { StripFit.referenceStep = index }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: StripMetrics.spacerMinimum)
            trailing.fixedSize()
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    #endif
}

/// One name on the strip: its number and its title, at their own width.
struct StripLabel: View {
    let number: Int
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%02d", number)).font(Typography.body(11, weight: .semibold))
            Text(title).displayText(19).tracking(0.57)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// M33-03: on Stops down, a source last scanned before 1.5.0: its photos' maximum apertures are
/// not read yet; the name and widest-shot rules still answer meanwhile. The Rescan button is the
/// source's own (nothing rescans without it); greyed while it cannot (another scan running).
struct RescanNote: View {
    /// The sources' names on All sources; `nil` on a source's own screen.
    let name: String?
    let rescan: (() -> Void)?

    /// M34-00a: "Lightroom", "Lightroom and Apple Photos", "Lightroom, Apple Photos and Trips".
    static func names(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text([name, "Rescan to read each lens's maximum aperture"].compactMap { $0 }.joined(separator: " · "))
                .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { rescan?() } label: {
                Text("Rescan").labelText(12, tracking: 0.1)
                    .foregroundStyle(rescan == nil ? Theme.switchInactive : Theme.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 30)
                    .overlay(Rectangle().stroke(rescan == nil ? Theme.switchInactive : Theme.ink, lineWidth: Theme.ruleWidth))
                    .frame(minHeight: Theme.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(rescan == nil)
            .fixedSize()
            .accessibilityIdentifier("statistics.rescanForMaximums")
        }
        .accessibilityElement(children: .contain)
    }
}

/// M32-02: the views of 04 Lenses, a second row under the strip, in the strip's style and a
/// smaller size: Lenses · Focal ranges · Focal lengths · Apertures (Stops down joins in M33).
/// Each name on one line at its own width, the one showing in the accent and underlined. Built
/// for five names; the width checks measure it with all five at the minimum window.
struct LensViewsRow: View {
    let place: StripPlace
    var select: (StripPlace) -> Void
    @Environment(\.accentColors) private var accent

    /// The row's height: what the chart gives up on tab 04.
    static let height: CGFloat = 36
    static let spacing: CGFloat = 22

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(StripTab.lenses.places) { item in
                let on = item == place
                Button { select(item) } label: {
                    LensViewLabel(title: item.title)
                        .foregroundStyle(on ? accent.accent : Theme.ink)
                        .frame(height: Self.height)
                        .overlay(alignment: .bottom) { if on { Rectangle().fill(accent.accent).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("lensView.\(item.id)")
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        #if DEBUG
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { ScreenFit.lensViewsRowHeight = $0 }
        #endif
    }

    /// The row's width with `titles` and its spacing, as drawn: for the width checks.
    static func width(_ titles: [String]) -> CGFloat {
        titles.map { StripMetrics.measure(LensViewLabel(title: $0)) }.reduce(0, +) + spacing * CGFloat(max(titles.count - 1, 0))
    }
}

/// One view's name on the row under the strip: the strip's display type, smaller.
struct LensViewLabel: View {
    let title: String

    var body: some View {
        Text(title).displayText(15).tracking(0.45).lineLimit(1).fixedSize()
    }
}

#if DEBUG
/// M32-02: what the width and fit checks read of the screen as it was last laid out.
enum ScreenFit {
    nonisolated(unsafe) static var lensViewsRowHeight: CGFloat = 0
    nonisolated(unsafe) static var chartPanelHeight: CGFloat = 0
}
#endif

/// M30-00c: the widths of the strip's names, measured once, and the step that fits a width.
/// The names and the type are constants, so nothing here is measured again; this is the one
/// cache M30 allows, and the only one.
@MainActor
enum StripMetrics {
    /// The spacer between the names and SAVED never goes below this.
    static let spacerMinimum: CGFloat = 14

    /// Each name's width, full and short, by tab, measured by SwiftUI's own layout once.
    private static let widths: [(full: CGFloat, short: CGFloat)] = StripTab.all.map { tab in
        (measure(StripLabel(number: tab.number, title: tab.title)),
         measure(StripLabel(number: tab.number, title: tab.shortTitle)))
    }

    static func measure(_ label: some View) -> CGFloat {
        NSHostingController(rootView: label)
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).width
    }

    /// Each step's total width: its names and the spaces between them.
    static let stepWidths: [CGFloat] = StripPlace.steps.map { step in
        widths.map { step.short ? $0.short : $0.full }.reduce(0, +) + step.spacing * CGFloat(widths.count - 1)
    }

    /// The first step whose names fit `available`, else the last, as `ViewThatFits` chose;
    /// the first while the strip has not been laid out yet.
    static func step(fitting available: CGFloat?) -> Int {
        guard let available else { return 0 }
        return stepWidths.firstIndex { $0 <= available } ?? StripPlace.steps.count - 1
    }
}

#if DEBUG
/// The step the strip last drew (M28-04), for the width check and the report; and (M30-00c)
/// the step the old `ViewThatFits` chose, when `-onlyStripSteps` compares them.
enum StripFit {
    nonisolated(unsafe) static var drawnStep = 0
    nonisolated(unsafe) static var referenceStep: Int?
    static let comparing = CommandLine.arguments.contains("-onlyStripSteps")
}
#endif

// MARK: list

private struct StatisticList: View {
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

/// Asks for the keyboard for the screen itself (M17-03).
@MainActor @Observable final class ScreenKeys {
    fileprivate private(set) var asked = 0
    func take() { asked += 1 }
}

/// Holds the screen's focus. M37-05: apart from the screen, which a move of the focus made again,
/// its list and its chart too.
private struct ScreenKeysHolder: ViewModifier {
    let keys: ScreenKeys
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onChange(of: keys.asked) { focused = true }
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

/// One row of the list; the share card draws the same rows (M16-02).
struct ListRow: View {
    let statistic: Statistic
    let row: SummaryRow
    let color: Color
    let lensBrand: String?
    let hovered: Bool
    /// M20-01: with a split on, the row's strip and its second line.
    var split: SplitLine?
    /// M24-01: with Over time drawn, the row's strip of cells and its span line.
    var overTime: OverTimeLine?
    /// M28-02: on "Smaller items", how many items it holds and what a click does.
    var smaller: SmallerLine?
    /// M36-00, M37-07: a hidden copy that only gives the layout the row's height: its name and
    /// numbers, which decide where the name breaks, and room for the chip, the icon and the
    /// "mostly" line, whose sizes are known.
    var measuring = false

    @Environment(\.accentColors) private var accent

    /// "31 other cameras" and "Show all" (or "Show fewer"), drawn in capitals on one line under
    /// the name; "31 others" when the whole line does not fit. Never a broken word.
    struct SmallerLine {
        let items: String
        let action: String
        /// "31 others": the count alone with "others", for a narrow row.
        var short: String { "\(items.prefix { $0 != " " }) others" }
    }

    /// A row over time: its cells in the grid's fills and order (`nil` for an empty cell), and
    /// its second line, widest first ("2019 – 2025 · most in 2022", then shorter, the span
    /// last and never cut); none for a row with no dated photo, which keeps its Bars line.
    struct OverTimeLine {
        let cells: [Color?]
        let forms: [String]
    }

    /// A row's split: its segments' colours in stack order, and its second line, the
    /// "mostly" line or, while one of its bar's segments is hovered, that segment's numbers.
    struct SplitLine {
        let strip: [(color: Color, value: Int)]
        /// The value's name ("XF 23mm F2") after "Mostly" (`lead`, the "mostly" line only), and
        /// its numbers ("· 61%"). When the line does not fit, "Mostly" goes first, then the
        /// name is cut in the middle; the numbers are never cut (M21-00a).
        let text: (lead: String?, name: String, numbers: String)?

        /// - Parameters:
        ///   - hovered: the segment of this row's bar under the pointer, if any.
        init(row: SummaryRow, split: SplitSummary, colors: [String: Color], hovered: SplitSummary.Segment? = nil,
             segments: [SplitSummary.Segment]? = nil, mostly: SplitSummary.Mostly? = nil) {
            // M28-01: a row the chart folds, listed or opened, has its own strip and line.
            strip = (segments ?? split.strip(for: row)).filter { $0.value > 0 }.map { (colors[$0.series] ?? Theme.ink, $0.value) }
            if let hovered {
                text = (nil, hovered.label, "· \(hovered.value.formatted()) · \(Self.percent(hovered.value, of: row.value))")
            } else if let mostly = mostly ?? split.mostlyLine(for: row) {
                // M34-00d: a row that is all phone (Split by Stops down) reads "Phone" alone.
                if mostly.key == ApertureScale.phoneKey, mostly.value == row.value {
                    text = (nil, mostly.label, "")
                } else {
                    text = mostly.key == nil ? (nil, mostly.label, "· 100%")
                        : ("Mostly", mostly.label, "· \(Self.percent(mostly.value, of: row.value))")
                }
            } else {
                text = nil
            }
        }

        /// A whole-number share: "61%".
        static func percent(_ value: Int, of total: Int) -> String {
            (total > 0 ? Double(value) / Double(total) : 0).formatted(.percent.precision(.fractionLength(0)))
        }
    }

    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("list row body")
        #endif
        HStack(spacing: 12) {
            if measuring { Color.clear.frame(width: 20, height: 20) }
            else if let split { SplitStrip(strip: split.strip) }
            else if let overTime { OverTimeStrip(cells: overTime.cells) }
            else { SwatchChip(color: color) }
            icon
            VStack(alignment: .leading, spacing: 1) {
                // Long names wrap to a second line instead of losing their middle.
                Text(row.label).displayText(20).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let split {
                    // M20-01: the "mostly" line takes the place of the brand and device class.
                    if let text = split.text {
                        // M21-00a: the value is what must stay readable. The whole line if it
                        // fits; else without "Mostly"; else the name cut in the middle, so its
                        // start and its end show. Its numbers always show.
                        MostlyLine(text: text, measuring: measuring)
                        .labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("statistics.mostly")
                    }
                } else if let overTime, !overTime.forms.isEmpty {
                    // M24-01: the span line takes the place of the brand and device class. The
                    // whole line if it fits; else without "most in"; else the span alone.
                    ViewThatFits(in: .horizontal) {
                        ForEach(overTime.forms, id: \.self) { form in
                            Text(form).lineLimit(1).fixedSize()
                        }
                    }
                    .labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                    .accessibilityIdentifier("statistics.span")
                } else if smaller == nil, let subtitle {
                    Text(subtitle).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                // M28-02: on "Smaller items", in place of "All other cameras", or under its strip's line.
                if let smaller {
                    ViewThatFits(in: .horizontal) {
                        smallerWords(smaller.items, smaller.action)
                        smallerWords(smaller.short, smaller.action)
                        smallerWords(nil, smaller.action)
                    }
                    .labelText(11, weight: .regular, tracking: 0.08)
                    .accessibilityIdentifier("statistics.smallerLine")
                }
            }
            Spacer(minLength: 8)
            Text(row.value.formatted()).font(Typography.display(22)).monospacedDigit()
            Text(row.share.formatted(.percent.precision(.fractionLength(1))))
                .font(Typography.body(12.5)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, hasSecondLine ? 4 : 8)
        .padding(.horizontal, 6)
        .background(hovered ? Theme.rule : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// The line's words, in the first of its forms that fits: whole; without "Mostly"; the name cut
    /// in its middle. M37-07: chosen by arithmetic from the words' widths, each measured once, and
    /// that form alone is built.
    struct MostlyLine: View {
        let text: (lead: String?, name: String, numbers: String)
        /// The hidden row needs the line's height alone.
        var measuring = false

        static let type = LabelMeasure(size: 11), gap: CGFloat = 4

        /// The width of each form that shows all its words, widest first, and of the last at its widest.
        static func widths(_ text: (lead: String?, name: String, numbers: String)) -> [CGFloat] {
            let numbers = text.numbers.isEmpty ? 0 : gap + type.width(text.numbers)
            return (text.lead.map { [type.width("\($0) \(text.name)") + numbers] } ?? []) + [type.width(text.name) + numbers]
        }

        var body: some View {
            if measuring {
                Color.clear.frame(height: Self.type.height)
            } else {
                let widths = Self.widths(text)
                OneLineForm(widths: widths, height: Self.type.height) {
                    GeometryReader { space in
                        let form = widths.firstIndex { $0 <= space.size.width }
                        HStack(spacing: Self.gap) {
                            if form == 0, let lead = text.lead { Text("\(lead) \(text.name)").lineLimit(1).fixedSize() }
                            else if form != nil { Text(text.name).lineLimit(1).fixedSize() }
                            else { Text(text.name).lineLimit(1).truncationMode(.middle) }
                            if !text.numbers.isEmpty { Text(text.numbers).lineLimit(1).fixedSize() }
                        }
                    }
                }
            }
        }
    }

    private func smallerWords(_ items: String?, _ action: String) -> some View {
        HStack(spacing: 4) {
            if let items {
                Text(items).lineLimit(1).fixedSize().foregroundStyle(Theme.inkSecondary)
                Text("·").fixedSize().foregroundStyle(Theme.inkSecondary)
            }
            Text(action).lineLimit(1).fixedSize().foregroundStyle(accent.accent)
        }
    }

    private var hasSecondLine: Bool {
        if smaller != nil { return true }
        if let split { return split.text != nil }
        if let overTime, !overTime.forms.isEmpty { return true }
        return subtitle != nil
    }

    private var hasIcons: Bool { ["cameras", "lenses", "phoneCameras"].contains(statistic.id) }

    @ViewBuilder private var icon: some View {
        if hasIcons {
            if measuring {
                Color.clear.frame(width: 28, height: 28)
            } else if row.isOther {
                GlyphView(glyph: .more, size: 28, lineWidth: 2)
            } else if statistic.id == "cameras" {
                let brand = CleanUp.splitCameraKey(row.key).brand
                DeviceIcon(deviceClass: CleanUp.deviceClass(cameraKey: row.key), brand: brand, size: 28)
            } else if statistic.id == "phoneCameras" {
                GlyphView(glyph: .phoneLens, size: 28, lineWidth: 1.4)
            } else {
                let isPhone = CleanUp.isDeviceLens(row.key)
                GlyphView(glyph: Glyph.forLens(row.key, isPhone: isPhone) ?? .prime, size: 28, lineWidth: 1.4)
            }
        }
    }

    private var subtitle: String? {
        if row.isOther { return hasIcons ? "All other \(statistic.itemNoun)" : nil }
        switch statistic.id {
        case "cameras":
            let deviceClass = CleanUp.deviceClass(cameraKey: row.key)
            return [CleanUp.splitCameraKey(row.key).brand, deviceClass == .unknown ? nil : deviceClass.displayName]
                .compactMap { $0 }.joined(separator: " · ")
        case "lenses":
            return lensBrand.map { "On \($0) cameras" }
        default:
            return nil
        }
    }
}

// MARK: chart panel

private struct ChartPanel: View {
    let model: StatisticsModel
    let statistic: Statistic
    /// The kind drawn.
    let style: ChartStyle
    /// The kind chosen, which the switch shows: Over time while its grid is still counted (M24-00).
    let chosen: ChartStyle
    let summary: StatisticSummary
    let colors: [String: Color]
    /// The split's numbers and segment colours (M19-04); `nil` with no split.
    var split: SplitSummary?
    var splitColors: [String: Color] = [:]
    var splitTextColors: [String: Color] = [:]
    /// Opens the Share image sheet; `nil` while there is nothing to draw (M16-03).
    var share: (() -> Void)?

    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("chart panel body")
        #endif
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                readout
                Spacer()
                // M19-04: beside Share image and the switch; not on Focal lengths, which has no split.
                // M26-00a: the controls are always drawn on one line at their own width; the
                // readout before them takes what room is left.
                if !model.selected.splits.isEmpty { SplitPicker(model: model, statistic: model.selected).fixedSize() }
                ShareImageButton(action: share).fixedSize()
                // M24-00: a statistic with one chart kind shows no switch.
                if model.selected.switchKinds.count > 1 {
                    ChartSwitch(statistic: model.selected, style: chosen, splitOn: model.split(for: model.selected) != nil) {
                        model.setChartStyle($0, for: statistic)
                    }
                    .fixedSize()
                }
            }
            // The legend under the top controls, at most two lines (M19-04).
            if let split, summary.total > 0 {
                SplitLegend(split: split, colors: splitColors,
                            hovered: Binding(get: { model.hoveredSegment }, set: { model.hoveredSegment = $0 }))
            }
            chart.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .bottom) {
                Text(String(format: "%02d", statistic.number)).font(Typography.display(44))
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    // M33-03: stops left on the table, a count with its definition, not a score.
                    if statistic.id == "stopsDown", let table = model.stopsOnTheTable {
                        Text("Stops left on the table · \(table.formatted()) \(table == 1 ? "photo" : "photos") at ISO 3,200 or above, two or more stops down")
                            .labelText(12, weight: .semibold, tracking: 0.12).foregroundStyle(Theme.panelInk)
                            .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("statistics.onTheTable")
                    }
                    // M32-05: with all lenses Apertures leaves phones and tablets out, and says how many.
                    if summary.leftOut > 0 {
                        Text(summary.leftOut == 1 ? "1 phone photo left out" : "\(summary.leftOut.formatted()) phone photos left out")
                            .labelText(12, weight: .semibold, tracking: 0.12).foregroundStyle(Theme.panelInk)
                            .accessibilityIdentifier("statistics.leftOut")
                    }
                    Text(caption).labelText(12, weight: .regular, tracking: 0.12).foregroundStyle(Theme.panelInkSecondary)
                }
            }
        }
        .foregroundStyle(Theme.panelInk)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
        #if DEBUG
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { ScreenFit.chartPanelHeight = $0 }
        #endif
        // Rendered screenshots: the Split by list open, over the legend and the chart.
        .overlayPreferenceValue(SplitButtonBounds.self) { anchor in
            if drawnOpen, let anchor {
                GeometryReader { geometry in
                    SplitPicker.drawnOpen(model: model, statistic: model.selected, under: geometry[anchor])
                }
            }
        }
    }

    @Environment(\.splitListDrawnOpen) private var drawnOpen
    @Environment(\.accentColors) private var accent

    @ViewBuilder private var chart: some View {
        if summary.total == 0 {
            NothingToDraw(text: model.emptyReason(for: statistic, summary: summary),
                          resetRange: model.dateRange == nil ? nil : { model.resetRange() })
        } else if let kind = ChartKinds.kind(for: style), kind.canDraw(statistic) {
            kind.makeChart(ChartInput(
                statistic: statistic, rows: summary.chartRows, total: summary.total, colors: colors,
                listKeys: Set(summary.listRows.filter { !$0.isOther }.map(\.key)),
                hoveredKey: Binding(get: { model.hoveredKey }, set: { model.hoveredKey = $0 }),
                lensCropFactor: model.lensCropFactor,
                lensPicked: statistic.id == "focalLengths" && model.lens != nil,
                split: style == .bar ? split : nil, splitColors: splitColors, splitTextColors: splitTextColors,
                hoveredSegment: Binding(get: { model.hoveredSegment }, set: { model.hoveredSegment = $0 }),
                overTime: style == .overTime ? model.overTimeSummary(for: model.selected) : nil,
                ramp: ChartPalette.ramp(accent),
                hoveredColumn: Binding(get: { model.hoveredColumn }, set: { model.hoveredColumn = $0 }),
                hoveredCellLine: Binding(get: { model.hoveredCellLine }, set: { model.hoveredCellLine = $0 })
            ))
        }
    }

    /// The narrowest the readout's name is cut to before its share goes (M26-00a).
    static let readoutNameMinimum: CGFloat = 72

    /// Name, count and share of whatever the pointer is over. It takes the room the
    /// controls leave (M26-00a): its name is cut first, down to a few letters, then the
    /// share goes, then the whole line is not drawn.
    @ViewBuilder private var readout: some View {
        // M28-02: a row "Smaller items" opens into reads its own numbers.
        let rows = summary.chartRows + summary.listRows + summary.smallerRows
        if let key = model.hoveredKey, let row = rows.first(where: { $0.key == key }) {
            let name = Text(row.label).displayText(20).lineLimit(1)
                .frame(minWidth: Self.readoutNameMinimum, idealWidth: Self.readoutNameMinimum, alignment: .leading)
            let count = Text(row.value.formatted()).font(Typography.display(20)).monospacedDigit().fixedSize()
                .accessibilityIdentifier("statistics.readoutCount")
            let share = Text(row.share.formatted(.percent.precision(.fractionLength(1)))).font(Typography.body(13)).monospacedDigit()
                .foregroundStyle(Theme.panelInkSecondary).fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { name; count; share }
                HStack(alignment: .firstTextBaseline, spacing: 10) { name; count }
                Color.clear.frame(width: 0, height: 0)
            }
        } else if statistic.id == "focalLengths" {
            ViewThatFits(in: .horizontal) { focalLengthsKey; Color.clear.frame(width: 0, height: 0) }
        } else {
            GlyphView(glyph: .crosshair, size: 32, lineWidth: 1.8, color: Theme.panelInk)
        }
    }

    /// Focal lengths' key to its bars and the classic primes' lines.
    private var focalLengthsKey: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) { Rectangle().fill(Theme.panelInk).frame(width: 12, height: 12); Text("Photos") }
            HStack(spacing: 8) {
                Rectangle().stroke(Theme.panelInkSecondary, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: 16, height: 0.5)
                Text("Classic primes")
            }
        }
        .labelText(12, weight: .regular, tracking: 0.08)
        .foregroundStyle(Theme.panelInkSecondary)
    }

    private var caption: String {
        // M23-05: Over time's columns.
        if style == .overTime { return model.overTimeSummary(for: model.selected)?.byMonth == true ? "One column per month" : "One column per year" }
        return ChartCaption.text(statistic: statistic, style: style, chartRows: summary.chartRows, lensPicked: model.lens != nil)
    }
}

/// The panel with nothing to draw: why, in one line, and for a range with nothing in it the way
/// back (M14-04).
struct NothingToDraw: View {
    let text: String
    /// `nil` with no range set.
    let resetRange: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            GlyphView(glyph: .crosshair, size: 44, lineWidth: 1.5, color: Theme.panelInkSecondary)
            Text(text)
                .font(Typography.body(16)).foregroundStyle(Theme.panelInk)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
                .accessibilityIdentifier("statistics.empty")
            if let resetRange {
                Button(action: resetRange) {
                    Text("Reset date range").labelText(12, tracking: 0.1)
                        .padding(.horizontal, 16)
                        .frame(minHeight: Theme.minHitTarget)
                        .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: Theme.ruleWidth))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("statistics.emptyReset")
            }
        }
    }
}

/// The line under a chart: what its bars or slices are. The share card has it too (M16-02).
enum ChartCaption {
    static func text(statistic: Statistic, style: ChartStyle, chartRows: [SummaryRow], lensPicked: Bool) -> String {
        switch (statistic.id, style) {
        case ("years", _): return statistic.dimension.id == Dimension.month.id ? "One bar per month" : "One bar per year"
        case ("focalLengths", _): return lensPicked ? "One bar per focal length as shot" : "One bar per 35mm-equivalent length"
        case ("focalRanges", .bar): return "In focal order"
        case ("apertures", .bar): return "One bar per third of a stop"
        case ("stopsDown", .bar): return "One bar per third of a stop down"
        default:
            let shown = chartRows.filter { !$0.isOther }.count
            let folded = chartRows.contains { $0.isOther }
            return folded ? "\(numberWord(shown)) largest, the rest grouped" : "Every \(statistic.headline.lowercased())"
        }
    }

    static func numberWord(_ n: Int) -> String {
        let words = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve",
                     "Thirteen", "Fourteen", "Fifteen"]
        return n < words.count ? words[n] : String(n)
    }
}

/// "Share image" on the chart panel, beside the Pie / Bars switch (M16-03), drawn
/// like it, and on a lens's page over the dark ground (M37-04). Greyed and disabled while
/// there is nothing to draw.
struct ShareImageButton: View {
    let action: (() -> Void)?
    var ink = Theme.panelInk
    var off = Theme.switchInactive

    var body: some View {
        Button { action?() } label: {
            Text("Share image").labelText(12, tracking: 0.1)
                .foregroundStyle(action == nil ? off : ink)
                .padding(.horizontal, 16)
                .frame(minHeight: Theme.minHitTarget)
                .overlay(Rectangle().stroke(action == nil ? off : ink, lineWidth: Theme.ruleWidth))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .help("A picture of this chart to copy, share or drag out")
        .accessibilityIdentifier("statistics.shareImage")
    }
}

/// The chart switch on the panel (M23-05): up to three choices, Pie, Bars and Over time,
/// only those the statistic has. With a split on, only Bars can be chosen.
private struct ChartSwitch: View {
    let statistic: Statistic
    let style: ChartStyle
    /// A split is on: the chart is bars, and Pie and Over time are disabled (M19-04, M23-05).
    var splitOn = false
    let pick: (ChartStyle) -> Void

    static func title(_ style: ChartStyle) -> String {
        switch style {
        case .pie: "Pie"
        case .bar: "Bars"
        case .overTime: "Over time"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(statistic.switchKinds, id: \.self) { option($0, Self.title($0)) }
        }
        .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: Theme.ruleWidth))
        // M24-02: VoiceOver reads the choices, the chosen one marked selected.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chart kind")
    }

    @ViewBuilder private func option(_ option: ChartStyle, _ title: String) -> some View {
        let on = option == style
        let allowed = statistic.charts.contains(option) && !(splitOn && option != .bar)
        Button { pick(option) } label: {
            Text(title).labelText(12, tracking: 0.1)
                .foregroundStyle(on ? Theme.ink : allowed ? Theme.panelInk : Theme.switchInactive)
                .padding(.horizontal, 16)
                .frame(minHeight: Theme.minHitTarget)
                .background(on ? Theme.panelInk : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chart.\(option.rawValue)")
        .disabled(!allowed)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "All lenses" or one lens of the source, as in StatsBar.dc.html. A plain
/// button opening a list, so it draws the same on screen and in a rendered image.
struct LensPicker: View {
    let model: StatisticsModel
    /// The label beside the button instead of above it, at short window heights (M15-00).
    var inline = false
    @FocusState private var listFocused: Bool

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            Text("Lens").labelText(12, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
            Button { model.lensListOpen.toggle() } label: {
                HStack {
                    Text(model.lens ?? "All lenses").font(Typography.body(14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("▾").font(Typography.body(13)).accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: Theme.minHitTarget)
                .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lens: \(model.lens ?? "All lenses")")
            .accessibilityIdentifier("lensPicker")
            // Open in the model (M17-03), so the screen's Escape closes it wherever the keys are.
            .popover(isPresented: Binding(get: { model.lensListOpen }, set: { model.lensListOpen = $0 }), arrowEdge: .bottom) { list }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                option(nil, "All lenses", count: nil)
                ForEach(model.lenses, id: \.key) { group in
                    option(group.key, group.key, count: Int(group.value))
                }
            }
        }
        .frame(width: 420, height: 420)
        .background(Theme.ground)
        // M17-03: the open list has the keys; Escape closes it, and the next Escape is the screen's.
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .onKeyPress(.escape) {
            model.lensListOpen = false
            return .handled
        }
    }

    private func option(_ lens: String?, _ title: String, count: Int?) -> some View {
        Button {
            model.lens = lens
            model.lensListOpen = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Typography.body(13, weight: lens == model.lens ? .semibold : .regular)).lineLimit(1)
                    // M33-03: on Stops down, each lens's maximum and where it came from.
                    if model.selected.id == "stopsDown", let lens, let line = model.maximumLine(for: lens) {
                        Text(line).labelText(10, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                }
                Spacer()
                if let count { Text(count.formatted()).font(Typography.body(12)).monospacedDigit().foregroundStyle(Theme.inkSecondary) }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(lens == model.lens ? Theme.rule : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Split by" on the chart panel (M19-04), drawn like Share image, opening a list in
/// the style of the lens picker: None, then the dimensions this statistic can be
/// split by. It reads "Split by Lens" with a split on. The list's open state is the
/// model's, so the screen's Escape closes it before going back.
struct SplitPicker: View {
    let model: StatisticsModel
    let statistic: Statistic
    @FocusState private var listFocused: Bool

    var body: some View {
        let split = model.split(for: statistic)
        Button { model.splitListOpen.toggle() } label: {
            HStack(spacing: 8) {
                Text(split.map { "Split by \($0.name)" } ?? "Split by").labelText(12, tracking: 0.1)
                Text("▾").font(Typography.body(12)).accessibilityHidden(true)
            }
            .foregroundStyle(Theme.panelInk)
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.minHitTarget)
            .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: Theme.ruleWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Divide each bar by a second dimension")
        // M20-05: VoiceOver reads the control and its current choice.
        .accessibilityLabel("Split by")
        .accessibilityValue(split?.name ?? "None")
        .accessibilityIdentifier("statistics.split")
        .popover(isPresented: Binding(get: { model.splitListOpen }, set: { model.splitListOpen = $0 }), arrowEdge: .bottom) { list }
        // Where the panel draws the list open in a rendered screenshot.
        .anchorPreference(key: SplitButtonBounds.self, value: .bounds) { $0 }
    }

    private var list: some View {
        options
        // The open list has the keys; Escape closes it, and the next Escape is the screen's.
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .onKeyPress(.escape) {
            model.splitListOpen = false
            return .handled
        }
    }

    /// None, then the statistic's splits.
    var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            option(nil, "None")
            ForEach(statistic.splits) { split in option(split, split.name) }
        }
        .frame(width: 220)
        .padding(.vertical, 6)
        .background(Theme.ground)
    }

    /// Rendered screenshots: the list as the popover shows it, under the button at `bounds`.
    static func drawnOpen(model: StatisticsModel, statistic: Statistic, under bounds: CGRect) -> some View {
        SplitPicker(model: model, statistic: statistic).options
            .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
            .shadow(radius: 8)
            .fixedSize()
            .offset(x: bounds.minX, y: bounds.maxY + 8)
    }

    private func option(_ split: Split?, _ title: String) -> some View {
        let on = model.split(for: statistic) == split
        return Button { model.setSplit(split, for: statistic) } label: {
            HStack {
                Text(title).font(Typography.body(13, weight: on ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(on ? Theme.rule : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("split.\(split?.id ?? "none")")
    }
}

extension EnvironmentValues {
    /// Rendered screenshots: the Split by list shown open (M19-05), as a popover cannot be.
    @Entry var splitListDrawnOpen = false
}

/// The Split by button's bounds, for drawing its list open in a rendered screenshot.
struct SplitButtonBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The legend of a split chart (M19-04): the split's name, then a swatch and a name
/// for each segment kind in stack order, on at most two lines. Names are shortened
/// with the rule bar labels use, more if two lines need it. A named series with no
/// photos in the current range is dimmed. Drawn from the split summary alone, so the
/// share card can draw it too.
struct SplitLegend: View {
    let split: SplitSummary
    let colors: [String: Color]
    /// M20-02: hovering an item lights its series (or its rank) in every bar.
    var hovered: Binding<HoveredSegment?> = .constant(nil)
    var fontSize: CGFloat = 11
    /// M26-00c: the share card's legend of a split with a unit may take a third line, so
    /// that no name is cut there.
    var onCard = false

    /// The height of `lines` lines of items.
    private func height(_ lines: Int) -> CGFloat { (fontSize + 5) * CGFloat(lines) + 6 * CGFloat(lines - 1) }

    private var variants: [Variant] { Self.variants(split.split, onCard: onCard) }
    private var mostLines: Int { variants.map(\.lines).max() ?? 2 }

    private func title(_ variant: Variant) -> String {
        variant.compact ? split.split.compactName ?? split.split.name : split.split.name
    }

    private func name(_ series: SplitSummary.Series, _ variant: Variant) -> String {
        SplitLegend.short(variant.compact && series.kind != .unknown ? split.split.compactLabel(for: series.id) : series.label,
                          limit: variant.limit)
    }

    /// Between two items, and between two lines.
    private static let spacing: CGFloat = 14, lineSpacing: CGFloat = 6

    var body: some View {
        // M37-07: the form is chosen by arithmetic, and it alone is built.
        GeometryReader { space in
            items(form(in: space.size))
        }
        .frame(maxWidth: .infinity, maxHeight: height(mostLines), alignment: .topLeading)
        .foregroundStyle(Theme.panelInk)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statistics.legend")
    }

    private func items(_ variant: Variant) -> some View {
        FlowLayout(spacing: Self.spacing, lineSpacing: Self.lineSpacing) {
            Text(title(variant)).labelText(fontSize, tracking: 0.14)
            ForEach(split.series) { series in
                HStack(spacing: 6) {
                    Rectangle().fill(colors[series.id] ?? Theme.panelInk).frame(width: 10, height: 10)
                    Text(name(series, variant)).labelText(fontSize, weight: .regular, tracking: 0.08)
                        .lineLimit(1).fixedSize()
                }
                .opacity(series.total == 0 ? 0.4 : 1)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { hovered.wrappedValue = HoveredSegment(series: series.id, row: nil) }
                    else if hovered.wrappedValue?.series == series.id { hovered.wrappedValue = nil }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    #if DEBUG
    /// For the check: the form a `ViewThatFits` of them all took until M37-07, by laying each out.
    func measuredForm(in space: CGSize) -> Variant {
        variants.first { variant in
            let tall = NSHostingController(rootView: items(variant)).sizeThatFits(in: CGSize(width: space.width, height: 9_999)).height
            return tall <= space.height && (variant.lines == mostLines || tall <= height(variant.lines) + 0.5)
        } ?? variants[variants.count - 1]
    }
    var mostHeight: CGFloat { height(mostLines) }
    #endif

    /// The first form that fits `space` on the lines it may take, else the last. Each name is
    /// measured once, however many forms write it alike.
    func form(in space: CGSize) -> Variant {
        let heading = LabelMeasure(size: fontSize, weight: .semibold, tracking: 0.14), label = LabelMeasure(size: fontSize)
        var known: [String: CGFloat] = [:]
        func item(_ name: String) -> CGFloat {
            if let width = known[name] { return width }
            let width = 10 + 6 + label.width(name)
            known[name] = width
            return width
        }
        let line = max(heading.height, label.height, 10)
        return variants.first { variant in
            var lines = 1, x = heading.width(title(variant))
            for series in split.series {
                let width = item(name(series, variant))
                if x + Self.spacing + width > space.width { lines += 1; x = width } else { x += Self.spacing + width }
            }
            let tall = line * CGFloat(lines) + Self.lineSpacing * CGFloat(lines - 1)
            return tall <= space.height && (variant.lines == mostLines || tall <= height(variant.lines) + 0.5)
        } ?? variants[variants.count - 1]
    }

    /// The legend's forms, tried in turn until one fits on two lines: the names cut ever
    /// shorter. M25-04: a split with a unit (Focal range) first moves the unit into its name
    /// ("FOCAL RANGE, MM", "UNDER 18", "18–23") before any name is cut.
    /// M26-00c: on the share card, a split with a unit tries its short names on three lines,
    /// uncut, before any name is cut on two.
    struct Variant: Hashable {
        let compact: Bool
        let limit: Int
        var lines = 2
    }

    static func variants(_ split: Split, onCard: Bool = false) -> [Variant] {
        let limits = [22, 16, 12, 8]
        guard split.compactName != nil else { return limits.map { Variant(compact: false, limit: $0) } }
        let uncut = Int.max
        if onCard {
            return [Variant(compact: false, limit: uncut), Variant(compact: true, limit: uncut), Variant(compact: true, limit: uncut, lines: 3)]
                + limits.map { Variant(compact: true, limit: $0, lines: 3) }
        }
        return [Variant(compact: false, limit: limits[0])] + limits.map { Variant(compact: true, limit: $0) }
    }

    /// The bar labels' rule: a long name cut with an ellipsis.
    static func short(_ name: String, limit: Int) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)) + "…"
    }
}

/// One line that takes the width of the widest of its forms that fits the width offered, else all
/// of that: what a `ViewThatFits` of the forms would take, without making them (M37-07).
struct OneLineForm: Layout {
    let widths: [CGFloat]
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? .infinity
        return CGSize(width: widths.first { $0 <= offered } ?? offered, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Items left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6

    private func lines(width: CGFloat, subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + spacing + size.width > width {
                lines.append([])
                x = 0
            }
            x += (x > 0 ? spacing : 0) + size.width
            lines[lines.count - 1].append((index, size))
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = lines(width: width, subviews: subviews)
        let height = lines.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + lineSpacing * CGFloat(max(lines.count - 1, 0))
        let widest = lines.map { $0.map(\.size.width).reduce(0, +) + spacing * CGFloat(max($0.count - 1, 0)) }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(width: bounds.width, subviews: subviews) {
            let height = line.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + lineSpacing
        }
    }
}

/// A series swatch on a small paper chip, so every colour, black included,
/// reads as a colour on the black ground.
struct SwatchChip: View {
    let color: Color

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay(Rectangle().fill(color).frame(width: 12, height: 12))
            .accessibilityHidden(true)
    }
}

/// A list row over time (M24-01): its cells side by side, in the grid's fills and order,
/// empty cells included (left as the paper), at the place and size of the split's strip.
struct OverTimeStrip: View {
    let cells: [Color?]

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay {
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        Rectangle().fill(cell ?? Theme.panel)
                    }
                }
                .frame(width: 14, height: 12)
            }
            .accessibilityHidden(true)
    }
}

/// A list row's split (M20-01): a small stacked strip of its segments, in the bar's
/// colours and order, on the same paper chip as the swatch it replaces.
struct SplitStrip: View {
    let strip: [(color: Color, value: Int)]

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay {
                GeometryReader { geometry in
                    let total = CGFloat(max(strip.reduce(0) { $0 + $1.value }, 1))
                    HStack(spacing: 0) {
                        ForEach(Array(strip.enumerated()), id: \.offset) { _, piece in
                            Rectangle().fill(piece.color).frame(width: geometry.size.width * CGFloat(piece.value) / total)
                        }
                    }
                }
                .frame(width: 14, height: 12)
            }
            .accessibilityHidden(true)
    }
}
