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

    /// The statistic's headline as on screen, under "Photos by": "Camera", or "Month" for Years by month.
    public let headline: String
    /// The photo count and the time covered: "4,212 photos · MAR 2019 – AUG 2021",
    /// with "Sample library" first for the invented sample.
    public let context: String
    /// Focal lengths with one lens picked: that lens.
    public let lens: String?
    /// Up to `rowLimit` rows of the list, then "Smaller items" for the rest.
    public let rows: [SummaryRow]
    /// The chart's bars or slices, exactly as on screen.
    public let chartRows: [SummaryRow]
    /// Photos in the chart: the pie's centre and what the shares are of.
    public let total: Int

    /// - Parameters:
    ///   - statistic: the statistic as drawn (Years by month for a short range).
    ///   - summary: the screen's summary of it.
    ///   - photoCount: the band's count, photos inside the range (all photos with none).
    ///   - span: the months covered, from `span(of:in:)`; `nil` when nothing is dated.
    ///   - isRange: a range is set, so the span reads as months rather than years.
    ///   - isPartial: a first scan is still filling the numbers in.
    public init(statistic: Statistic, summary: StatisticSummary, photoCount: Int, span: ClosedRange<Month>?,
                isRange: Bool, isSample: Bool, isPartial: Bool = false, lens: String? = nil) {
        headline = statistic.headline
        var parts: [String] = []
        if isSample { parts.append("Sample library") }
        parts.append("\(photoCount.formatted()) \(photoCount == 1 ? "photo" : "photos")\(isPartial ? " so far" : "")")
        if let span { parts.append(Self.timeText(span, months: isRange)) }
        context = parts.joined(separator: " · ")
        self.lens = lens
        rows = Self.rows(from: summary.listRows, total: summary.total)
        chartRows = summary.chartRows
        total = summary.total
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

    /// The months a card covers, read as the band reads them: with no range,
    /// from the first dated photo's month (Earlier included) to the newest;
    /// with a range, its months, open ends filled in the same way.
    public static func span(of range: DateRange?, in histogram: MonthHistogram) -> ClosedRange<Month>? {
        guard let first = histogram.counts.keys.min(), let end = histogram.end else { return nil }
        let from = range?.first ?? first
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
