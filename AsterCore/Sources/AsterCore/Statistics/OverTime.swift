import Foundation

/// M23-04: an Over time chart's numbers, ready to draw: a grid with one row per bar of
/// the statistic and one column per bar of the Years statistic for the same filters.
///
/// Over time is the statistic counted by two keys, its own and the year (or the month for
/// a range of 24 months or fewer): the split query of 1.2.0 with `Dimension.year` or
/// `Dimension.month` as the second key. The rows and their folding ("Smaller items") come
/// from the statistic's own `StatisticSummary`; the columns, their filled gaps, "Earlier"
/// and months from the Years summary, so no rule of Years is written twice.
///
/// Everything the grid, the list's span line, hover, VoiceOver and the share card need is
/// here, not in a view.
public struct OverTimeSummary: Sendable, Hashable {
    /// One column: a bar of the Years statistic.
    public struct Column: Sendable, Hashable, Identifiable {
        /// "2019", "2019-03", or `SummaryRow.earlierKey`.
        public let key: String
        /// As Years' bar names it: "2019", "MAR 19", "Earlier".
        public let label: String
        /// In words, for "MOST IN AUG 2024" and the span line: "2019", "MAR 2019", "Earlier".
        public let longLabel: String
        public var id: String { key }
        public var isEarlier: Bool { key == SummaryRow.earlierKey }
    }

    /// One row: a bar of the statistic, with its photos in each column.
    public struct Row: Sendable, Hashable, Identifiable {
        /// The bar: key, name, count and share, as the bar chart has it.
        public let row: SummaryRow
        /// Photos in each column, in column order.
        public let cells: [Int]
        /// Each cell's level on the grid's one scale: 0 empty, 1 to 4 the fills (`level(_:of:)`).
        public let levels: [Int]
        /// Photos of the row with no date: in its count, on no column.
        public let undated: Int
        /// The first and last column with photos; `nil` for a row with none dated.
        public let first: Int?
        public let last: Int?
        /// The column with the most photos, the earliest of equals; `nil` with none dated.
        public let busiest: Int?
        public var id: String { row.key }
    }

    /// A cell of the grid, by row and column index.
    public struct Cell: Sendable, Hashable {
        public let row: Int
        public let column: Int
        public let count: Int

        public init(row: Int, column: Int, count: Int) {
            self.row = row
            self.column = column
            self.count = count
        }
    }

    public let columns: [Column]
    /// In the bar chart's order, "Smaller items" last where the bars fold.
    public let rows: [Row]
    /// The cell with the most photos, first in row then column order; `nil` when no cell has any.
    public let largest: Cell?
    /// The columns are months, as Years draws them for a range of 24 months or fewer.
    public let byMonth: Bool

    /// Photos of the rows with no date: in the list's counts, on no column.
    public var undated: Int { rows.reduce(0) { $0 + $1.undated } }

    /// The fills, from the lightest: four, over the empty cell.
    public static let fills = 4

    /// A cell's level on the grid's one scale: 0 for no photos; else the square root of
    /// (count ÷ largest count) rounded up to the next quarter, as levels 1 to 4. So a cell
    /// with one photo is at least the lightest fill, and only cells near the largest are full.
    public static func level(_ count: Int, of largest: Int) -> Int {
        guard count > 0, largest > 0 else { return 0 }
        // The smallest level L with (L/4)² ≥ count/largest, in whole numbers.
        return (1...fills).first { $0 * $0 * largest >= fills * fills * count } ?? fills
    }

    /// - Parameters:
    ///   - summary: the statistic's summary, as bars (its `chartRows` are the rows).
    ///   - years: the Years statistic's summary for the same filters, as bars: by month
    ///     for a range of 24 months or fewer, folded and filled as Years draws it.
    ///   - counts: `Statistics.splitCounts` of the statistic's dimension by `Dimension.year`,
    ///     or `Dimension.month` when `years` is by month, with the same filters.
    public init(summary: StatisticSummary, years: StatisticSummary, counts: [SplitCount]) {
        let columns = years.chartRows.map { bar in
            Column(key: bar.key, label: bar.label, longLabel: Month(key: bar.key)?.longLabel ?? bar.label)
        }
        let columnIndex = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1.key, $0) })
        let earlier = columnIndex[SummaryRow.earlierKey]
        // A group lands on its own bar, or "Smaller items" where the bars fold it.
        let rowKeys = Set(summary.chartRows.map(\.key))
        let folded = rowKeys.contains(SummaryRow.otherKey) ? SummaryRow.otherKey : nil
        var cells: [String: [Int]] = [:]
        var undated: [String: Int] = [:]
        for count in counts where !count.isUnknown {
            guard let row = rowKeys.contains(count.key) ? count.key : folded else { continue }
            guard let time = count.splitKey else {
                undated[row, default: 0] += count.value
                continue
            }
            // A year or month before the first column is in "Earlier", as Years folds it.
            guard let column = columnIndex[time] ?? earlier else { continue }
            cells[row, default: Array(repeating: 0, count: columns.count)][column] += count.value
        }
        let byMonth = columns.contains { Month(key: $0.key) != nil }
        self.init(columns: columns, byMonth: byMonth, rows: summary.chartRows.map { row in
            (row, cells[row.key] ?? Array(repeating: 0, count: columns.count), undated[row.key] ?? 0)
        })
    }

    private init(columns: [Column], byMonth: Bool, rows: [(row: SummaryRow, cells: [Int], undated: Int)]) {
        self.columns = columns
        self.byMonth = byMonth
        var largest: Cell?
        for (r, row) in rows.enumerated() {
            for (c, count) in row.cells.enumerated() where count > (largest?.count ?? 0) {
                largest = Cell(row: r, column: c, count: count)
            }
        }
        self.largest = largest
        let most = largest?.count ?? 0
        self.rows = rows.map { row in
            let dated = row.cells.indices.filter { row.cells[$0] > 0 }
            let top = row.cells.max() ?? 0
            return Row(row: row.row, cells: row.cells, levels: row.cells.map { Self.level($0, of: most) }, undated: row.undated,
                       first: dated.first, last: dated.last, busiest: top > 0 ? row.cells.firstIndex(of: top) : nil)
        }
    }

    /// The grid with at most `limit` columns: when there are more, the oldest fold into
    /// "Earlier" (made first if there is none) until they fit. Levels and the largest cell
    /// are worked out again over the folded grid. Each row's total is unchanged.
    public func fitting(columns limit: Int) -> OverTimeSummary {
        guard columns.count > limit, limit >= 2 else { return self }
        let hasEarlier = columns.first?.isEarlier == true
        // Earlier, then the newest `limit - 1` columns.
        let foldedCount = columns.count - (limit - 1)
        let earlier = hasEarlier ? columns[0] : Column(key: SummaryRow.earlierKey, label: "Earlier", longLabel: "Earlier")
        let kept = Array(columns.suffix(limit - 1))
        let newRows = rows.map { row in
            (row.row, [row.cells.prefix(foldedCount).reduce(0, +)] + Array(row.cells.suffix(limit - 1)), row.undated)
        }
        return OverTimeSummary(columns: [earlier] + kept, byMonth: byMonth, rows: newRows)
    }

    /// The legend's words for the largest cell: "Most: 1,204 in 2022", "Most: 96 in AUG 2024";
    /// in "Earlier", "Most: 12 before 2001". `nil` with no photos. Drawn in capitals.
    public var mostLine: String? {
        guard let cell = largest else { return nil }
        let column = columns[cell.column]
        let when = column.isEarlier
            ? columns.dropFirst().first.map { "before \($0.longLabel)" } ?? "earlier"
            : "in \(column.longLabel)"
        return "Most: \(cell.count.formatted()) \(when)"
    }

    /// The row of a statistic's bar.
    public func row(for key: String) -> Row? { rows.first { $0.row.key == key } }
}
