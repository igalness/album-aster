import AppKit
import AsterCore
import SwiftUI

// M36-04: a page's small charts. Each is laid out by arithmetic (`PageChartLayout`: bars, labels
// and grid lines in points, no label over another or past the edge) and drawn on a canvas, so the
// four cost little to make, draw off screen as on, and can be drawn at another size with another
// set of type (`PageChartMetrics`): the lens card's (M37-04).

/// The type and room of a small chart: the screen's by default.
struct PageChartMetrics: Hashable {
    /// The title line, and the labels in the chart.
    var title: CGFloat = 12
    var label: CGFloat = 12
    /// Between the title and the chart.
    var titleGap: CGFloat = 8
    /// The widest an upright bar is, and the thickest a camera's.
    var widestBar: CGFloat = 44
    var thickestBar: CGFloat = 18
    /// The least room between two labels.
    var labelGap: CGFloat = 8

    static let screen = PageChartMetrics()
    /// The lens card's: larger type, as the other cards', to be read in a feed.
    static let card = PageChartMetrics(title: 13, label: 14, titleGap: 9, widestBar: 46, thickestBar: 20)

    /// A line of labels' height.
    var lineHeight: CGFloat { (label * 1.25).rounded(.up) }

    /// How wide `text` is drawn as a label.
    func width(_ text: String, bold: Bool = false) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: label, weight: bold ? .semibold : .regular)]).width.rounded(.up)
    }

    /// `text` cut in its middle until it is at most `width` wide, so its start and end show.
    func fitted(_ text: String, within width: CGFloat) -> String {
        guard self.width(text) > width else { return text }
        var kept = text.count - 1
        while kept > 1 {
            let tail = kept / 2, cut = text.prefix(kept - tail).trimmingCharacters(in: .whitespaces) + "…" + text.suffix(tail).trimmingCharacters(in: .whitespaces)
            if self.width(cut) <= width { return cut }
            kept -= 1
        }
        return "…"
    }
}

/// Where everything of one small chart goes, in a space of `size`.
struct PageChartLayout: Hashable {
    enum Fill: Hashable { case plain, maximum, others }
    enum Ink: Hashable { case plain, secondary }

    struct Bar: Hashable {
        let key: String
        let rect: CGRect
        let fill: Fill
    }

    struct Label: Hashable {
        let text: String
        let rect: CGRect
        var ink: Ink = .secondary
        var bold = false
    }

    let size: CGSize
    var bars: [Bar] = []
    var labels: [Label] = []
    /// The value axis's lines, by height, over `plot`'s width.
    var lines: [CGFloat] = []
    /// Short marks under the plot, by x: Apertures marks every third and names whole stops.
    var ticks: [CGFloat] = []
    var plot: CGRect = .zero

    @MainActor init(_ chart: PageChart, of item: ItemPage, in size: CGSize, metrics: PageChartMetrics = .screen) {
        self.size = size
        let count = chart.count(item)
        guard count.largest != nil, size.width > 0, size.height > 0 else { return }
        switch chart {
        case .companions:
            ranked(count.rows, metrics)
        case .timeline:
            let slots = columns(count.rows, metrics)
            // Every n-th name, the fewest skipped with none over another.
            var step = 1
            while step < count.rows.count {
                let shown = stride(from: 0, to: count.rows.count, by: step).map { axisLabel(count.rows[$0].label, at: slots[$0], metrics) }
                if zip(shown, shown.dropFirst()).allSatisfy({ $0.rect.maxX + metrics.labelGap <= $1.rect.minX }) { break }
                step += 1
            }
            labels += stride(from: 0, to: count.rows.count, by: step).map { axisLabel(count.rows[$0].label, at: slots[$0], metrics) }
        case .apertures:
            let slots = columns(count.rows, metrics, maximum: item.maximumKey)
            ticks = slots
            // The lens's maximum is always named, then whole stops where they have room; a lens
            // shot at no whole stop has its first and last bars named.
            let whole = count.rows.indices.filter { ApertureScale.wholeStops.contains(count.rows[$0].key) }
            let ends = [count.rows.startIndex, count.rows.endIndex - 1]
            let maximum = count.rows.firstIndex { $0.key == item.maximumKey }
            name([maximum].compactMap { $0 }, count.rows, slots, metrics, ink: .plain, bold: true)
            name(whole + ends, count.rows, slots, metrics)
        case .focalLengths:
            focal(count.rows, metrics)
        }
    }

    // MARK: upright bars

    /// The plot with its value axis: lines, and their numbers down the right side.
    @MainActor private mutating func valueAxis(_ rows: [SummaryRow], _ metrics: PageChartMetrics) -> ValueAxis {
        let axis = ValueAxis(maximum: rows.map(\.value).max() ?? 0)
        let numbers = axis.ticks.map { $0.formatted() }
        let room = (numbers.map { metrics.width($0) }.max() ?? 0) + 6
        let half = metrics.lineHeight / 2
        plot = CGRect(x: 0, y: half, width: max(size.width - room, 1), height: max(size.height - half - metrics.lineHeight - 6, 1))
        // Every line, or every second where the numbers would touch.
        let step = plot.height / CGFloat(max(axis.ticks.count - 1, 1)) < metrics.lineHeight + 2 ? 2 : 1
        for (index, tick) in axis.ticks.enumerated() where index.isMultiple(of: step) {
            let y = plot.maxY - plot.height * CGFloat(tick) / CGFloat(max(axis.upper, 1))
            lines.append(y)
            let width = metrics.width(numbers[index])
            labels.append(Label(text: numbers[index], rect: CGRect(x: size.width - width, y: y - half, width: width, height: metrics.lineHeight)))
        }
        return axis
    }

    private func bar(_ row: SummaryRow, centre: CGFloat, width: CGFloat, axis: ValueAxis, fill: Fill = .plain) -> Bar {
        // A photo is never nothing: at least a point high.
        let height = row.value > 0 ? max(plot.height * CGFloat(row.value) / CGFloat(max(axis.upper, 1)), 1) : 0
        return Bar(key: row.key, rect: CGRect(x: centre - width / 2, y: plot.maxY - height, width: width, height: height), fill: fill)
    }

    /// A bar a row, in equal slots; the middle of each.
    @MainActor private mutating func columns(_ rows: [SummaryRow], _ metrics: PageChartMetrics, maximum: String? = nil) -> [CGFloat] {
        let axis = valueAxis(rows, metrics)
        let slot = plot.width / CGFloat(max(rows.count, 1))
        let centres = rows.indices.map { plot.minX + (CGFloat($0) + 0.5) * slot }
        let width = min(slot * 0.72, metrics.widestBar)
        bars = zip(rows, centres).map { bar($0, centre: $1, width: width, axis: axis, fill: $0.key == maximum ? .maximum : .plain) }
        return centres
    }

    /// A name under the plot, centred on `x`, moved in from the chart's edges where it would pass them.
    @MainActor private func axisLabel(_ text: String, at x: CGFloat, _ metrics: PageChartMetrics, ink: Ink = .secondary, bold: Bool = false) -> Label {
        let width = metrics.width(text, bold: bold)
        let left = min(max(x - width / 2, 0), max(size.width - width, 0))
        return Label(text: text, rect: CGRect(x: left, y: size.height - metrics.lineHeight, width: width, height: metrics.lineHeight), ink: ink, bold: bold)
    }

    /// Names the rows at `indices`, in that order, each only where it clears every name before it.
    @MainActor private mutating func name(_ indices: [Int], _ rows: [SummaryRow], _ centres: [CGFloat], _ metrics: PageChartMetrics,
                                          ink: Ink = .secondary, bold: Bool = false) {
        for index in indices { place(axisLabel(Self.short(rows[index].label), at: centres[index], metrics, ink: ink, bold: bold), metrics) }
    }

    @MainActor private mutating func place(_ label: Label, _ metrics: PageChartMetrics) {
        let taken = label.rect.insetBy(dx: -metrics.labelGap, dy: 0)
        if !labels.contains(where: { $0.rect.minY >= plot.maxY && $0.rect.intersects(taken) }) { labels.append(label) }
    }

    /// The ends of the aperture scale, as the big chart shortens them.
    static func short(_ label: String) -> String {
        label.replacingOccurrences(of: "f/1 and wider", with: "≤ f/1").replacingOccurrences(of: "f/32 and narrower", with: "≥ f/32")
    }

    /// Focal lengths, at their true places on the big chart's logarithmic axis.
    @MainActor private mutating func focal(_ rows: [SummaryRow], _ metrics: PageChartMetrics) {
        let points = rows.compactMap { row in Double(row.key).map { (row: row, mm: $0) } }
        guard !points.isEmpty else { return }
        let value = valueAxis(rows, metrics), axis = FocalAxis(lengths: points.map(\.mm))
        // Room at the ends for half a name.
        let inset = min(metrics.width("000") / 2 + 4, plot.width / 4), span = plot.width - 2 * inset
        func x(_ mm: Double) -> CGFloat { plot.minX + inset + CGFloat(axis.position(mm)) * span }
        // Bars a little narrower than the usual gap between neighbours, as in the big chart.
        let xs = points.map { x($0.mm) }.sorted(), gaps = zip(xs, xs.dropFirst()).map { $1 - $0 }.sorted()
        let width = gaps.isEmpty ? metrics.label * 2 : min(metrics.label, max(3, gaps[gaps.count / 2] * 0.6))
        // Tallest first: where lengths crowd, a short bar is drawn over a tall one.
        bars = points.sorted { $0.row.value > $1.row.value }.map { bar($0.row, centre: x($0.mm), width: width, axis: value) }
        // The bars themselves are named, where the names have room: the ends of the range, then the
        // most used. (The big chart names round lengths; so few of them beside so few bars would
        // read as the bars' own.)
        for mm in [axis.first, axis.last] + points.sorted(by: { $0.row.value > $1.row.value }).map(\.mm) {
            place(axisLabel(Self.millimetres(mm), at: x(mm), metrics), metrics)
        }
    }

    /// "5.1" under 10 mm, whole millimetres above, as the big chart.
    static func millimetres(_ mm: Double) -> String {
        mm < 10 && mm != mm.rounded() ? String(format: "%.1f", mm) : String(Int(mm.rounded()))
    }

    // MARK: ranked bars

    /// The most of the chart's width its names take before one is cut (M37-00c).
    static let namesShare: CGFloat = 0.45

    /// A line a row: its name, its bar and its count.
    @MainActor private mutating func ranked(_ rows: [SummaryRow], _ metrics: PageChartMetrics) {
        let row = min(size.height / CGFloat(rows.count), metrics.thickestBar * 2)
        let numbers = rows.map { $0.value.formatted() }
        let numbersWidth = numbers.map { metrics.width($0, bold: true) }.max() ?? 0
        let names = rows.map { metrics.fitted($0.label, within: (size.width * Self.namesShare).rounded(.down)) }
        let namesWidth = names.map { metrics.width($0) }.max() ?? 0
        let left = namesWidth + 10
        plot = CGRect(x: left, y: 0, width: max(size.width - left - numbersWidth - 8, 1), height: row * CGFloat(rows.count))
        let peak = CGFloat(max(rows.map(\.value).max() ?? 1, 1)), thick = min(row * 0.62, metrics.thickestBar)
        for (index, item) in rows.enumerated() {
            let middle = (CGFloat(index) + 0.5) * row, long = max(plot.width * CGFloat(item.value) / peak, 1)
            let top = middle - metrics.lineHeight / 2, width = metrics.width(names[index])
            bars.append(Bar(key: item.key, rect: CGRect(x: left, y: middle - thick / 2, width: long, height: thick), fill: item.isOther ? .others : .plain))
            labels.append(Label(text: names[index], rect: CGRect(x: namesWidth - width, y: top, width: width, height: metrics.lineHeight), ink: item.isOther ? .secondary : .plain))
            labels.append(Label(text: numbers[index], rect: CGRect(x: left + long + 8, y: top, width: metrics.width(numbers[index], bold: true), height: metrics.lineHeight),
                                ink: .plain, bold: true))
        }
    }
}

/// One small chart: its title, its largest value named, and its bars; or one line saying why
/// there is nothing to draw, in the chart's place.
struct PageChartView: View {
    let chart: PageChart
    let item: ItemPage
    var metrics = PageChartMetrics.screen
    @Environment(\.accentColors) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.titleGap) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(chart.title(item)).labelText(metrics.title, tracking: 0.12).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                // A long camera's name is cut in its middle; every other fits.
                if let largest = chart.largest(item) {
                    Text(PageChartLayout.short(largest)).labelText(metrics.title, weight: .regular, tracking: 0.08)
                        .foregroundStyle(Theme.panelInkSecondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let nothing = chart.nothing(item) {
                Text(nothing).font(Typography.body(metrics.label + 1)).foregroundStyle(Theme.panelInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Canvas { context, size in draw(PageChartLayout(chart, of: item, in: size, metrics: metrics), in: &context) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #if DEBUG
                    .onGeometryChange(for: CGSize.self, of: { $0.size }) { LensPageFit.charts[chart] = $0 }
                    #endif
            }
        }
        .foregroundStyle(Theme.panelInk)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chart.spoken(item))
        .accessibilityIdentifier("lensPage.\(chart.id)")
    }

    private func draw(_ layout: PageChartLayout, in context: inout GraphicsContext) {
        for y in layout.lines {
            context.fill(Path(CGRect(x: layout.plot.minX, y: y - 0.5, width: layout.plot.width, height: 1)), with: .color(Theme.gridLine))
        }
        for bar in layout.bars where bar.rect.height > 0 {
            let color = switch bar.fill {
            case .plain: Theme.panelInk
            case .maximum: accent.accent
            case .others: Theme.dashedBorder
            }
            context.fill(Path(bar.rect), with: .color(color))
        }
        for x in layout.ticks {
            context.fill(Path(CGRect(x: x - 0.5, y: layout.plot.maxY, width: 1, height: 4)), with: .color(Theme.panelInkSecondary))
        }
        for label in layout.labels {
            context.draw(Text(label.text).font(Typography.body(metrics.label, weight: label.bold ? .semibold : .regular))
                            .foregroundStyle(label.ink == .plain ? Theme.panelInk : Theme.panelInkSecondary),
                         at: CGPoint(x: label.rect.midX, y: label.rect.midY), anchor: .center)
        }
    }
}

#if DEBUG
/// The lens page as it was last laid out, for the fit check: each chart's size, and the frames
/// of the page's parts in the window.
@MainActor
enum LensPageFit {
    static var charts: [PageChart: CGSize] = [:]
    static var frames: [String: CGRect] = [:]
    static func reset() { charts = [:]; frames = [:] }
}

extension View {
    /// Notes where this part of the page is drawn.
    func lensPageFrame(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { LensPageFit.frames[name] = $0 }
    }
}
#else
extension View {
    func lensPageFrame(_ name: String) -> some View { self }
}
#endif
