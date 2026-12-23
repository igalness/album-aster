import AppKit
import AsterCore
import Charts
import SwiftUI

/// What a chart kind is handed to draw one statistic.
struct ChartInput {
    let statistic: Statistic
    /// In the chart's order.
    let rows: [SummaryRow]
    let total: Int
    let colors: [String: Color]
    /// Keys the list shows on their own; anything else is in its "Smaller items" row.
    let listKeys: Set<String>
    let hoveredKey: Binding<String?>
    /// Focal lengths only: the picked lens's crop factor, or `nil` for all lenses.
    var lensCropFactor: Double?
    var lensPicked = false
    /// At most about this many labels under vertical bars; the share card's narrower panel takes fewer (M16-02).
    var axisLabels = 14
    /// Focal lengths: the value axis reaches this much above the tallest bar, so the counts written over
    /// the tallest bars clear the primes' labels in the share card's shorter panel (M16-02).
    var headroom = 1.0
    /// M19-04: a split chart's numbers, lined up with `rows`, and each series' colour; bars only.
    var split: SplitSummary?
    var splitColors: [String: Color] = [:]
    /// M20-00: the text colour on each series' fill, by the accent rule.
    var splitTextColors: [String: Color] = [:]
    /// M20-02: what segment the pointer is over: its series, and with each bar's own the
    /// bar too (a rank lit in that bar only). A legend item lights its series in every bar.
    var hoveredSegment: Binding<HoveredSegment?> = .constant(nil)
    /// M23-05: Over time's grid, lined up with `rows`, and its four fills, lightest first.
    var overTime: OverTimeSummary?
    var ramp: [Color] = []
    /// M24-02: Over time's hovered column (by key) and the hovered cell's numbers for the list.
    var hoveredColumn: Binding<String?> = .constant(nil)
    var hoveredCellLine: Binding<String?> = .constant(nil)

    /// One stacked segment of a bar, from `start` to `end` on the value axis.
    struct Piece: Identifiable {
        /// The series: its colour and place in the stack.
        let id: String
        let start: Double
        let end: Double
        let color: Color
        let segment: SplitSummary.Segment
    }

    /// A split bar's segments in stack order, from the axis out, with a thin gap of
    /// `gap` (in values) between neighbours so two dark ones never merge; empty ones left out.
    func pieces(_ row: SummaryRow, gap: Double) -> [Piece] {
        guard let split else { return [] }
        let segments = split.segments(for: row).filter { $0.value > 0 }
        var start = 0.0
        return segments.enumerated().map { index, segment in
            let end = start + Double(segment.value)
            defer { start = end }
            var from = start, to = end
            // Never so much that a thin segment disappears.
            let half = min(gap / 2, (end - start) / 4)
            if index > 0 { from += half }
            if index < segments.count - 1 { to -= half }
            return Piece(id: segment.series, start: from, end: to, color: splitColors[segment.series] ?? Theme.panelInk, segment: segment)
        }
    }

    /// Whether a segment is lit: with a segment or legend item hovered, only its series
    /// (in its bar only, for a rank of each bar's own hovered in the chart); else as its bar.
    func isLit(_ piece: Piece, in row: SummaryRow) -> Bool {
        guard let hovered = hoveredSegment.wrappedValue else { return isLit(row.key) }
        return piece.id == hovered.series && (hovered.row == nil || hovered.row == row.key)
    }

    /// The segment a value on the value axis falls in, in a bar; `nil` past the bar's end.
    func piece(of row: SummaryRow, at value: Double) -> Piece? {
        guard value >= 0 else { return nil }
        return pieces(row, gap: 0).first { value >= $0.start && value <= $0.end }
    }

    /// What hovering `piece` of `row` lights (M20-02).
    func hover(_ piece: Piece, of row: SummaryRow) -> HoveredSegment {
        HoveredSegment(series: piece.id, row: split?.rule == .eachBarsOwn ? row.key : nil)
    }

    /// VoiceOver for one bar (M20-05): its total, then its segments largest first with
    /// their values' names: "X-T3, 650 photos. XF 23mm F2, 412. Other lenses, 88."
    func spoken(_ row: SummaryRow) -> String {
        var parts = ["\(row.label), \(row.value.formatted()) \(row.value == 1 ? "photo" : "photos")"]
        if let split {
            let segments = split.segments(for: row).filter { $0.value > 0 }
            parts += segments.sorted { $0.value > $1.value }.map { "\($0.label), \($0.value.formatted())" }
        }
        return parts.joined(separator: ". ") + "."
    }

    /// Whether `key` is lit by the current hover (everything is lit with no hover).
    func isLit(_ key: String) -> Bool {
        guard let hovered = hoveredKey.wrappedValue else { return true }
        if hovered == key { return true }
        // M28-02: a list row the chart folds (one listed rather than folded alone, or opened from
        // "Smaller items") lights the chart's "Smaller items".
        if key == SummaryRow.otherKey, hovered != SummaryRow.otherKey, !rows.contains(where: { $0.key == hovered }) { return true }
        // Hovering the list's "Smaller items" lights everything folded into it.
        return hovered == SummaryRow.otherKey && !listKeys.contains(key)
    }

    func color(_ row: SummaryRow) -> Color { colors[row.key] ?? Theme.panelInk }
}

/// The split segment under the pointer, or the legend item (M20-02).
struct HoveredSegment: Hashable {
    /// The series id: a value with shared series, a rank with each bar's own.
    let series: String
    /// The bar, when only that bar's segment is lit (a rank of each bar's own hovered
    /// in the chart); `nil` lights the series in every bar.
    let row: String?
}

/// A registered way to draw a statistic. Adding a chart kind is one new
/// conforming type listed in `ChartKinds.registered`; statistics and views stay as they are.
protocol ChartKind: Sendable {
    var style: ChartStyle { get }
    /// Which statistics this kind can draw.
    func canDraw(_ statistic: Statistic) -> Bool
    @MainActor func makeChart(_ input: ChartInput) -> AnyView
}

enum ChartKinds {
    static let registered: [any ChartKind] = [PieChartKind(), BarChartKind(), OverTimeChartKind()]

    static func kind(for style: ChartStyle) -> (any ChartKind)? {
        registered.first { $0.style == style }
    }
}

// MARK: pie

/// A donut with the total in the centre, at most eight slices.
struct PieChartKind: ChartKind {
    let style = ChartStyle.pie
    func canDraw(_ statistic: Statistic) -> Bool { statistic.charts.contains(.pie) }
    func makeChart(_ input: ChartInput) -> AnyView { AnyView(PieChartView(input: input)) }
}

private struct PieChartView: View {
    let input: ChartInput
    private static let innerRatio = 0.54

    var body: some View {
        Chart(input.rows) { row in
            SectorMark(angle: .value("Photos", row.value), innerRadius: .ratio(Self.innerRatio))
                .foregroundStyle(input.color(row))
                .opacity(input.isLit(row.key) ? 1 : 0.3)
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame.map({ geometry[$0] }) {
                    VStack(spacing: 2) {
                        Text(input.total.formatted()).font(Typography.display(46)).monospacedDigit()
                        Text("Photos").labelText(12, weight: .regular, tracking: 0.16).foregroundStyle(Theme.panelInkSecondary)
                    }
                    .foregroundStyle(Theme.panelInk)
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let point) = phase, let plot = proxy.plotFrame.map({ geometry[$0] }) else {
                            input.hoveredKey.wrappedValue = nil
                            return
                        }
                        input.hoveredKey.wrappedValue = slice(at: point, in: plot)
                    }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Donut chart of photos by \(input.statistic.headline.lowercased())")
    }

    /// The slice under a point: angle clockwise from the top, within the ring.
    private func slice(at point: CGPoint, in plot: CGRect) -> String? {
        let dx = point.x - plot.midX, dy = point.y - plot.midY
        let radius = min(plot.width, plot.height) / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance <= radius, distance >= radius * Self.innerRatio else { return nil }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        let total = Double(input.rows.reduce(0) { $0 + $1.value })
        guard total > 0 else { return nil }
        var start = 0.0
        for row in input.rows {
            let end = start + Double(row.value) / total * 2 * .pi
            if angle < end { return row.key }
            start = end
        }
        return input.rows.last?.key
    }
}

// MARK: bars

/// Bars, horizontal for rankings and vertical for ranges and timelines.
struct BarChartKind: ChartKind {
    let style = ChartStyle.bar
    func canDraw(_ statistic: Statistic) -> Bool { statistic.charts.contains(.bar) }
    func makeChart(_ input: ChartInput) -> AnyView {
        if input.statistic.dimension.id == Dimension.focalLength.id {
            return AnyView(FocalLengthsView(input: input))
        }
        return AnyView(BarChartView(input: input))
    }
}

private struct BarChartView: View {
    let input: ChartInput

    private var horizontal: Bool { input.statistic.barDirection == .horizontal }
    private var labels: [String: String] { Dictionary(uniqueKeysWithValues: input.rows.map { ($0.key, $0.label) }) }
    private var keys: [String] { input.rows.map(\.key) }

    var body: some View {
        chart
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let point) = phase, let plot = proxy.plotFrame.map({ geometry[$0] }),
                                  plot.contains(point) else {
                                input.hoveredKey.wrappedValue = nil
                                if input.hoveredSegment.wrappedValue != nil { input.hoveredSegment.wrappedValue = nil }
                                return
                            }
                            let local = CGPoint(x: point.x - plot.minX, y: point.y - plot.minY)
                            let key: String? = horizontal ? proxy.value(atY: local.y) : proxy.value(atX: local.x)
                            input.hoveredKey.wrappedValue = key
                            // M20-02: on a split bar, the segment under the pointer.
                            guard input.split != nil else { return }
                            let value: Double? = horizontal ? proxy.value(atX: local.x) : proxy.value(atY: local.y)
                            let row = input.rows.first { $0.key == key }
                            let hovered = row.flatMap { row in value.flatMap { input.piece(of: row, at: $0) }.map { input.hover($0, of: row) } }
                            if input.hoveredSegment.wrappedValue != hovered { input.hoveredSegment.wrappedValue = hovered }
                        }
                }
            }
            .modifier(SpokenBars(input: input))
    }

    /// M20-00: a named (or, M25-04, ordered) segment's value name inside it, where it is wide and tall enough to
    /// hold the name without touching its edges, in the text colour its fill takes by the
    /// accent rule. Never cut: a name that does not fit is not drawn. `along` is the
    /// segment's length in points, `across` the bar's thickness.
    @ViewBuilder private func segmentName(_ piece: ChartInput.Piece, row: SummaryRow, along: CGFloat, across: CGFloat) -> some View {
        let size = horizontal ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
        if piece.segment.kind != .other, piece.segment.kind != .unknown, SegmentName.mayFit(piece.segment.label, in: size) {
            SegmentName(name: piece.segment.label, color: input.splitTextColors[piece.id] ?? Theme.ink, size: size)
                .opacity(input.isLit(piece, in: row) ? 1 : 0.3)
        }
    }

    @ViewBuilder private var chart: some View {
        if horizontal {
            // M14-03: the panel no longer grows with the page. Where rows are too
            // short for a name above each bar, the names move beside the bars.
            GeometryReader { geometry in
                let row = (geometry.size.height - 24) / CGFloat(max(input.rows.count, 1))
                let beside = row < Self.rowForNameAbove
                let plot = Double(geometry.size.width - (beside ? namesWidth + 8 : 0)) - 40
                horizontalChart(rowHeight: row, namesBeside: beside, gap: Self.gapPoints * Double(axis.upper) / max(plot, 1),
                                plotLength: plot)
            }
        } else {
            GeometryReader { geometry in
                verticalChart(gap: Self.gapPoints * Double(axis.upper) / max(Double(geometry.size.height) - 30, 1),
                              plotLength: Double(geometry.size.height) - 30,
                              barWidth: (geometry.size.width - 48) / CGFloat(max(input.rows.count, 1)) * 0.72,
                              plotWidth: geometry.size.width - 48)
            }

        }
    }

    /// The panel-coloured gap between a split bar's segments, in points (M19-04).
    static let gapPoints = 2.0

    /// Points per photo on the value axis, for a segment's length.
    private func points(_ piece: ChartInput.Piece, plotLength: Double) -> CGFloat {
        CGFloat((piece.end - piece.start) / max(Double(axis.upper), 1) * plotLength)
    }

    /// M34-00b: Apertures' and Stops down's first and last labels ("Wide open", "≥ f/32") can be
    /// wider than their bar's slot; centred under it, one would hang past the chart's edge and be
    /// cut. The scale starts (and ends) that much further in, and only then.
    private func labelInsets(plotWidth: CGFloat) -> (start: CGFloat, end: CGFloat) {
        guard isApertures, !keys.isEmpty, plotWidth > 0 else { return (0, 0) }
        func overhang(_ key: String?) -> CGFloat {
            guard let key, let label = labels[key].map(shortLabel) else { return 0 }
            let width = ChartKinds.labelWidth(label)
            // The slot's half, as the scale would place it with no inset, and two points to spare.
            return max(0, (width / 2 + 2 - plotWidth / CGFloat(keys.count) / 2).rounded(.up))
        }
        let shown = thinnedKeys
        return (shown.first == keys.first ? overhang(keys.first) : 0, shown.last == keys.last ? overhang(keys.last) : 0)
    }

    private func verticalChart(gap: Double, plotLength: Double, barWidth: CGFloat, plotWidth: CGFloat) -> some View {
            let insets = labelInsets(plotWidth: plotWidth)
            return Chart(input.rows) { row in
                if input.split != nil {
                    ForEach(input.pieces(row, gap: gap)) { piece in
                        BarMark(x: .value(input.statistic.headline, row.key), yStart: .value("Photos", piece.start),
                                yEnd: .value("Photos", piece.end), width: .ratio(0.72))
                            .foregroundStyle(piece.color)
                            .opacity(input.isLit(piece, in: row) ? 1 : 0.3)
                            .annotation(position: .overlay) {
                                segmentName(piece, row: row, along: points(piece, plotLength: plotLength), across: barWidth)
                            }
                    }
                } else {
                    BarMark(x: .value(input.statistic.headline, row.key), y: .value("Photos", row.value), width: .ratio(0.72))
                        .foregroundStyle(input.color(row))
                        .opacity(input.isLit(row.key) ? 1 : 0.3)
                }
            }
            .chartXScale(domain: keys, range: .plotDimension(startPadding: insets.start, endPadding: insets.end))
            .chartXAxis {
                AxisMarks(values: thinnedKeys) { value in
                    AxisValueLabel {
                        Text(value.as(String.self).flatMap { labels[$0] }.map(shortLabel) ?? "")
                            .font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
                            .fixedSize()
                    }
                }
                // M32-05: Apertures labels its whole stops; every third is a tick.
                if isApertures {
                    AxisMarks(values: keys) { _ in
                        AxisTick(centered: true, length: 5, stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.panelInkSecondary)
                    }
                }
            }
            .chartYScale(domain: 0...axis.upper)
            .chartYAxis { valueAxis }
            #if DEBUG
            // M34-00b: where each label is drawn, from the chart's own scale, for the width checks.
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    let _ = isApertures ? AxisLabelFit.record(proxy: proxy, geometry: geometry, keys: thinnedKeys,
                                                              label: { labels[$0].map(shortLabel) ?? "" }) : ()
                    Color.clear
                }
            }
            #endif
    }

    /// The row height below which a bar's name moves from above it to beside it.
    static let rowForNameAbove: CGFloat = 34

    private func horizontalChart(rowHeight: CGFloat, namesBeside: Bool, gap: Double, plotLength: Double) -> some View {
        Chart(input.rows) { row in
            if input.split != nil {
                ForEach(input.pieces(row, gap: gap)) { piece in
                    BarMark(xStart: .value("Photos", piece.start), xEnd: .value("Photos", piece.end),
                            y: .value(input.statistic.headline, row.key), height: .ratio(0.72))
                        .foregroundStyle(piece.color)
                        .opacity(input.isLit(piece, in: row) ? 1 : 0.3)
                        .annotation(position: .overlay) {
                            // The bar's thickness: 72% of its row, less the room a name above takes.
                            segmentName(piece, row: row, along: points(piece, plotLength: plotLength),
                                        across: (namesBeside ? rowHeight : rowHeight - 18) * 0.72)
                        }
                }
            } else {
                BarMark(x: .value("Photos", row.value), y: .value(input.statistic.headline, row.key),
                        height: .ratio(0.72))
                    .foregroundStyle(input.color(row))
                    .opacity(input.isLit(row.key) ? 1 : 0.3)
            }
        }
        .chartYScale(domain: keys)
        .chartYAxis {
            // Beside the bars the names are drawn in the overlay below instead.
            AxisMarks(values: namesBeside ? [] : keys) { value in
                AxisValueLabel {
                    Text(value.as(String.self).flatMap { labels[$0] } ?? "")
                        .font(Typography.body(12)).foregroundStyle(Theme.panelInk)
                }
            }
        }
        .chartXScale(domain: 0...axis.upper)
        .chartXAxis { valueAxis }
        .chartOverlay(alignment: .topLeading) { proxy in
            // Names at the centre of each bar, to the left of the plot, in the room the padding leaves.
            if namesBeside {
                GeometryReader { geometry in
                    if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                        ForEach(input.rows) { row in
                            if let y = proxy.position(forY: row.key) {
                                Text(Self.short(row.label))
                                    .font(Typography.body(12)).foregroundStyle(Theme.panelInk)
                                    .lineLimit(1).fixedSize()
                                    .frame(width: namesWidth, alignment: .trailing)
                                    .position(x: plot.minX - 8 - namesWidth / 2, y: plot.minY + y)
                            }
                        }
                    }
                }
            }
        }
        .padding(.leading, namesBeside ? namesWidth + 8 : 0)
    }

    /// About how wide the longest name beside a bar is, in 12-point type.
    private var namesWidth: CGFloat {
        CGFloat(input.rows.map { Self.short($0.label).count }.max() ?? 0) * 6.6 + 8
    }

    /// A name beside a bar is cut to keep the bars wide: "iPhone SE (2nd gen…".
    static func short(_ name: String, limit: Int = 22) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)) + "…"
    }

    /// Ends at the next sensible step above the largest bar.
    private var axis: ValueAxis { ValueAxis(maximum: input.rows.map(\.value).max() ?? 0) }

    private var valueAxis: some AxisContent {
        AxisMarks(values: axis.ticks) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridLine)
            AxisValueLabel {
                Text((value.as(Int.self) ?? 0).formatted()).font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
            }
        }
    }

    /// Apertures in thirds of a stop (M32-05), and Stops down in thirds (M33-03): whole stops
    /// labelled, every third a tick.
    private var isApertures: Bool {
        (input.statistic.dimension.isAperture && !input.statistic.dimension.isApertureByStop)
            || (input.statistic.dimension.isStopsDown && !input.statistic.dimension.isStopsDownByStop)
    }

    /// With many bars, label only every n-th one so labels never collide. M32-05: Apertures labels
    /// its whole stops and its ends, every other whole stop where there is no room for all.
    private var thinnedKeys: [String] {
        if isApertures {
            let named = input.statistic.dimension.isStopsDown
                ? keys.filter { (Int($0) ?? 1).isMultiple(of: 3) }
                : keys.filter { ApertureScale.wholeStops.contains($0) || $0 == ApertureScale.widerKey || $0 == ApertureScale.narrowerKey }
            let step = max(1, Int((Double(named.count) / Double(input.axisLabels)).rounded(.up)))
            return named.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
        }
        let step = max(1, Int((Double(keys.count) / Double(input.axisLabels)).rounded(.up)))
        return keys.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
    }

    /// "Under 18 mm" reads as "<18" under a focal-range bar; the axis title gives the unit.
    private func shortLabel(_ label: String) -> String {
        switch input.statistic.dimension.id {
        case Dimension.focalRange.id:
            return label.replacingOccurrences(of: "Under ", with: "<").replacingOccurrences(of: " mm and over", with: "+")
                .replacingOccurrences(of: " mm", with: "")
        // M32-05: the ends that hold what lies beyond: "≤ f/1", "≥ f/32".
        case _ where input.statistic.dimension.isAperture:
            return label.replacingOccurrences(of: "f/1 and wider", with: "≤ f/1").replacingOccurrences(of: "f/32 and narrower", with: "≥ f/32")
        default:
            return label
        }
    }
}

/// A value's name inside its segment (M20-00): drawn only when it fits whole, with
/// room to spare on every side.
private struct SegmentName: View {
    let name: String
    let color: Color
    let size: CGSize

    /// Clear of the segment's edges on each side.
    static let inset = CGSize(width: 6, height: 2)

    /// M36-00: false where the name plainly cannot fit, so nothing is made or measured for the
    /// many thin segments. A name within two points of fitting is still decided by the view
    /// itself, as every name was.
    static func mayFit(_ name: String, in size: CGSize) -> Bool {
        let text = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
        return text.width - 2 <= size.width - inset.width * 2 && text.height - 2 <= size.height - inset.height * 2
    }

    var body: some View {
        ViewThatFits(in: [.horizontal, .vertical]) {
            Text(name).font(Typography.body(11, weight: .semibold)).foregroundStyle(color)
                .lineLimit(1).fixedSize()
            Color.clear.frame(width: 0, height: 0)
        }
        .frame(width: max(size.width - Self.inset.width * 2, 0), height: max(size.height - Self.inset.height * 2, 0))
    }
}

/// VoiceOver for a bar chart (M20-05): one element per bar, its total, then with a
/// split its segments largest first, by name. The marks themselves are not read.
private struct SpokenBars: ViewModifier {
    let input: ChartInput

    @ViewBuilder func body(content: Content) -> some View {
        let label = "Bar chart of photos by \(input.statistic.headline.lowercased())"
        if input.split == nil {
            // 1.1.0's chart, read as Swift Charts reads it.
            content.accessibilityLabel(label)
        } else {
            content
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label + (input.split.map { ", split by \($0.split.name.lowercased())" } ?? ""))
            .accessibilityChildren {
                VStack {
                    ForEach(input.rows) { row in
                        Rectangle().accessibilityLabel(input.spoken(row)).accessibilityIdentifier("bar.\(row.key)")
                    }
                }
            }
        }
    }
}

// MARK: focal lengths

/// Focal lengths on a logarithmic millimetre axis (M7-01), so equal ratios take
/// equal widths. With all lenses: 35mm equivalents, the classic primes at their
/// true lengths, and the folded Shorter and Longer bars at the ends. With one
/// lens, as in StatsBar.dc.html: focal length as shot over that lens's range,
/// the primes converted to its scale, and the 35mm equivalent under each tick.
private struct FocalLengthsView: View {
    let input: ChartInput
    private let axis: FocalAxis
    /// Each bar with where it sits, in millimetres.
    private let points: [(row: SummaryRow, mm: Double)]

    init(input: ChartInput) {
        self.input = input
        let keys = Set(input.rows.map(\.key))
        let axis = FocalAxis(lengths: input.rows.compactMap { Double($0.key) },
                             shorter: keys.contains(SummaryRow.shorterKey), longer: keys.contains(SummaryRow.longerKey))
        self.axis = axis
        points = input.rows.compactMap { row in
            switch row.key {
            case SummaryRow.shorterKey: axis.shorterAt.map { (row, $0) }
            case SummaryRow.longerKey: axis.longerAt.map { (row, $0) }
            default: Double(row.key).map { (row, $0) }
            }
        }
    }

    /// The y axis labels' width, taken off the view's width to estimate the plot's.
    private static let valueAxisWidth: CGFloat = 48
    private static let primeRowHeight: CGFloat = 20

    private var crop: Double { input.lensPicked ? input.lensCropFactor ?? 1 : 1 }
    private var peak: Int { points.map(\.row.value).max() ?? 0 }
    /// The value axis: the next sensible step above the tallest bar, with the card's headroom.
    private var valueAxis: ValueAxis { ValueAxis(maximum: Int((Double(peak) * input.headroom).rounded(.up))) }

    /// The classic primes within the axis, as (35mm equivalent, as shot).
    private var markers: [(equivalent: Double, asShot: Double)] {
        CleanUp.primeMarkers(cropFactor: crop).filter { $0.asShot >= axis.first * 0.999 && $0.asShot <= axis.last * 1.001 }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(Double(geometry.size.width - Self.valueAxisWidth), 100)
            chart(plotWidth: width)
        }
        .accessibilityLabel(input.lensPicked ? "Bar chart of photos by focal length for one lens"
                                             : "Bar chart of photos by focal length, 35mm equivalent")
    }

    /// Bars a little narrower than the usual gap between neighbours, never under 3 points.
    private func barWidth(plotWidth: Double) -> CGFloat {
        let xs = points.map { axis.position($0.mm) * plotWidth }.sorted()
        let gaps = zip(xs, xs.dropFirst()).map { $1 - $0 }.sorted()
        guard !gaps.isEmpty else { return 10 }
        return CGFloat(min(10, max(3, gaps[gaps.count / 2] * 0.6)))
    }

    /// Each prime with the label row that keeps it clear of the label before it.
    private func primeRows(plotWidth: Double) -> [(equivalent: Double, asShot: Double, row: Int)] {
        var rowEnds: [Double] = []
        return markers.map { marker in
            let centre = axis.position(marker.asShot) * plotWidth
            let half = Double(Self.format(marker.equivalent).count) * 5 + 4
            let row = rowEnds.firstIndex { $0 <= centre - half } ?? rowEnds.count
            if row == rowEnds.count { rowEnds.append(0) }
            rowEnds[row] = centre + half
            return (marker.equivalent, marker.asShot, row)
        }
    }

    /// How far a count written over a bar moves sideways so no prime's dashed
    /// line runs through it (M17-00): away from the nearest line, just clear of it.
    private func countOffset(_ point: (row: SummaryRow, mm: Double), primes: [(equivalent: Double, asShot: Double, row: Int)],
                             plotWidth: Double) -> CGFloat {
        // The plot inside the one-lens padding at each end (see chartXScale).
        let span = max(plotWidth - 64, 1)
        let x = axis.position(point.mm) * span
        // Half the count's width in the condensed display face, and a little air.
        let clearance = Double(point.row.value.formatted().count) * 7 + 6
        guard let line = primes.map({ axis.position($0.asShot) * span }).min(by: { abs($0 - x) < abs($1 - x) }),
              abs(line - x) < clearance else { return 0 }
        return CGFloat(line > x ? line - clearance - x : line + clearance - x)
    }

    private func chart(plotWidth: Double) -> some View {
        let primes = primeRows(plotWidth: plotWidth)
        let barWidth = barWidth(plotWidth: plotWidth)
        let ticks = axis.ticks(plotWidth: plotWidth, ends: input.lensPicked ? [axis.first, axis.last] : [])
        return Chart {
            ForEach(primes, id: \.equivalent) { prime in
                RuleMark(x: .value("Focal length", prime.asShot))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
                    .foregroundStyle(Theme.panelInkSecondary)
                    .annotation(position: .top, spacing: 2 + CGFloat(prime.row) * Self.primeRowHeight) {
                        Text(Self.format(prime.equivalent)).font(Typography.display(16)).foregroundStyle(Theme.panelInkSecondary)
                            .fixedSize()
                    }
            }
            // Tallest first, so where lengths crowd a short bar is drawn over a tall one, never hidden by it.
            ForEach(points.sorted { $0.row.value > $1.row.value }, id: \.row.key) { point in
                BarMark(x: .value("Focal length", point.mm), y: .value("Photos", max(point.row.value, 0)), width: .fixed(barWidth))
                    .foregroundStyle(input.color(point.row))
                    .opacity(input.isLit(point.row.key) ? 1 : 0.3)
                    .annotation(position: .top, spacing: 4) {
                        if input.lensPicked, point.row.value * 2 >= peak {
                            Text(point.row.value.formatted()).font(Typography.display(24)).foregroundStyle(Theme.panelInk)
                                .fixedSize()
                                .offset(x: countOffset(point, primes: primes, plotWidth: plotWidth))
                        }
                    }
            }
        }
        // One lens: room at the ends for the counts written over the tallest bars.
        .chartXScale(domain: axis.lower...axis.upper, range: .plotDimension(padding: input.lensPicked ? 32 : barWidth / 2 + 2), type: .log)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisValueLabel(anchor: .top) {
                    if let mm = value.as(Double.self) {
                        VStack(spacing: 1) {
                            Text(Self.format(mm)).font(Typography.body(12)).foregroundStyle(Theme.panelInk)
                            if abs(crop - 1) > 0.05 {
                                Text("\(Self.format(mm * crop)) eq").font(Typography.body(10.5)).foregroundStyle(Theme.panelInkSecondary)
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            // The folded bars are named on a line of their own, clear of the tidy ticks,
            // and grow inwards from their bar so neither runs off the panel (M8-01).
            AxisMarks(values: axis.shorterAt.map { [$0] } ?? []) { _ in
                AxisValueLabel(anchor: .topLeading) { Self.tailLabel("Shorter") }
            }
            AxisMarks(values: axis.longerAt.map { [$0] } ?? []) { _ in
                AxisValueLabel(anchor: .topTrailing) { Self.tailLabel("Longer") }
            }
        }
        .chartYScale(domain: 0...valueAxis.upper)
        .chartYAxis {
            AxisMarks(values: valueAxis.ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridLine)
                AxisValueLabel {
                    Text((value.as(Int.self) ?? 0).formatted()).font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
                }
            }
        }
        .chartXAxisLabel(position: .bottom, alignment: .center) {
            Text(input.lensPicked ? "Focal length as shot, mm" : "35mm equivalent, mm")
                .labelText(11, weight: .regular, tracking: 0.16).foregroundStyle(Theme.panelInkSecondary)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame.map({ geometry[$0] }),
                              plot.contains(location), let mm: Double = proxy.value(atX: location.x - plot.minX), mm > 0 else {
                            input.hoveredKey.wrappedValue = nil
                            return
                        }
                        let nearest = points.min { abs(log($0.mm / mm)) < abs(log($1.mm / mm)) }
                        input.hoveredKey.wrappedValue = nearest?.row.key
                    }
            }
        }
        // Room above the plot for prime labels moved up a row.
        .padding(.top, CGFloat(primes.map(\.row).max() ?? 0) * Self.primeRowHeight)
        // Clip the sides as the window does, so a rendered screenshot shows any axis label
        // running off the chart; prime labels above the plot stay visible.
        .mask { Rectangle().padding(.vertical, -400) }
    }

    private static func tailLabel(_ text: String) -> some View {
        Text(text).font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
            .fixedSize()
            .padding(.top, 16)
    }

    /// "5.1" under 10 mm, whole millimetres above.
    static func format(_ mm: Double) -> String {
        mm < 10 && mm != mm.rounded() ? String(format: "%.1f", mm) : String(Int(mm.rounded()))
    }
}

// MARK: over time (M23-05)

/// Over time (M23-05): a grid with a row per bar of the statistic and a column per bar
/// of Years, a darker cell for more photos, under its one-line legend. Drawn from the
/// `OverTimeSummary` alone, so it draws off screen (the share card, renders) as on screen.
struct OverTimeChartKind: ChartKind {
    let style = ChartStyle.overTime
    func canDraw(_ statistic: Statistic) -> Bool { statistic.hasOverTime }
    func makeChart(_ input: ChartInput) -> AnyView {
        guard let overTime = input.overTime else { return AnyView(Color.clear) }
        return AnyView(OverTimeChart(statistic: input.statistic, summary: overTime, ramp: input.ramp, axisLabels: input.axisLabels,
                                     hoveredKey: input.hoveredKey, hoveredColumn: input.hoveredColumn, hoveredCellLine: input.hoveredCellLine))
    }
}

/// The grid and its legend. The columns that fit at this width: when there are more,
/// the oldest fold into "Earlier" (`OverTimeSummary.fitting(columns:)`), and the legend
/// names the largest cell of the grid as drawn.
struct OverTimeChart: View {
    let statistic: Statistic
    let summary: OverTimeSummary
    /// The four fills, lightest first: the accent at 25%, 50%, 75% and 100% over the panel.
    let ramp: [Color]
    /// At most about this many column names, as under Years' bars.
    var axisLabels = 14
    /// M24-02: the row (by key) and column under the pointer, and the hovered cell's numbers.
    var hoveredKey: Binding<String?> = .constant(nil)
    var hoveredColumn: Binding<String?> = .constant(nil)
    var hoveredCellLine: Binding<String?> = .constant(nil)

    /// What is not lit while something is hovered.
    static let dimmed = 0.3

    /// The panel-coloured gap between cells.
    static let gap: CGFloat = 2
    /// A column narrower than this folds the oldest into "Earlier".
    static let minimumColumn: CGFloat = 14
    /// The names column is at most this share of the chart's width (M24-00).
    static let namesShare: CGFloat = 0.4
    /// Between the row names and the grid.
    static let namesGap: CGFloat = 10
    /// The column names under the grid.
    static let labelsHeight: CGFloat = 22
    static let legendHeight: CGFloat = 16
    static let legendGap: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let names = Self.namesWidth(summary.rows.map(\.row.label), chart: geometry.size.width)
            let room = max(geometry.size.width - names - Self.namesGap, 0)
            let fitting = summary.fitting(columns: Self.columnsThatFit(room))
            VStack(alignment: .leading, spacing: Self.legendGap) {
                OverTimeLegend(summary: fitting, ramp: ramp)
                    .frame(height: Self.legendHeight, alignment: .leading)
                grid(fitting, names: names, size: CGSize(width: geometry.size.width,
                                                         height: max(geometry.size.height - Self.legendHeight - Self.legendGap, 0)))
            }
        }
    }

    /// How many columns of at least `minimumColumn` fit in `width`.
    static func columnsThatFit(_ width: CGFloat) -> Int { max(2, Int((width + gap) / minimumColumn)) }

    // MARK: row names (M24-00)

    /// The type row names are drawn in: `Typography.body(12)`, the system font at 12 points.
    static let namesFont = NSFont.systemFont(ofSize: 12)

    /// How wide `text` is drawn in the row names' type.
    static func measured(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: namesFont]).width)
    }

    /// Room kept at the names column's left edge, against rounding between the measure and the drawing.
    static let namesInset: CGFloat = 2

    /// The names column: as wide as the widest shortened name really is, up to two fifths
    /// of the chart's width.
    static func namesWidth(_ labels: [String], chart width: CGFloat) -> CGFloat {
        let widest = labels.map { measured(BarChartView.short($0)) }.max() ?? 0
        return max(0, min(widest + namesInset, (width * namesShare).rounded(.down)))
    }

    /// A row's name as drawn: shortened as bar labels are, then cut further, with "…", until
    /// it fits in `width`, so no pixel of it is drawn outside the chart.
    static func fittedName(_ label: String, within width: CGFloat) -> String {
        var name = BarChartView.short(label)
        guard measured(name) > width else { return name }
        var kept = name.hasSuffix("…") ? String(name.dropLast()) : name
        repeat {
            kept = String(kept.dropLast()).trimmingCharacters(in: .whitespaces)
            name = kept.isEmpty ? "" : kept + "…"
        } while !name.isEmpty && measured(name) > width
        return name
    }

    private func grid(_ grid: OverTimeSummary, names: CGFloat, size: CGSize) -> some View {
        // M24-00: the grid fills its panel; a cell takes whatever shape that gives.
        let columns = CGFloat(max(grid.columns.count, 1)), rows = CGFloat(max(grid.rows.count, 1))
        let column = max(size.width - names - Self.namesGap, 0) / columns
        let row = max(size.height - Self.labelsHeight, 0) / rows
        let left = names + Self.namesGap
        let labels = labelledColumns(grid, column: column)
        let drawnNames = grid.rows.map { Self.fittedName($0.row.label, within: names - Self.namesInset) }
        // M24-02: a hovered cell lights its row and its column; a list row its row; a column
        // name its column. The rest dims.
        // M28-02: a list row the grid folds lights the grid's "Smaller items".
        let litRow = hoveredKey.wrappedValue.flatMap { key in
            grid.rows.firstIndex { $0.row.key == key } ?? grid.rows.firstIndex { $0.row.isOther && key != SummaryRow.otherKey }
        }
        let litColumn = hoveredColumn.wrappedValue.flatMap { key in grid.columns.firstIndex { $0.key == key } }
        let anyLit = litRow != nil || litColumn != nil
        let lit = { (r: Int, c: Int?) in !anyLit || r == litRow || (c != nil && c == litColumn) }
        return Canvas { context, _ in
            for (r, line) in grid.rows.enumerated() {
                let y = CGFloat(r) * row
                context.opacity = lit(r, nil) ? 1 : Self.dimmed
                context.draw(Text(drawnNames[r]).font(Typography.body(12)).foregroundStyle(Theme.panelInk),
                             at: CGPoint(x: names, y: y + (row - Self.gap) / 2), anchor: .trailing)
                for (c, level) in line.levels.enumerated() {
                    context.opacity = lit(r, c) ? 1 : Self.dimmed
                    let cell = CGRect(x: left + CGFloat(c) * column, y: y, width: column - Self.gap, height: row - Self.gap)
                    if level > 0 {
                        context.fill(Path(cell), with: .color(ramp[min(level, ramp.count) - 1]))
                    } else {
                        // An empty cell: the panel, with a small dot, so the grid's shape shows.
                        let dot = min(3, cell.width / 3, cell.height / 3)
                        context.fill(Path(ellipseIn: CGRect(x: cell.midX - dot / 2, y: cell.midY - dot / 2, width: dot, height: dot)),
                                     with: .color(Theme.gridLine))
                    }
                }
            }
            context.opacity = 1
            let bottom = rows * row + 4
            for c in labels {
                context.draw(Text(grid.columns[c].label).font(Typography.body(12))
                                .foregroundStyle(c == litColumn ? Theme.panelInk : Theme.panelInkSecondary),
                             at: CGPoint(x: left + CGFloat(c) * column + (column - Self.gap) / 2, y: bottom), anchor: .top)
            }
        }
        .frame(width: size.width, height: rows * row + Self.labelsHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover(at: point, grid, left: left, column: column, row: row)
            case .ended: setHover(row: nil, column: nil, line: nil)
            }
        }
        // VoiceOver: each row an element with its count, span and busiest column, its cells inside.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Over time chart of photos by \(statistic.headline.lowercased()), "
                            + "\(grid.rows.count) rows, \(grid.columns.count) \(grid.byMonth ? "months" : "years")")
        .accessibilityIdentifier("statistics.overTime")
        .accessibilityChildren { accessibilityRows(grid, left: left, column: column, row: row) }
    }

    /// What is under the pointer: a cell, a row's name, or a column's name.
    private func hover(at point: CGPoint, _ grid: OverTimeSummary, left: CGFloat, column: CGFloat, row: CGFloat) {
        guard !grid.rows.isEmpty, !grid.columns.isEmpty, row > 0, column > 0 else { return }
        let height = CGFloat(grid.rows.count) * row
        let c = point.x >= left ? min(Int((point.x - left) / column), grid.columns.count - 1) : nil
        if point.y < height {
            let line = grid.rows[min(Int(point.y / row), grid.rows.count - 1)]
            if let c {
                setHover(row: line.row.key, column: grid.columns[c].key, line: grid.cellLine(row: line, column: c))
            } else {
                setHover(row: line.row.key, column: nil, line: nil)
            }
        } else if let c {
            setHover(row: nil, column: grid.columns[c].key, line: nil)
        } else {
            setHover(row: nil, column: nil, line: nil)
        }
    }

    private func setHover(row: String?, column: String?, line: String?) {
        if hoveredKey.wrappedValue != row { hoveredKey.wrappedValue = row }
        if hoveredColumn.wrappedValue != column { hoveredColumn.wrappedValue = column }
        if hoveredCellLine.wrappedValue != line { hoveredCellLine.wrappedValue = line }
    }

    /// The grid for VoiceOver, laid out as drawn: a row reads "X-T3, 650 photos, 2019 to 2025,
    /// most in 2022", and its cells can be stepped through: "2022, 240 photos".
    private func accessibilityRows(_ grid: OverTimeSummary, left: CGFloat, column: CGFloat, row: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(grid.rows.enumerated()), id: \.offset) { r, line in
                HStack(spacing: 0) {
                    Color.clear.frame(width: left, height: row)
                    ForEach(grid.columns.indices, id: \.self) { c in
                        Color.clear.frame(width: column, height: row)
                            .accessibilityElement()
                            .accessibilityLabel(grid.spokenCell(row: line, column: c))
                            .accessibilityIdentifier("overTime.cell.\(r).\(c)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Self.spokenRow(line, in: grid))
                .accessibilityIdentifier("overTime.row.\(r)")
            }
        }
    }

    /// "X-T3, 650 photos, 2019 to 2025, most in 2022".
    static func spokenRow(_ line: OverTimeSummary.Row, in grid: OverTimeSummary) -> String {
        let count = line.row.value == 1 ? "1 photo" : "\(line.row.value.formatted()) photos"
        return [line.row.label, count, grid.spanLine(for: line)?.spoken].compactMap { $0 }.joined(separator: ", ")
    }

    /// The columns whose names are written: with many, only every n-th, as under Years'
    /// bars, and never so close that two names touch.
    private func labelledColumns(_ grid: OverTimeSummary, column: CGFloat) -> [Int] {
        let count = grid.columns.count
        let widest = CGFloat(grid.columns.map(\.label.count).max() ?? 0) * 6.6 + 8
        let step = max(1, Int((Double(count) / Double(axisLabels)).rounded(.up)), Int((widest / max(column, 1)).rounded(.up)))
        return (0..<count).filter { $0.isMultiple(of: step) }
    }
}

/// The grid's legend, one line: "FEWER", the four fills, "MORE", then the largest cell
/// in words ("MOST: 1,204 IN 2022").
struct OverTimeLegend: View {
    let summary: OverTimeSummary
    let ramp: [Color]
    var fontSize: CGFloat = 11

    var body: some View {
        HStack(spacing: 6) {
            Text("Fewer")
            ForEach(Array(ramp.enumerated()), id: \.offset) { _, fill in
                Rectangle().fill(fill).frame(width: 12, height: 10)
            }
            Text("More")
            if let most = summary.mostLine {
                Text(most).padding(.leading, 12)
            }
        }
        .labelText(fontSize, weight: .regular, tracking: 0.08)
        .lineLimit(1)
        .foregroundStyle(Theme.panelInk)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("statistics.overTimeLegend")
    }

}

#if DEBUG
/// M34-00b: where the upright chart and its axis labels are drawn, in window coordinates, for the
/// width checks: no label may reach past the chart's edges.
@MainActor
enum AxisLabelFit {
    static var chart: CGRect = .zero
    static var labels: [String: CGRect] = [:]

    /// Each label centred on its bar's position in the chart's scale, as `AxisValueLabel` draws it,
    /// in window coordinates; the chart's own frame beside them.
    static func record(proxy: ChartProxy, geometry: GeometryProxy, keys: [String], label: (String) -> String) {
        guard let plot = proxy.plotFrame else { return }
        let origin = geometry.frame(in: .global).origin
        let plotFrame = geometry[plot]
        chart = geometry.frame(in: .global)
        var found: [String: CGRect] = [:]
        for key in keys {
            guard let x = proxy.position(forX: key) else { continue }
            let width = ChartKinds.labelWidth(label(key))
            let centre = origin.x + plotFrame.minX + x
            found[key] = CGRect(x: centre - width / 2, y: chart.midY, width: width, height: 1)
        }
        labels = found
    }
}
#endif

extension ChartKinds {
    /// M34-00b: an upright chart's axis label's width, in the type it is drawn in.
    static func labelWidth(_ label: String) -> CGFloat {
        (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
    }
}
