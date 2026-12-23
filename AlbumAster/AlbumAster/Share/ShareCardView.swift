import AsterCore
import SwiftUI

/// The share image (M16-02): a designed card of one statistic, not a
/// screenshot. 960 × 720 points drawn at 2.5 pixels per point, so the PNG is
/// 2400 × 1800 (4:3) and its type reads well in a feed. Tokens and the
/// user's accent only; the same list rows and chart kinds as the screen.
///
/// It is handed a `ShareCard` and the colours, never the source: no library,
/// folder or path can appear on it, and neither can a photo.
struct ShareCardView: View {
    static let size = CGSize(width: 960, height: 720)
    static let scale: CGFloat = 2.5
    static var pixelSize: CGSize { CGSize(width: size.width * scale, height: size.height * scale) }

    let card: ShareCard
    /// The statistic as drawn (Years by month for a short range).
    let statistic: Statistic
    let style: ChartStyle
    let colors: [String: Color]

    /// The context line with each part that holds a range unbreakable: no-break spaces, and word
    /// joiners round the dash, after which a line may otherwise break.
    static func keepingRangesWhole(_ context: String) -> String {
        context.components(separatedBy: " · ").map { part in
            guard part.contains(" – ") else { return part }
            return part.replacingOccurrences(of: " – ", with: "\u{2060}–\u{2060}").replacingOccurrences(of: " ", with: "\u{00A0}")
                .replacingOccurrences(of: "\u{2060}–\u{2060}", with: "\u{00A0}\u{2060}–\u{2060}\u{00A0}")
        }.joined(separator: " · ")
    }
    var lensBrands: [String: String] = [:]
    var lensCropFactor: Double?
    /// M20-06: a split card's numbers and segment colours, as on screen.
    var split: SplitSummary?
    var splitColors: [String: Color] = [:]
    var splitTextColors: [String: Color] = [:]
    /// M24-04: an Over time card's grid, as on screen.
    var overTime: OverTimeSummary?
    /// Review renders only: another layout than the card's own (M17-00).
    var layoutOverride: Layout?

    typealias Layout = ShareCard.Layout
    /// The card's layout, chosen from the statistic in the core (M19-02): the tall
    /// panel for Years and Years by month, the standard layout for every other card.
    var layout: Layout { layoutOverride ?? card.layout }

    @Environment(\.accentColors) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch layout {
            case .standard:
                header
                HStack(alignment: .top, spacing: 32) {
                    rows.frame(width: 400, alignment: .top)
                    panel
                }
                .padding(.top, 24)
                .frame(maxHeight: .infinity, alignment: .top)
            case .tallPanel:
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        rows.padding(.top, 24)
                    }
                    .frame(width: 400, alignment: .topLeading)
                    panel
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            CardFooter().padding(.top, 20)
        }
        .padding(EdgeInsets(top: 38, leading: 48, bottom: 28, trailing: 48))
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Photos by").font(Typography.serif(30)).padding(.bottom, 6)
            Text(card.headline).headlineText(92).foregroundStyle(accent.accent)
                .lineLimit(1).minimumScaleFactor(0.5)
            // M24-04: in the tall panel's 400-point column a long line ("… · OVER TIME") takes a
            // second line rather than losing its end.
            // M33-06: and a range ("2016 – 2025", "JUL 2022 – DEC 2024") stays whole on its line:
            // the line breaks only between its parts.
            Text(Self.keepingRangesWhole(card.context))
                .labelText(14, tracking: 0.14).foregroundStyle(Theme.inkSecondary)
                .lineLimit(layout == .tallPanel ? 2 : 1).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: layout == .tallPanel)
                .padding(.top, 16)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(card.rows) { row in
                ListRow(statistic: statistic, row: row, color: colors[row.key] ?? ChartPalette.other.color,
                        lensBrand: lensBrands[row.key], hovered: false, split: splitLine(row), overTime: overTimeLine(row))
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    /// A row's strip and "mostly" line (M20-06). The card's own "Smaller items" takes
    /// them from the rows it folds (`mostly(combining:)`).
    private func splitLine(_ row: SummaryRow) -> ListRow.SplitLine? {
        guard let split else { return nil }
        let keys = row.isOther && !card.foldedKeys.isEmpty ? card.foldedKeys : [row.key]
        return ListRow.SplitLine(row: row, split: split, colors: splitColors,
                                 segments: split.listSegments(combining: keys), mostly: split.mostly(combining: keys))
    }

    /// A row's strip of cells and span line (M24-04), the card's own "Smaller items" added
    /// up from the grid rows the card does not name (`OverTimeSummary.cardRow`).
    private func overTimeLine(_ row: SummaryRow) -> ListRow.OverTimeLine? {
        guard let overTime else { return nil }
        let line = overTime.cardRow(row, of: card.rows)
        let ramp = ChartPalette.ramp(accent)
        return ListRow.OverTimeLine(cells: line.levels.map { $0 > 0 ? ramp[min($0, ramp.count) - 1] : nil },
                                    forms: overTime.spanLine(for: line)?.shorter ?? [])
    }

    private var caption: String {
        if let overTime { return overTime.byMonth ? "One column per month" : "One column per year" }
        return ChartCaption.text(statistic: statistic, style: style, chartRows: card.chartRows, lensPicked: card.lens != nil)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lens = card.lens {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Lens").labelText(11, weight: .regular, tracking: 0.14).foregroundStyle(Theme.panelInkSecondary)
                    Text(lens).font(Typography.body(14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }
            } else if statistic.id == "focalLengths" {
                legend
            } else if let split {
                // M20-06: the legend, by the same rule as the screen; M26-00c: with a third
                // line for Focal range's names, which the chart below gives up.
                SplitLegend(split: split, colors: splitColors, onCard: true)
            }
            chart.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(caption)
                .labelText(11, weight: .regular, tracking: 0.12).foregroundStyle(Theme.panelInkSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(Theme.panelInk)
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }

    /// As on the screen's Focal lengths panel: the bars, and the dashed classic primes.
    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) { Rectangle().fill(Theme.panelInk).frame(width: 12, height: 12); Text("Photos") }
            HStack(spacing: 8) {
                Rectangle().stroke(Theme.panelInkSecondary, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: 16, height: 0.5)
                Text("Classic primes")
            }
        }
        .labelText(11, weight: .regular, tracking: 0.08)
        .foregroundStyle(Theme.panelInkSecondary)
    }

    @ViewBuilder private var chart: some View {
        if let kind = ChartKinds.kind(for: style), kind.canDraw(statistic) {
            kind.makeChart(ChartInput(
                statistic: statistic, rows: card.chartRows, total: card.total, colors: colors,
                listKeys: Set(card.rows.filter { !$0.isOther }.map(\.key)),
                hoveredKey: .constant(nil),
                lensCropFactor: lensCropFactor,
                lensPicked: card.lens != nil,
                axisLabels: 7,
                headroom: card.lens != nil ? 1.25 : 1,
                split: style == .bar ? split : nil, splitColors: splitColors, splitTextColors: splitTextColors,
                overTime: overTime, ramp: ChartPalette.ramp(accent)
            ))
            // Room for the classic primes' labels, which stack upwards where they crowd.
            .padding(.top, statistic.id == "focalLengths" ? 22 : 0)
        }
    }
}

/// The line every card ends with.
struct CardFooter: View {
    var body: some View {
        HStack(spacing: 10) {
            AsterMark(size: 20)
            Text("Album Aster").displayText(16).tracking(0.6)
            Spacer()
            Text("albumaster.com").font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

extension ShareCardView {
    /// The card of the statistic showing on `model`, in the screen's colours;
    /// `nil` when the statistic has nothing to draw.
    @MainActor init?(model: StatisticsModel, accent: AccentColors, layoutOverride: Layout? = nil) {
        guard let card = model.shareCard(), let summary = model.summary(for: model.selected) else { return nil }
        let statistic = model.shown(model.selected)
        // As drawn on screen: bars while a split is on (M19-04), with the split (M20-06);
        // Over time with its grid (M24-04), once the grid is counted.
        let style = model.drawnStyle(for: model.selected)
        let split = model.splitSummary(for: model.selected)
        // The screen's colours: the same palette over the same rows.
        let palette = ChartPalette(accent: accent, statistic: statistic, brandOrder: model.brandOrder, lensBrands: model.lensBrands)
        // M33-00d: rows of the card's own (Apertures' whole stops) by the same rule.
        var colors = palette.colors(for: summary.chartRows, style: style)
            .merging(palette.colors(for: summary.listRows, style: style)) { chart, _ in chart }
            .merging(palette.colors(for: card.rows.filter { !$0.isOther }, style: style)) { known, _ in known }
        // M33-06: a list of whole stops over a chart in thirds: the chart lights every third of
        // the list's largest whole stop, in that row's colour, and draws the rest as it would.
        if let top = card.rows.first(where: { !$0.isOther }), top.key.hasPrefix(ShareCard.wholeStopRowKey("")) {
            let lit = palette.colors(for: summary.chartRows, style: style)
            let plain = summary.chartRows.compactMap { row in lit[row.key].flatMap { $0 == colors[top.key] ? nil : $0 } }.first
            for row in summary.chartRows where !row.isOther {
                let inTop = ShareCard.wholeStopRowKey(ofChartKey: row.key, stopsDown: statistic.dimension.isStopsDown) == top.key
                colors[row.key] = inTop ? colors[top.key] : (plain ?? colors[row.key])
            }
        }
        self.init(card: card, statistic: statistic, style: style, colors: colors,
                  lensBrands: model.lensBrands, lensCropFactor: model.lensCropFactor,
                  split: split, splitColors: palette.splitColors(split), splitTextColors: palette.splitTextColors(split),
                  overTime: style == .overTime ? model.overTimeSummary(for: model.selected) : nil,
                  layoutOverride: layoutOverride)
    }

    /// The card as a 2400 × 1800 PNG.
    @MainActor func png(accent: AccentColors) -> Data? {
        OffscreenRenderer.png(self, size: Self.size, scale: Self.scale, accent: accent)
    }
}
