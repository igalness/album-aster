import AsterCore
import SwiftUI

struct ChartPanel: View {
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
