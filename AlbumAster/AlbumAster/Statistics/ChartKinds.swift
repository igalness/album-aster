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

    /// Whether `key` is lit by the current hover (everything is lit with no hover).
    func isLit(_ key: String) -> Bool {
        guard let hovered = hoveredKey.wrappedValue else { return true }
        if hovered == key { return true }
        // Hovering the list's "Smaller items" lights everything folded into it.
        return hovered == SummaryRow.otherKey && !listKeys.contains(key)
    }

    func color(_ row: SummaryRow) -> Color { colors[row.key] ?? Theme.panelInk }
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
    static let registered: [any ChartKind] = [PieChartKind(), BarChartKind()]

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
        if input.statistic.dimension.id == Dimension.focalLength.id, input.lensPicked {
            return AnyView(LensFocalLengthsView(input: input))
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
                                return
                            }
                            let local = CGPoint(x: point.x - plot.minX, y: point.y - plot.minY)
                            let key: String? = horizontal ? proxy.value(atY: local.y) : proxy.value(atX: local.x)
                            input.hoveredKey.wrappedValue = key
                        }
                }
            }
            .accessibilityLabel("Bar chart of photos by \(input.statistic.headline.lowercased())")
    }

    @ViewBuilder private var chart: some View {
        if horizontal {
            Chart(input.rows) { row in
                BarMark(x: .value("Photos", row.value), y: .value(input.statistic.headline, row.key), height: .ratio(0.72))
                    .foregroundStyle(input.color(row))
                    .opacity(input.isLit(row.key) ? 1 : 0.3)
            }
            .chartYScale(domain: keys)
            .chartYAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        Text(value.as(String.self).flatMap { labels[$0] } ?? "")
                            .font(Typography.body(12)).foregroundStyle(Theme.panelInk)
                    }
                }
            }
            .chartXScale(domain: 0...axis.upper)
            .chartXAxis { valueAxis }
        } else {
            Chart {
                ForEach(input.rows) { row in
                    BarMark(x: .value(input.statistic.headline, row.key), y: .value("Photos", row.value), width: .ratio(0.72))
                        .foregroundStyle(input.color(row))
                        .opacity(input.isLit(row.key) ? 1 : 0.3)
                }
                // All lenses: the classic primes on the 35mm-equivalent scale. A label
                // that would touch its neighbour moves up a row.
                ForEach(primeLabels, id: \.key) { prime in
                    RuleMark(x: .value(input.statistic.headline, prime.key))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
                        .foregroundStyle(Theme.panelInkSecondary)
                        .annotation(position: .top, spacing: 2 + CGFloat(prime.row) * Self.primeRowHeight) {
                            Text(prime.key).font(Typography.display(16)).foregroundStyle(Theme.panelInkSecondary)
                                .fixedSize()
                        }
                }
            }
            .chartXScale(domain: keys)
            .chartXAxisLabel(position: .bottom, alignment: .center) {
                if isFocalLengths {
                    Text("35mm equivalent, mm").labelText(11, weight: .regular, tracking: 0.16).foregroundStyle(Theme.panelInkSecondary)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 }
            // Room above the plot for prime labels moved up a row.
            .padding(.top, CGFloat(primeLabels.map(\.row).max() ?? 0) * Self.primeRowHeight)
            .chartXAxis {
                AxisMarks(values: thinnedKeys) { value in
                    AxisValueLabel {
                        Text(value.as(String.self).flatMap { labels[$0] }.map(shortLabel) ?? "")
                            .font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
                            .fixedSize()
                    }
                }
            }
            .chartYScale(domain: 0...axis.upper)
            .chartYAxis { valueAxis }
        }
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

    private var isFocalLengths: Bool { input.statistic.dimension.id == Dimension.focalLength.id }

    /// The chart's width, for spacing the prime labels; a fair guess until measured.
    @State private var plotWidth: CGFloat = 640
    static let primeRowHeight: CGFloat = 20

    /// The classic primes that have a bar, each with the label row that keeps
    /// it clear of the label before it.
    private var primeLabels: [(key: String, row: Int)] {
        guard isFocalLengths, !keys.isEmpty else { return [] }
        let index = Dictionary(keys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let slot = max(plotWidth - 48, 100) / CGFloat(keys.count)
        var rowEnds: [CGFloat] = []
        return CleanUp.classicPrimes.map { CleanUp.focalLengthKey($0) }.compactMap { key in
            guard let position = index[key] else { return nil }
            let centre = (CGFloat(position) + 0.5) * slot
            let half = CGFloat(key.count) * 5 + 4
            let row = rowEnds.firstIndex { $0 <= centre - half } ?? rowEnds.count
            if row == rowEnds.count { rowEnds.append(0) }
            rowEnds[row] = centre + half
            return (key, row)
        }
    }

    /// With many bars, label only every n-th one so labels never collide.
    private var thinnedKeys: [String] {
        let step = max(1, Int((Double(keys.count) / 14).rounded(.up)))
        return keys.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
    }

    /// "24 mm" reads as "24" under a focal-length bar; the axis title gives the unit.
    private func shortLabel(_ label: String) -> String {
        switch input.statistic.dimension.id {
        case Dimension.focalLength.id, Dimension.focalLength35.id:
            return label.replacingOccurrences(of: " mm", with: "")
        case Dimension.focalRange.id:
            return label.replacingOccurrences(of: "Under ", with: "<").replacingOccurrences(of: " mm and over", with: "+")
                .replacingOccurrences(of: " mm", with: "")
        default:
            return label
        }
    }
}

// MARK: one lens's focal lengths

/// Focal lengths of one lens on a true millimetre scale, as in StatsBar.dc.html:
/// bars placed by focal length as shot, the classic primes converted to this
/// lens's scale, and the 35mm equivalent under each tick when it differs.
private struct LensFocalLengthsView: View {
    let input: ChartInput

    private var crop: Double { input.lensCropFactor ?? 1 }
    private var points: [(row: SummaryRow, mm: Double)] { input.rows.compactMap { row in Double(row.key).map { (row, $0) } } }
    private var range: ClosedRange<Double> {
        let values = points.map(\.mm)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = max(1, (high - low) * 0.04)
        return (low - pad)...(high + pad)
    }
    private var markers: [(equivalent: Double, asShot: Double)] {
        CleanUp.primeMarkers(cropFactor: crop).filter { range.contains($0.asShot) }
    }
    private var peak: Int { points.map(\.row.value).max() ?? 0 }
    private var barWidth: CGFloat { points.count > 60 ? 4 : 10 }

    var body: some View {
        Chart {
            ForEach(markers, id: \.equivalent) { marker in
                RuleMark(x: .value("Focal length", marker.asShot))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
                    .foregroundStyle(Theme.panelInkSecondary)
                    .annotation(position: .top, spacing: 4) {
                        Text(Self.format(marker.equivalent)).font(Typography.display(18)).foregroundStyle(Theme.panelInkSecondary)
                    }
            }
            ForEach(points, id: \.row.key) { point in
                BarMark(x: .value("Focal length", point.mm), y: .value("Photos", max(point.row.value, 0)), width: .fixed(barWidth))
                    .foregroundStyle(input.color(point.row))
                    .opacity(input.isLit(point.row.key) ? 1 : 0.3)
                    .annotation(position: .top, spacing: 4) {
                        if point.row.value * 2 >= peak {
                            Text(point.row.value.formatted()).font(Typography.display(24)).foregroundStyle(Theme.panelInk)
                        }
                    }
            }
        }
        .chartXScale(domain: range)
        .chartXAxis {
            AxisMarks(values: tickValues) { value in
                AxisTick().foregroundStyle(Theme.panelInkSecondary)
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
        }
        .chartYScale(domain: 0...ValueAxis(maximum: peak).upper)
        .chartYAxis {
            AxisMarks(values: ValueAxis(maximum: peak).ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridLine)
                AxisValueLabel {
                    Text((value.as(Int.self) ?? 0).formatted()).font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
                }
            }
        }
        .chartXAxisLabel(position: .bottom, alignment: .center) {
            Text("Focal length as shot, mm").labelText(11, weight: .regular, tracking: 0.16).foregroundStyle(Theme.panelInkSecondary)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame.map({ geometry[$0] }),
                              plot.contains(location), let mm: Double = proxy.value(atX: location.x - plot.minX) else {
                            input.hoveredKey.wrappedValue = nil
                            return
                        }
                        let nearest = points.min { abs($0.mm - mm) < abs($1.mm - mm) }
                        input.hoveredKey.wrappedValue = nearest?.row.key
                    }
            }
        }
        .accessibilityLabel("Bar chart of photos by focal length for one lens")
    }

    /// The lens's shortest and longest focal lengths, the primes in range, and the busiest lengths.
    private var tickValues: [Double] {
        let values = points.map(\.mm)
        guard let low = values.min(), let high = values.max() else { return [] }
        var ticks = [low, high] + markers.map(\.asShot)
        ticks += points.sorted { $0.row.value > $1.row.value }.prefix(3).map(\.mm)
        // Drop ticks that would sit on top of each other.
        let minGap = (high - low) / 14
        var kept: [Double] = []
        for tick in Set(ticks).sorted() {
            if let last = kept.last, tick - last < minGap {
                // The longest focal length always keeps its tick.
                if tick == high && kept.count > 1 { kept[kept.count - 1] = tick }
                continue
            }
            kept.append(tick)
        }
        return kept
    }

    static func format(_ mm: Double) -> String {
        mm < 10 ? String(format: "%.1f", mm) : String(Int(mm.rounded()))
    }
}
