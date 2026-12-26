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
