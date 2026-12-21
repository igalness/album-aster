import Foundation

/// What the share image of one statistic says (M16-02), worked out from the
/// summary the statistics screen draws, so every number on the card is the
/// screen's number. The app draws it; this is only its content.
///
/// Never on the card: the source's name or path (the card is never given
/// them), any photo, the unknown and undated counts, scan progress and notes.
public struct ShareCard: Sendable, Hashable {
    /// Rows of the list on the card before the rest fold into "Smaller items".
    public static let rowLimit = 6

    /// Where the card's chart panel sits (M17-00, chosen per statistic in M19-02).
    public enum Layout: Sendable, Hashable {
        /// The headline across the top, the list and the panel side by side under it.
        case standard
        /// The panel runs the card's full height on the right; the headline and the
        /// list share the left. A timeline's bars get about half again the height.
        case tallPanel

        /// The one place a card's layout is chosen: the timelines (Years, and Years
        /// by month), every Over time chart (M24-04) and Apertures (M32-05) take the tall
        /// panel, every other chart the standard layout.
        public init(for statistic: Statistic, style: ChartStyle = .bar) {
            self = statistic.fillsYearGaps || style == .overTime || statistic.dimension.isAperture || statistic.dimension.isStopsDown
                ? .tallPanel : .standard
        }
    }

    /// The statistic's headline as on screen, under "Photos by": "Camera", or "Month" for Years by month.
    public let headline: String
    /// The photo count and the time covered: "4,212 photos · MAR 2019 – AUG 2021",
    /// with "Sample library" first for the invented sample. The count is the
    /// chart's total, what the shares are of (M17-00): a card is read with no
    /// screen around it, so every number on it must agree.
    public let context: String
    /// Focal lengths with one lens picked: that lens.
    public let lens: String?
    /// Up to `rowLimit` rows of the list, then "Smaller items" for the rest;
    /// on a timeline (Years, Years by month) the `rowLimit` largest and no fold.
    public let rows: [SummaryRow]
    /// The chart's bars or slices, exactly as on screen.
    public let chartRows: [SummaryRow]
    /// Photos in the chart: the pie's centre and what the shares are of.
    public let total: Int
    /// The card's layout, from the statistic (M19-02).
    public let layout: Layout
    /// The list rows folded into the card's own "Smaller items" (M20-06), for its strip
    /// and "mostly" line; none when the card folds nothing.
    public let foldedKeys: [String]

    /// - Parameters:
    ///   - statistic: the statistic as drawn (Years by month for a short range).
    ///   - summary: the screen's summary of it.
    ///   - span: the months covered, from `span(of:in:)`; `nil` when nothing is dated.
    ///   - isRange: a range is set, so the span reads as months rather than years.
    ///   - isPartial: a first scan is still filling the numbers in.
    ///   - split: the split on, named last in the context line: "SPLIT BY LENS" (M20-06).
    ///   - style: the kind drawn; Over time is named last in the context line, "OVER TIME",
    ///     and takes the tall panel (M24-04).
    public init(statistic: Statistic, summary: StatisticSummary, span: ClosedRange<Month>?,
                isRange: Bool, isSample: Bool, isPartial: Bool = false, lens: String? = nil, split: Split? = nil,
                style: ChartStyle = .bar) {
        headline = statistic.headline
        var parts: [String] = []
        if isSample { parts.append("Sample library") }
        let count = summary.total
        parts.append("\(count.formatted()) \(count == 1 ? "photo" : "photos")\(isPartial ? " so far" : "")")
        if let span { parts.append(Self.timeText(span, months: isRange)) }
        if let split { parts.append("Split by \(split.name)") }
        if style == .overTime { parts.append("Over time") }
        context = parts.joined(separator: " · ")
        self.lens = lens
        // M28-01: from the list as 1.3.0 folds it: a card folds its own list by its own rule.
        // M33-00d: Apertures in thirds lists whole stops on the card, so six rows cover nearly
        // every photo; its chart stays in thirds, and so does the screen's list.
        // M33-03: Stops down in thirds the same.
        let inThirds = (statistic.dimension.isAperture && !statistic.dimension.isApertureByStop)
            || (statistic.dimension.isStopsDown && !statistic.dimension.isStopsDownByStop)
        let list = inThirds && style != .overTime ? Self.wholeStopRows(summary, stopsDown: statistic.dimension.isStopsDown) : summary.cardListRows
        rows = statistic.fillsYearGaps ? Self.largest(of: list) : Self.rows(from: list, total: summary.total)
        foldedKeys = !statistic.fillsYearGaps && list.count > Self.rowLimit + 1 ? list.dropFirst(Self.rowLimit).map(\.key) : []
        chartRows = summary.chartRows
        total = summary.total
        layout = Layout(for: statistic, style: style)
    }

    /// The key of a whole stop's row on an Apertures card: apart from the thirds' keys, which the
    /// chart's bars use ("stop:2" is f/2 as a whole stop; "2" is the bar of f/2 exactly).
    public static func wholeStopRowKey(_ stop: String) -> String { "stop:" + stop }

    /// M33-06: the whole-stop row a chart bar in thirds belongs to, on a card that lists whole
    /// stops (`wholeStopRowKey`), so the chart lights the bars of the list's first row.
    public static func wholeStopRowKey(ofChartKey key: String, stopsDown: Bool) -> String {
        wholeStopRowKey(stopsDown ? StopsDown.wholeStopKey(ofThirdKey: key) : ApertureScale.wholeStopKey(ofThirdKey: key))
    }

    /// M33-00d: an Apertures summary in thirds as whole stops, largest first (f-stop order for
    /// equals), each with its share of the total; whole stops with no photo left out.
    static func wholeStopRows(_ summary: StatisticSummary, stopsDown: Bool = false) -> [SummaryRow] {
        var values: [String: Int] = [:]
        for row in summary.chartRows where !row.isOther {
            let key = stopsDown ? StopsDown.wholeStopKey(ofThirdKey: row.key) : ApertureScale.wholeStopKey(ofThirdKey: row.key)
            values[key, default: 0] += row.value
        }
        let scale = stopsDown ? StopsDown.wholeStops : ApertureScale.wholeStops
        let order = Dictionary(uniqueKeysWithValues: scale.enumerated().map { ($1, $0) })
        return values.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : (order[$0.key] ?? 0) < (order[$1.key] ?? 0) }
            .map { SummaryRow(key: wholeStopRowKey($0.key), label: stopsDown ? StopsDown.label($0.key, wholeStops: true) : ApertureScale.label($0.key),
                              value: $0.value, share: summary.total > 0 ? Double($0.value) / Double(summary.total) : 0) }
    }

    /// The list's rows for the card: the first `rowLimit`, then one "Smaller
    /// items" row for the rest. A single row left over keeps its own name,
    /// since it takes no more room than the fold would.
    public static func rows(from listRows: [SummaryRow], total: Int) -> [SummaryRow] {
        guard listRows.count > rowLimit + 1 else { return listRows }
        let kept = Array(listRows.prefix(rowLimit))
        let rest = listRows.dropFirst(rowLimit).reduce(0) { $0 + $1.value }
        let folded = SummaryRow(key: SummaryRow.otherKey, label: "Smaller items", value: rest,
                                share: total > 0 ? Double(rest) / Double(total) : 0)
        return kept + [folded]
    }

    /// A timeline's rows for the card (M17-00): its `rowLimit` largest named
    /// rows, largest first, and no "Smaller items" — a list of the busiest
    /// years or months reads oddly ending in a fold of most of the photos.
    public static func largest(of listRows: [SummaryRow]) -> [SummaryRow] {
        let named = listRows.enumerated().filter { !$0.element.isOther }
        return named.sorted { $0.element.value != $1.element.value ? $0.element.value > $1.element.value : $0.offset < $1.offset }
            .prefix(rowLimit).map(\.element)
    }

    /// The months a card covers. With no range, from the first month on the
    /// Years axis (the band's track starts there too, M17-00), so a handful of
    /// stray old dates folded into "Earlier" do not stretch it, to the newest.
    /// With a range, its months; an open start includes Earlier, so it reads
    /// from the oldest photo, as the band's label does.
    public static func span(of range: DateRange?, in histogram: MonthHistogram) -> ClosedRange<Month>? {
        guard let oldest = histogram.counts.keys.min(), let end = histogram.end else { return nil }
        let from = range.map { $0.first ?? oldest } ?? histogram.start ?? oldest
        let to = max(range?.last ?? end, from)
        return from...to
    }

    /// "MAR 2019 – AUG 2021" for a range, "2009 – 2025" for all time; one month or year alone when that is all.
    static func timeText(_ span: ClosedRange<Month>, months: Bool) -> String {
        if months {
            return span.lowerBound == span.upperBound ? span.lowerBound.longLabel
                : "\(span.lowerBound.longLabel) – \(span.upperBound.longLabel)"
        }
        let first = span.lowerBound.year, last = span.upperBound.year
        return first == last ? String(first) : "\(first) – \(last)"
    }

    /// Every piece of text on the card, for checking what it says.
    public var texts: [String] {
        [headline, context] + (lens.map { [$0] } ?? []) + rows.map(\.label) + chartRows.map(\.label)
    }
}
