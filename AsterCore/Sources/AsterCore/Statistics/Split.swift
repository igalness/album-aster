import GRDB

// M19-03: split by a second dimension. A bar statistic's bars become stacked
// bars, one segment per value of the split dimension. Like every statistic, a
// split is data: a dimension, counted from the same `FilterSet`. Nothing here is
// specific to one statistic or one split. Choosing a split is not a filter: it
// changes no count, only how each bar is divided.

/// A dimension a statistic can be split by, with the words its own statistic uses.
public struct Split: Sendable, Hashable, Identifiable {
    public let dimension: Dimension
    /// The split's name: "Lens", as in "SPLIT BY LENS" and the legend.
    public let name: String
    /// The segment of every other known value: "Other lenses".
    public let otherLabel: String
    /// The segment of photos with no value: "Unknown lens".
    public let unknownLabel: String
    /// The statistic of the split's own dimension, whose labels the segments use.
    private let labels: Statistic

    public var id: String { dimension.id }

    init(_ statistic: Statistic) {
        dimension = statistic.dimension
        name = statistic.headline
        otherLabel = "Other \(statistic.itemNoun)"
        unknownLabel = statistic.unknownLabel
        labels = statistic
    }

    /// The split with this dimension id, if it is one of the four.
    public init?(id: String) {
        guard let split = Self.all.first(where: { $0.id == id }) else { return nil }
        self = split
    }

    /// The name of a split value, as its own statistic names it: a camera without its brand.
    public func label(for key: String) -> String { labels.label(for: key) }

    /// The four dimensions with named values and a largest-first order.
    public static let all: [Split] = ["brands", "cameras", "lenses", "countries"].compactMap { id in
        Statistic.standard.first { $0.id == id }.map(Split.init)
    }

    /// Which statistic can be split by what, by statistic id and dimension id. Never by
    /// its own dimension; Cameras not by Brand (a camera has one brand, so every bar
    /// would be one segment); Focal lengths not at all in 1.2.0 (it keeps its own chart).
    public static let table: [String: [String]] = [
        "brands": ["camera", "lensName", "country"],
        "cameras": ["lensName", "country"],
        "phoneCameras": ["brand", "camera", "lensName", "country"],
        "lenses": ["brand", "camera", "country"],
        "focalRanges": ["brand", "camera", "lensName", "country"],
        "focalLengths": [],
        "years": ["brand", "camera", "lensName", "country"],
        "countries": ["brand", "camera", "lensName"],
    ]
}

extension Statistic {
    /// The splits this statistic allows, in the table's order. Years by month shares Years'.
    public var splits: [Split] { (Split.table[id] ?? []).compactMap(Split.init(id:)) }
}

/// The photos of one bar with one split value: `splitKey` `nil` for photos with none.
public struct SplitCount: Sendable, Hashable {
    /// The statistic's group key, as `Statistics.groupedCounts` gives it, the unknown key included.
    public let key: String
    public let splitKey: String?
    public let value: Int
    /// Photos with no value for the statistic: a totals line, never a bar or a segment.
    public let isUnknown: Bool
}

/// The split dimension's values over a chart's photos, largest first, ignoring the
/// date range: the order series are named in, so nothing changes colour or place
/// while a range handle moves.
public struct SeriesOrder: Sendable, Hashable {
    /// Known values, largest first, ties by key.
    public let values: [GroupCount]
    /// Photos with no value for the split.
    public let unknown: Int

    public init(values: [GroupCount], unknown: Int) {
        self.values = values
        self.unknown = unknown
    }
}

extension Statistics {
    /// The split query (M19-03), beside `groupedCounts`: the same conditions from the
    /// same `FilterSet` (sources, media kinds, lens, date range) and the statistic
    /// dimension's `inclusion`, grouped by the statistic's key and the split's key.
    /// Photos with no value for the statistic come under its unknown key, as in
    /// `groupedCounts`, so the bars can be had from these counts alone (`groups(from:)`).
    public func splitCounts(_ dimension: Dimension, by split: Dimension, measure: Measure = .itemCount,
                            filters: FilterSet = FilterSet()) throws -> [SplitCount] {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds, .lens, .dateRange])
        if let inclusion = dimension.inclusion { conditions.append("(\(inclusion))") }
        let sql = """
            SELECT COALESCE(\(dimension.keyExpression), ?) AS key, \(split.keyExpression) AS split, \(measure.aggregate) AS value
            FROM media_item m
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY key, split
            """
        let all: [any DatabaseValueConvertible] = [dimension.unknownKey] + arguments
        return try store.writer.read { db in
            try Row.fetchAll(db, sql: sql, arguments: StatementArguments(all)).map { row in
                let key: String = row["key"]
                return SplitCount(key: key, splitKey: row["split"], value: row["value"] ?? 0, isUnknown: key == dimension.unknownKey)
            }
        }
    }

    /// The statistic's groups, exactly as `groupedCounts` gives them, added up from its
    /// split counts (M19-04): while a range handle moves on a split chart, one query
    /// gives both the bars and their segments.
    public static func groups(from counts: [SplitCount], dimension: Dimension) -> [GroupCount] {
        var values: [String: Int] = [:]
        for count in counts { values[count.key, default: 0] += count.value }
        let unknown = values.removeValue(forKey: dimension.unknownKey)
        var known = values.map { GroupCount(key: $0.key, value: Double($0.value), isUnknown: false) }
        switch dimension.ordering {
        case .countDescending: known.sort { $0.value != $1.value ? $0.value > $1.value : Self.textOrder($0.key, $1.key) }
        case .keyAscending, .fixed: known.sort { Self.textOrder($0.key, $1.key) }
        case .numericAscending:
            known.sort { a, b in
                let x = Double(a.key) ?? 0, y = Double(b.key) ?? 0
                return x != y ? x < y : Self.textOrder(a.key, b.key)
            }
        }
        let groups = known + (unknown.map { [GroupCount(key: dimension.unknownKey, value: Double($0), isUnknown: true)] } ?? [])
        return Self.fixedOrder(groups, dimension)
    }

    /// SQLite's text order: by bytes.
    private static func textOrder(_ a: String, _ b: String) -> Bool { Array(a.utf8).lexicographicallyPrecedes(b.utf8) }

    /// The series order query (M19-03): the split dimension's values, largest first,
    /// over the photos of the chart (the same sources, media kinds and lens, the
    /// statistic's inclusion, photos with a value for it) but ignoring the date range.
    public func seriesOrder(_ dimension: Dimension, by split: Dimension, filters: FilterSet = FilterSet()) throws -> SeriesOrder {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds, .lens])
        if let inclusion = dimension.inclusion { conditions.append("(\(inclusion))") }
        conditions.append("(\(dimension.keyExpression)) IS NOT NULL")
        let sql = """
            SELECT \(split.keyExpression) AS split, COUNT(*) AS value
            FROM media_item m
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY split
            ORDER BY split IS NULL, value DESC, split
            """
        return try store.writer.read { db in
            var values: [GroupCount] = []
            var unknown = 0
            for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
                let value: Int = row["value"]
                if let key: String = row["split"] { values.append(GroupCount(key: key, value: Double(value), isUnknown: false)) } else { unknown += value }
            }
            return SeriesOrder(values: values, unknown: unknown)
        }
    }
}

/// A split chart's numbers, ready to draw (M19-03), lined up with the bars and
/// rows the statistic's own `StatisticSummary` already gives: folded bars
/// ("Smaller items", "Earlier"), filled year gaps and Years by month.
public struct SplitSummary: Sendable, Hashable {
    /// A segment kind: one of the four largest split values, the rest, or none.
    public struct Series: Sendable, Hashable, Identifiable {
        public enum Kind: Sendable, Hashable {
            /// 0 is the largest value of the split over the chart's photos, ignoring the range.
            case named(rank: Int)
            case other
            case unknown
        }
        /// The split value's key, or `SplitSummary.otherId` or `unknownId`.
        public let id: String
        public let kind: Kind
        public let label: String
        /// Photos of this series in the chart as counted now (with the range): 0 is listed dimmed.
        public let total: Int
    }

    /// One bar's photos of one series.
    public struct Segment: Sendable, Hashable {
        public let series: String
        public let value: Int
    }

    /// A list row's largest known split value and its share of the row: "MOSTLY XF 23MM F2 · 61%".
    /// With no known value in the row, the split's unknown label at the row's whole count.
    public struct Mostly: Sendable, Hashable {
        /// `nil` when no photo of the row has a value for the split.
        public let key: String?
        public let label: String
        public let value: Int
        /// Of the row.
        public let share: Double
    }

    public static let otherId = "\u{0}other"
    public static let unknownId = "\u{0}unknown"
    /// Named series: the app has four colours that are not grey.
    public static let namedLimit = 4

    public let split: Split
    /// The legend, in stack order: named largest first, then Other, then Unknown.
    public let series: [Series]
    /// Each chart row's segments, by row key, in stack order: every series, empty ones included.
    public let segments: [String: [Segment]]
    /// Each list row's "mostly" line, by row key; none for an empty row.
    public let mostly: [String: Mostly]
    /// Each list row's photos by split value (`nil`: none), for combining rows (the card's fold).
    private let listCells: [String: [String?: Int]]
    private let timeline: Bool
    private let chartKeys: Set<String>
    private let listKeys: Set<String>

    /// - Parameters:
    ///   - statistic: the statistic as summarised (Years by month for a short range).
    ///   - summary: its summary, drawn as bars: a split chart is always bars.
    ///   - counts: `Statistics.splitCounts` with the same dimension and filters.
    ///   - order: `Statistics.seriesOrder` with the same filters.
    public init(statistic: Statistic, summary: StatisticSummary, counts: [SplitCount], order: SeriesOrder, split: Split) {
        self.split = split
        timeline = statistic.fillsYearGaps
        chartKeys = Set(summary.chartRows.map(\.key))
        listKeys = Set(summary.listRows.map(\.key))

        let named = order.values.prefix(Self.namedLimit).map(\.key)
        let namedSet = Set(named)
        func seriesId(_ splitKey: String?) -> String {
            guard let splitKey else { return Self.unknownId }
            return namedSet.contains(splitKey) ? splitKey : Self.otherId
        }
        var ids = named
        if order.values.count > Self.namedLimit { ids.append(Self.otherId) }
        if order.unknown > 0 { ids.append(Self.unknownId) }
        // A value or unknown the order missed (a scan between the two queries) still has a place.
        for count in counts where !count.isUnknown && !ids.contains(seriesId(count.splitKey)) { ids.append(seriesId(count.splitKey)) }

        var chartCells: [String: [String: Int]] = [:]
        var listCells: [String: [String?: Int]] = [:]
        var totals: [String: Int] = [:]
        let mapping = Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys)
        for count in counts where !count.isUnknown {
            guard let row = mapping.chart(count.key) else { continue }
            let id = seriesId(count.splitKey)
            chartCells[row, default: [:]][id, default: 0] += count.value
            totals[id, default: 0] += count.value
            listCells[mapping.list(row), default: [:]][count.splitKey, default: 0] += count.value
        }
        series = ids.map { id in
            let kind: Series.Kind, label: String
            switch id {
            case Self.otherId: (kind, label) = (.other, split.otherLabel)
            case Self.unknownId: (kind, label) = (.unknown, split.unknownLabel)
            default: (kind, label) = (.named(rank: named.firstIndex(of: id) ?? 0), split.label(for: id))
            }
            return Series(id: id, kind: kind, label: label, total: totals[id] ?? 0)
        }
        segments = Dictionary(uniqueKeysWithValues: summary.chartRows.map { row in
            (row.key, ids.map { Segment(series: $0, value: chartCells[row.key]?[$0] ?? 0) })
        })
        self.listCells = listCells
        var mostly: [String: Mostly] = [:]
        for row in summary.listRows {
            if let line = Self.mostly(listCells[row.key] ?? [:], split: split) { mostly[row.key] = line }
        }
        self.mostly = mostly
    }

    /// A bar's segments in stack order; none for a row of another summary.
    public func segments(for row: SummaryRow) -> [Segment] { segments[row.key] ?? [] }

    /// The "mostly" line of several list rows taken together, such as the rows a
    /// share card folds into "Smaller items".
    public func mostly(combining listRowKeys: [String]) -> Mostly? {
        var cells: [String?: Int] = [:]
        for key in listRowKeys { cells.merge(listCells[key] ?? [:], uniquingKeysWith: +) }
        return Self.mostly(cells, split: split)
    }

    /// The list row a statistic group key is counted in, as the summary folds it.
    public func listRow(for groupKey: String) -> String? {
        let mapping = Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys)
        return mapping.chart(groupKey).map(mapping.list)
    }

    /// Where a group lands. A bar of its own if the chart has one; otherwise it was
    /// folded: before the axis ("Earlier") on a timeline, which never folds anything
    /// else, or into "Smaller items" on any other chart. A list row of its own if the
    /// list has one, else the list's "Smaller items".
    private static func mapping(timeline: Bool, chartKeys: Set<String>, listKeys: Set<String>)
        -> (chart: (String) -> String?, list: (String) -> String) {
        let chart: (String) -> String? = { key in
            if chartKeys.contains(key) { return key }
            let folded = timeline ? SummaryRow.earlierKey : SummaryRow.otherKey
            return chartKeys.contains(folded) ? folded : nil
        }
        let list: (String) -> String = { row in listKeys.contains(row) ? row : SummaryRow.otherKey }
        return (chart, list)
    }

    private static func mostly(_ cells: [String?: Int], split: Split) -> Mostly? {
        let total = cells.values.reduce(0, +)
        guard total > 0 else { return nil }
        let known = cells.compactMap { key, value in key.map { ($0, value) } }.filter { $0.1 > 0 }
        guard let largest = known.max(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 > $1.0 }) else {
            return Mostly(key: nil, label: split.unknownLabel, value: total, share: 1)
        }
        return Mostly(key: largest.0, label: split.label(for: largest.0), value: largest.1, share: Double(largest.1) / Double(total))
    }
}
