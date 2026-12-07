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
        /// For VoiceOver: "2019", "March 2019", "Earlier".
        public var spokenLabel: String { Month(key: key)?.spokenLabel ?? longLabel }
        public var id: String { key }
        public var isEarlier: Bool { key == SummaryRow.earlierKey }
    }

    /// One row: a bar of the statistic, with its photos in each column.
    public struct Row: Sendable, Hashable, Identifiable {
        /// The bar: key, name, count and share, as the bar chart has it.
        public let row: SummaryRow
        /// Photos in each column, in column order.
        public let cells: [Int]
        /// Each cell's level on the grid's one scale: 0 empty, 1 to 4 the fills (`level(_:smallest:largest:)`).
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
    /// The cell with the most photos, first in row then column order, among the cells of named
    /// rows in real columns (M24-00: never "Smaller items" or "Earlier", which are sums of many);
    /// `nil` when no such cell has photos.
    public let largest: Cell?
    /// The fewest photos in such a cell that has any: the other end of the scale.
    public let smallest: Int?
    /// The bands' ends every level is worked out with (`smallest` and `largest`, or the folded
    /// cells' own when no named cell has photos).
    private let low: Int, high: Int
    /// The columns are months, as Years draws them for a range of 24 months or fewer.
    public let byMonth: Bool
    /// M28-01: the photos of each group the grid folds into "Smaller items", in each column,
    /// and with no date: for a row the list lists on its own and the items "Smaller items"
    /// opens into.
    private let itemCells: [String: [Int]]
    private let itemUndated: [String: Int]

    /// Photos of the rows with no date: in the list's counts, on no column.
    public var undated: Int { rows.reduce(0) { $0 + $1.undated } }

    /// The fills, from the lightest: four, over the empty cell.
    public static let fills = 4

    /// A cell's level on the grid's one scale, in equal steps of "times more" (M24-00): 0 for no
    /// photos; else 1 + the whole part of 4 × log(count ÷ smallest) ÷ log(largest ÷ smallest),
    /// from 1 to 4, where `smallest` and `largest` are the grid's smallest and largest cells
    /// with photos. With cells from 1 to 10,000 the fills are 1 to 9, 10 to 99, 100 to 999 and
    /// 1,000 and over. When the two are equal every cell with photos is full. A folded sum
    /// above the largest is full, one below the smallest the lightest fill.
    public static func level(_ count: Int, smallest: Int, largest: Int) -> Int {
        guard count > 0 else { return 0 }
        guard largest > smallest, smallest > 0 else { return fills }
        let steps = Double(fills) * log(Double(count) / Double(smallest)) / log(Double(largest) / Double(smallest))
        // A hair over, so a count on a band's edge (10 of 1 to 10,000) is not lost to rounding.
        return min(fills, max(1, 1 + Int((steps + 1e-9).rounded(.down))))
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
        var itemCells: [String: [Int]] = [:]
        var itemUndated: [String: Int] = [:]
        for count in counts where !count.isUnknown {
            guard let row = rowKeys.contains(count.key) ? count.key : folded else { continue }
            let isItem = row != count.key
            guard let time = count.splitKey else {
                undated[row, default: 0] += count.value
                if isItem { itemUndated[count.key, default: 0] += count.value }
                continue
            }
            // A year or month before the first column is in "Earlier", as Years folds it.
            guard let column = columnIndex[time] ?? earlier else { continue }
            cells[row, default: Array(repeating: 0, count: columns.count)][column] += count.value
            if isItem { itemCells[count.key, default: Array(repeating: 0, count: columns.count)][column] += count.value }
        }
        let byMonth = columns.contains { Month(key: $0.key) != nil }
        var rows = summary.chartRows.map { row in
            (row: row, cells: cells[row.key] ?? Array(repeating: 0, count: columns.count), undated: undated[row.key] ?? 0)
        }
        // M24-00: columns at either end with no photo in any row are not drawn; gaps between stay.
        let used = columns.indices.filter { index in rows.contains { $0.cells[index] > 0 } }
        var drawn = columns
        if let first = used.first, let last = used.last {
            drawn = Array(columns[first...last])
            rows = rows.map { ($0.row, Array($0.cells[first...last]), $0.undated) }
            itemCells = itemCells.mapValues { Array($0[first...last]) }
        } else {
            drawn = []
            rows = rows.map { ($0.row, [], $0.undated) }
            itemCells = itemCells.mapValues { _ in [] }
        }
        self.init(columns: drawn, byMonth: byMonth, rows: rows, itemCells: itemCells, itemUndated: itemUndated)
    }

    private init(columns: [Column], byMonth: Bool, rows: [(row: SummaryRow, cells: [Int], undated: Int)],
                 itemCells: [String: [Int]], itemUndated: [String: Int]) {
        self.columns = columns
        self.byMonth = byMonth
        self.itemCells = itemCells
        self.itemUndated = itemUndated
        // M24-00: the scale is set by named rows in real columns; "Smaller items" and "Earlier"
        // take their levels from it.
        var largest: Cell?
        var smallest: Int?
        for (r, row) in rows.enumerated() where !row.row.isOther {
            for (c, count) in row.cells.enumerated() where count > 0 && !columns[c].isEarlier {
                if count > (largest?.count ?? 0) { largest = Cell(row: r, column: c, count: count) }
                smallest = min(smallest ?? count, count)
            }
        }
        self.largest = largest
        self.smallest = smallest
        // With no such cell (only folded cells have photos), the folded cells set their own scale.
        let every = rows.flatMap(\.cells).filter { $0 > 0 }
        let low = smallest ?? every.min() ?? 0, high = largest?.count ?? every.max() ?? 0
        self.low = low
        self.high = high
        self.rows = rows.map { row in
            let dated = row.cells.indices.filter { row.cells[$0] > 0 }
            let top = row.cells.max() ?? 0
            return Row(row: row.row, cells: row.cells, levels: row.cells.map { Self.level($0, smallest: low, largest: high) },
                       undated: row.undated, first: dated.first, last: dated.last, busiest: top > 0 ? row.cells.firstIndex(of: top) : nil)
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
        let fold = { (cells: [Int]) in [cells.prefix(foldedCount).reduce(0, +)] + Array(cells.suffix(limit - 1)) }
        let newRows = rows.map { row in (row.row, fold(row.cells), row.undated) }
        return OverTimeSummary(columns: [earlier] + kept, byMonth: byMonth, rows: newRows,
                               itemCells: itemCells.mapValues(fold), itemUndated: itemUndated)
    }

    /// The legend's words for the largest cell: "Most: 1,204 in 2022", "Most: 96 in AUG 2024".
    /// Always a named row in a real column (M24-00); `nil` when no such cell has photos, and
    /// the line is left out. Drawn in capitals.
    public var mostLine: String? {
        guard let cell = largest else { return nil }
        return "Most: \(cell.count.formatted()) in \(columns[cell.column].longLabel)"
    }

    /// The row of a statistic's bar.
    public func row(for key: String) -> Row? { rows.first { $0.row.key == key } }

    /// M28-01: the line of a row of the screen's list (`listRows`), or of an item "Smaller
    /// items" opens into: the grid's own row; for the list's "Smaller items", every grid row
    /// the list does not name added up (`cardRow`); for an item the grid folds, its own cells,
    /// levelled on the grid's one scale. `nil` for a key the grid never counted.
    public func listRow(_ row: SummaryRow, of listRows: [SummaryRow]) -> Row? {
        if let own = self.row(for: row.key) { return own }
        if row.isOther { return cardRow(row, of: listRows) }
        guard itemCells[row.key] != nil || itemUndated[row.key] != nil else { return nil }
        let cells = itemCells[row.key] ?? Array(repeating: 0, count: columns.count)
        return line(row, cells: cells, undated: itemUndated[row.key] ?? 0)
    }

    /// A row from its cells, levelled on the grid's one scale, with its span and busiest column.
    private func line(_ row: SummaryRow, cells: [Int], undated: Int) -> Row {
        let dated = cells.indices.filter { cells[$0] > 0 }
        let top = cells.max() ?? 0
        return Row(row: row, cells: cells, levels: cells.map { Self.level($0, smallest: low, largest: high) }, undated: undated,
                   first: dated.first, last: dated.last, busiest: top > 0 ? cells.firstIndex(of: top) : nil)
    }

    /// A row of a share card (M24-04), among the card's `rows`: the grid's own row for a row
    /// it names; for the card's "Smaller items", every grid row the card does not name added
    /// up (the rows it folds, and the grid's own "Smaller items"), levelled on the grid's one
    /// scale, with its span and busiest column worked out again.
    public func cardRow(_ row: SummaryRow, of cardRows: [SummaryRow]) -> Row {
        if !row.isOther, let own = self.row(for: row.key) { return own }
        let named = Set(cardRows.filter { !$0.isOther }.map(\.key))
        var cells = Array(repeating: 0, count: columns.count)
        var undated = 0
        for other in rows where !named.contains(other.row.key) {
            cells = zip(cells, other.cells).map(+)
            undated += other.undated
        }
        return line(row, cells: cells, undated: undated)
    }

    // MARK: words (M24-01, M24-02)

    /// A row's second line in the list (M24-01): its span and its busiest column,
    /// "2019 – 2025 · most in 2022", or "2021 only". Drawn in capitals.
    public struct SpanLine: Sendable, Hashable {
        /// "2019 – 2025", "MAR 2024 – JAN 2025", or "2021 only". Never cut.
        public let span: String
        /// The busiest column's name; `nil` for a row in one column only.
        public let busiest: String?
        /// "most in 2022", or "most before 2015" when the busiest is "Earlier".
        let mostPhrase: String?
        /// "2022", or "before 2015".
        let busiestShort: String?
        /// For VoiceOver: "2019 to 2025, most in 2022"; "March 2024 to January 2025, most in August 2024".
        public let spoken: String

        /// The whole line: "2019 – 2025 · most in 2022".
        public var full: String { shorter[0] }

        /// The line, then its shorter forms when it does not fit: "most in" goes first, then
        /// the busiest column; the span is kept.
        public var shorter: [String] {
            guard let mostPhrase, let busiestShort else { return [span] }
            return ["\(span) · \(mostPhrase)", "\(span) · \(busiestShort)", span]
        }
    }

    /// The span line of `row`; `nil` for a row with no dated photo, which keeps the line it has with Bars.
    public func spanLine(for row: Row) -> SpanLine? {
        guard let first = row.first, let last = row.last, let busiest = row.busiest else { return nil }
        let name = { (index: Int) in self.columns[index].longLabel }
        let spoken = { (index: Int) in self.columns[index].spokenLabel }
        guard first != last else {
            return SpanLine(span: "\(name(first)) only", busiest: nil, mostPhrase: nil, busiestShort: nil, spoken: "\(spoken(first)) only")
        }
        // "Earlier" is named by the first column after it, as the legend once did.
        let short = columns[busiest].isEarlier ? "before \(columns.count > 1 ? name(1) : name(busiest))" : name(busiest)
        let phrase = columns[busiest].isEarlier ? "most \(short)" : "most in \(short)"
        let spokenShort = columns[busiest].isEarlier ? "before \(columns.count > 1 ? spoken(1) : spoken(busiest))" : "in \(spoken(busiest))"
        return SpanLine(span: "\(name(first)) – \(name(last))", busiest: name(busiest), mostPhrase: phrase, busiestShort: short,
                        spoken: "\(spoken(first)) to \(spoken(last)), most \(spokenShort)")
    }

    /// A cell's numbers, for hover (M24-02): "2023 · 1,204 · 31%", the share being of the
    /// row's count; an empty cell "2023 · 0".
    public func cellLine(row: Row, column: Int) -> String {
        let count = row.cells[column]
        let name = columns[column].longLabel
        guard count > 0 else { return "\(name) · 0" }
        let share = row.row.value > 0 ? Double(count) / Double(row.row.value) : 0
        return "\(name) · \(count.formatted()) · \(share.formatted(.percent.precision(.fractionLength(0))))"
    }

    /// A cell for VoiceOver (M24-02): "2022, 240 photos"; "2021, no photos".
    public func spokenCell(row: Row, column: Int) -> String {
        let count = row.cells[column]
        let name = columns[column].spokenLabel
        switch count {
        case 0: return "\(name), no photos"
        case 1: return "\(name), 1 photo"
        default: return "\(name), \(count.formatted()) photos"
        }
    }
}
