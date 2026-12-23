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
    /// When no photo of a chart has a value for the split (M20-05): "None of these photos has a country".
    public let noneHave: String
    /// The statistic of the split's own dimension, whose labels the segments use.
    private let labels: Statistic

    public var id: String { dimension.id }

    init(_ statistic: Statistic) {
        dimension = statistic.dimension
        name = statistic.headline
        otherLabel = "Other \(statistic.itemNoun)"
        unknownLabel = statistic.unknownLabel
        noneHave = "None of these photos has \(Self.field[statistic.dimension.id] ?? "a \(statistic.headline.lowercased())")"
        labels = statistic
    }

    /// The field a photo may lack, as the statistics' own empty notes name it.
    private static let field = ["brand": "a camera brand", "camera": "a camera model", "lensName": "a lens name", "country": "a country",
                                "focalRange": "a focal length", "stopsDownSplit": "an aperture and a known maximum for its lens"]

    /// The split with this dimension id, if it is one of the five.
    public init?(id: String) {
        guard let split = Self.all.first(where: { $0.id == id }) else { return nil }
        self = split
    }

    /// The name of a split value, as its own statistic names it: a camera without its brand.
    public func label(for key: String) -> String { labels.label(for: key) }

    /// The name of a split value on one bar or row of `statistic` (M21-00a). A phone lens
    /// on its own camera's row drops the camera's name ("Main", not "iPhone 13 · main"), so
    /// the word that matters is the one that shows; anywhere else, the full name.
    public func label(for key: String, onRow rowKey: String, of statistic: Statistic) -> String {
        guard dimension.id == Dimension.lensName.id, statistic.dimension.id == Dimension.camera.id,
              let lens = CleanUp.phoneLensParts(key), lens.device == CleanUp.splitCameraKey(rowKey).camera
        else { return label(for: key) }
        return lens.camera.prefix(1).uppercased() + lens.camera.dropFirst()
    }

    /// The four dimensions with named values and a largest-first order, and (M25-04) Focal
    /// range, whose values are in focal order.
    public static let all: [Split] = ["brands", "cameras", "lenses", "countries", "focalRanges"].compactMap { id in
        Statistic.standard.first { $0.id == id }.map(Split.init)
    } + [Split(stopsDownSplit)]

    /// M33-04: Stops down as a split, by whole stop, with "Phone" for phones and tablets.
    static let stopsDownSplit = Statistic(id: "stopsDownSplit", number: 0, title: "Stops down", headline: "Stops down",
                                          dimension: .stopsDownSplit, charts: [.bar], barDirection: .vertical,
                                          unknownLabel: "Unknown stops down", itemNoun: "stops")

    /// Which statistic can be split by what, by statistic id and dimension id. Never by
    /// its own dimension; Cameras not by Brand (a camera has one brand, so every bar
    /// would be one segment), nor Lenses (a lens has one brand too, M21-00c); Focal
    /// lengths not at all (it keeps its own chart). M25-04: Focal range last on six
    /// statistics; Focal ranges is not split by itself. M33-04, M36-02: Stops down after it, on
    /// Lenses, Years and Cameras.
    public static let table: [String: [String]] = [
        "brands": ["camera", "lensName", "country", "focalRange"],
        "cameras": ["lensName", "country", "focalRange", "stopsDownSplit"],
        "phoneCameras": ["brand", "camera", "lensName", "country", "focalRange"],
        "lenses": ["camera", "country", "focalRange", "stopsDownSplit"],
        "focalRanges": ["brand", "camera", "lensName", "country"],
        "focalLengths": [],
        "apertures": [],
        "stopsDown": [],
        "years": ["brand", "camera", "lensName", "country", "focalRange", "stopsDownSplit"],
        "countries": ["brand", "camera", "lensName", "focalRange"],
    ]

    /// Which values of a split get a colour (M20-00, after the M19 review). The pair decides.
    public enum Rule: Sendable, Hashable {
        /// For pairs where the same values recur across bars: the chart's four largest
        /// values, a colour meaning one value in every bar.
        case sharedSeries
        /// For pairs where a split value belongs to one bar (a lens to its camera): each
        /// bar's own four largest values, a colour meaning a rank within the bar.
        case eachBarsOwn
        /// M25-04, for a split whose values have an order of their own (focal ranges): every
        /// value with photos is a series, in that order, its colour fixed by its place in it.
        /// No four largest, no Other; nothing is chosen when a range is committed.
        case ordered
    }

    /// The splits that take the ordered rule on every statistic, beside `table`.
    public static let ordered: Set<String> = ["focalRange", "stopsDownSplit"]

    /// The values of an ordered split in their order: the dimension's fixed order.
    public var orderedKeys: [String] {
        if case .fixed(let keys) = dimension.ordering { return keys }
        return []
    }

    /// The legend's split name when its names do not fit (M25-04): the unit moved into it,
    /// "Focal range, mm". `nil` for a split whose names have no unit.
    public var compactName: String? { dimension.id == Dimension.focalRange.id ? "\(name), mm" : nil }

    /// A value's name without its unit, for the legend that does not fit: "Under 18",
    /// "18–23", "400 and over". Any other split's names are their own.
    public func compactLabel(for key: String) -> String {
        guard compactName != nil else { return label(for: key) }
        return label(for: key).replacingOccurrences(of: " mm", with: "")
    }

    /// The pairs that take each bar's own, by statistic id and dimension id, beside
    /// `table`: every other allowed pair takes shared series.
    public static let eachBarsOwn: [String: Set<String>] = [
        "brands": ["camera", "lensName"],
        "cameras": ["lensName"],
        "phoneCameras": ["lensName"],
        // M21-00c: a camera is used with few lenses, so each lens's bar is nearly one camera.
        "lenses": ["camera"],
    ]

    /// The legend's names for the ranks of each bar's own.
    public static let rankLabels = ["Most used", "Second", "Third", "Fourth"]
}

extension Statistic {
    /// The splits this statistic allows, in the table's order. Years by month shares Years'.
    public var splits: [Split] { (Split.table[id] ?? []).compactMap(Split.init(id:)) }

    /// Which values get a colour when this statistic is split by `split` (M20-00).
    public func splitRule(_ split: Split) -> Split.Rule {
        if Split.ordered.contains(split.id) { return .ordered }
        return Split.eachBarsOwn[id]?.contains(split.id) == true ? .eachBarsOwn : .sharedSeries
    }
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

/// The split dimension's values over a chart's photos, largest first, in the date
/// range: the order shared series are named in. Counted when a range is committed
/// and kept between the ticks of a drag, so nothing changes colour or place while a
/// handle moves (M20-00c).
public struct SeriesOrder: Sendable, Hashable {
    /// Known values, largest first, ties by key.
    public let values: [GroupCount]
    /// Photos with no value for the split.
    public let unknown: Int

    public init(values: [GroupCount], unknown: Int) {
        self.values = values
        self.unknown = unknown
    }

    /// The order added up from the split counts of the same filters (M20-07): the same
    /// photos as `Statistics.seriesOrder` counts, since it honours the range, so a split is
    /// counted with one query. Photos with no value for the statistic are left out, as there.
    public init(counts: [SplitCount]) {
        var known: [String: Int] = [:]
        var unknown = 0
        for count in counts where !count.isUnknown {
            if let key = count.splitKey { known[key, default: 0] += count.value } else { unknown += count.value }
        }
        values = known.sorted { $0.value != $1.value ? $0.value > $1.value : Array($0.key.utf8).lexicographicallyPrecedes($1.key.utf8) }
            .map { GroupCount(key: $0.key, value: Double($0.value), isUnknown: false) }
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
        try ensureMaximums(dimension, split)
        let query = splitQuery(dimension, by: split, measure: measure, filters: filters)
        return try store.writer.read { db in try Self.fetchSplitCounts(db, query, dimension: dimension) }
    }

    /// The same split query as `splitCounts`, the same SQL and the same rows, as an
    /// access that stops when its task is cancelled (M21-00b): a count ahead in the
    /// background is interrupted mid-query, so it never runs on behind a range handle.
    /// Throws `CancellationError` when cancelled.
    public func cancellableSplitCounts(_ dimension: Dimension, by split: Dimension, measure: Measure = .itemCount,
                                       filters: FilterSet = FilterSet()) async throws -> [SplitCount] {
        try ensureMaximums(dimension, split)
        let query = splitQuery(dimension, by: split, measure: measure, filters: filters)
        return try await store.writer.read { db in try Self.fetchSplitCounts(db, query, dimension: dimension) }
    }

    private struct SplitQuery: Sendable {
        let sql: String
        let arguments: StatementArguments
    }

    private func splitQuery(_ dimension: Dimension, by split: Dimension, measure: Measure, filters: FilterSet) -> SplitQuery {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds, .lens, .dateRange])
        if let inclusion = dimension.inclusion { conditions.append("(\(inclusion))") }
        var sql = """
            SELECT COALESCE(\(dimension.keyExpression), ?) AS key, \(split.keyExpression) AS split, \(measure.aggregate) AS value
            FROM media_item m
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY key, split
            """
        // M33-05: a key worked out per group of photos sharing its inputs, not per photo.
        let whereClause = conditions.joined(separator: " AND ")
        if measure == .itemCount, let grouped = dimension.grouped {
            sql = """
                SELECT COALESCE(\(grouped.key), ?) AS key, s AS split, SUM(n) AS value
                FROM (SELECT \(grouped.inputs), \(split.keyExpression) AS s, COUNT(*) AS n FROM media_item m
                      WHERE \(whereClause) GROUP BY \(grouped.columns), s)
                GROUP BY key, split
                """
        } else if measure == .itemCount, let grouped = split.grouped {
            sql = """
                SELECT COALESCE(k, ?) AS key, \(grouped.key) AS split, SUM(n) AS value
                FROM (SELECT \(dimension.keyExpression) AS k, \(grouped.inputs), COUNT(*) AS n FROM media_item m
                      WHERE \(whereClause) GROUP BY k, \(grouped.columns))
                GROUP BY key, split
                """
        }
        let all: [any DatabaseValueConvertible] = [dimension.unknownKey] + arguments
        return SplitQuery(sql: sql, arguments: StatementArguments(all))
    }

    private static func fetchSplitCounts(_ db: Database, _ query: SplitQuery, dimension: Dimension) throws -> [SplitCount] {
        try Row.fetchAll(db, sql: query.sql, arguments: query.arguments).map { row in
            let key: String = row["key"]
            return SplitCount(key: key, splitKey: row["split"], value: row["value"] ?? 0, isUnknown: key == dimension.unknownKey)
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

    /// The split dimension's groups, exactly as `groupedCounts` gives them, added up from the
    /// split counts (M23-05): for Over time, Years' groups by year or month from the counts the
    /// grid is drawn from. Equal to `groupedCounts(split)` only when the statistic counted has
    /// no inclusion (every statistic but Phone cameras): photos it leaves out are not counted.
    public static func splitGroups(from counts: [SplitCount], split: Dimension) -> [GroupCount] {
        groups(from: counts.map { SplitCount(key: $0.splitKey ?? split.unknownKey, splitKey: nil, value: $0.value, isUnknown: false) },
               dimension: split)
    }

    /// SQLite's text order: by bytes.
    private static func textOrder(_ a: String, _ b: String) -> Bool { Array(a.utf8).lexicographicallyPrecedes(b.utf8) }

    /// The series order query (M19-03): the split dimension's values, largest first,
    /// over the photos of the chart: the same sources, media kinds, lens and date range
    /// (since M20-00c), the statistic's inclusion, photos with a value for it.
    public func seriesOrder(_ dimension: Dimension, by split: Dimension, filters: FilterSet = FilterSet()) throws -> SeriesOrder {
        try ensureMaximums(dimension, split)
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds, .lens, .dateRange])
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
///
/// Since M20-00 the pair decides which values are named (`Split.Rule`): with shared
/// series the chart's four largest values, one colour per value in every bar; with
/// each bar's own every bar's own four largest, one colour per rank.
public struct SplitSummary: Sendable, Hashable {
    /// A segment kind, in the legend: a named value (shared series) or a rank (each
    /// bar's own), the rest, or none.
    public struct Series: Sendable, Hashable, Identifiable {
        public enum Kind: Sendable, Hashable {
            /// Shared series: 0 is the largest value of the split in the chart.
            /// Each bar's own: 0 is each bar's largest value.
            case named(rank: Int)
            /// Ordered (M25-04): a value's place among all `steps` of its split's order,
            /// 0 the first (the shortest focal range), whichever values the chart has.
            case ordered(step: Int, steps: Int)
            case other
            case unknown
        }
        /// The split value's key (shared series and ordered), a rank's id (each bar's own,
        /// `SplitSummary.rankId(_:)`), or `SplitSummary.otherId` or `unknownId`.
        public let id: String
        public let kind: Kind
        /// The value's name, the rank's ("Most used"), or the Other or Unknown label.
        public let label: String
        /// Photos of this series in the chart as counted now (with the range): 0 is
        /// listed dimmed, which only happens between the ticks of a drag.
        public let total: Int
    }

    /// One bar's photos of one series, with the value it stands for.
    public struct Segment: Sendable, Hashable {
        /// The series it is drawn in: its colour and its place in the stack.
        public let series: String
        public let kind: Series.Kind
        /// The split value: the series' own with shared series, this bar's value of
        /// that rank with each bar's own; `nil` for Other and Unknown, and for a rank
        /// this bar has no value for.
        public let key: String?
        /// The value's name, or the Other or Unknown label: for the name inside the
        /// segment, the hover readout and VoiceOver.
        public let label: String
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
    /// The series id of a rank of each bar's own: 0 is "Most used".
    public static func rankId(_ rank: Int) -> String { "\u{0}rank\(rank)" }
    /// Named series: the app has four colours that are not grey.
    public static let namedLimit = 4

    public let split: Split
    /// Which values are named: from the statistic and the split (`Statistic.splitRule`).
    public let rule: Split.Rule
    /// The legend, in stack order: named largest first, then Other, then Unknown.
    public let series: [Series]
    /// Each chart row's segments, by row key, in stack order: every series, empty ones included.
    public let segments: [String: [Segment]]
    /// Each list row's "mostly" line, by row key; none for an empty row.
    public let mostly: [String: Mostly]
    /// Each list row's photos by split value (`nil`: none), for combining rows (the card's fold).
    private let listCells: [String: [String?: Int]]
    /// M28-01: each of the statistic's groups' photos by split value, for a row the list lists
    /// on its own while the chart folds it, and the items "Smaller items" opens into.
    private let itemCells: [String: [String?: Int]]
    private let timeline: Bool
    /// The statistic as summarised, for naming a value on its own row (M21-00a).
    private let statistic: Statistic
    private let chartKeys: Set<String>
    private let listKeys: Set<String>

    /// - Parameters:
    ///   - statistic: the statistic as summarised (Years by month for a short range).
    ///   - summary: its summary, drawn as bars: a split chart is always bars.
    ///   - counts: `Statistics.splitCounts` with the same dimension and filters.
    ///   - order: `Statistics.seriesOrder` for shared series, counted when the range was
    ///     last committed. Each bar's own does not use it.
    public init(statistic: Statistic, summary: StatisticSummary, counts: [SplitCount], order: SeriesOrder, split: Split) {
        self.split = split
        rule = statistic.splitRule(split)
        timeline = statistic.fillsYearGaps
        chartKeys = Set(summary.chartRows.map(\.key))
        // M28-01: the list as 1.3.0 folds it, which a share card's fold is made from. The
        // screen's list differs only by an item listed rather than folded alone, which
        // `strip(for:)` and `mostlyLine(for:)` read from its own photos.
        listKeys = Set(summary.cardListRows.map(\.key))

        // Each chart row's and list row's photos by split value, as the summary folds them.
        var chartCells: [String: [String?: Int]] = [:]
        var listCells: [String: [String?: Int]] = [:]
        var itemCells: [String: [String?: Int]] = [:]
        let mapping = Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys)
        for count in counts where !count.isUnknown {
            guard let row = mapping.chart(count.key) else { continue }
            chartCells[row, default: [:]][count.splitKey, default: 0] += count.value
            listCells[mapping.list(row), default: [:]][count.splitKey, default: 0] += count.value
            itemCells[count.key, default: [:]][count.splitKey, default: 0] += count.value
        }
        self.listCells = listCells
        self.itemCells = itemCells

        let rows = summary.chartRows.map(\.key)
        switch rule {
        case .sharedSeries:
            (series, segments) = Self.shared(rows: rows, cells: chartCells, order: order, split: split)
        case .eachBarsOwn:
            (series, segments) = Self.eachBarsOwn(rows: rows, cells: chartCells, split: split, statistic: statistic)
        case .ordered:
            (series, segments) = Self.ordered(rows: rows, cells: chartCells, split: split)
        }

        var mostly: [String: Mostly] = [:]
        for row in summary.cardListRows {
            if let line = Self.mostly(listCells[row.key] ?? [:], split: split, row: row.key, statistic: statistic) { mostly[row.key] = line }
        }
        self.mostly = mostly
        self.statistic = statistic
    }

    /// Shared series: the order's four largest values, a series each; every other known value is Other.
    private static func shared(rows: [String], cells: [String: [String?: Int]], order: SeriesOrder, split: Split)
        -> ([Series], [String: [Segment]]) {
        let named = order.values.prefix(namedLimit).map(\.key)
        let namedSet = Set(named)
        func seriesId(_ splitKey: String?) -> String {
            guard let splitKey else { return unknownId }
            return namedSet.contains(splitKey) ? splitKey : otherId
        }
        var ids = named
        if order.values.count > namedLimit { ids.append(otherId) }
        if order.unknown > 0 { ids.append(unknownId) }
        // A value or unknown the order missed (a scan between the two queries, or a
        // range moved since the order was counted) still has a place.
        let missed = Set(cells.values.flatMap(\.keys).map(seriesId)).subtracting(ids)
        for id in [otherId, unknownId] where missed.contains(id) { ids.append(id) }

        var byRow: [String: [String: Int]] = [:]
        var totals: [String: Int] = [:]
        for (row, values) in cells {
            for (key, value) in values {
                byRow[row, default: [:]][seriesId(key), default: 0] += value
                totals[seriesId(key), default: 0] += value
            }
        }
        let series = ids.map { id in
            let (kind, label) = describe(id, named: named, split: split)
            return Series(id: id, kind: kind, label: label, total: totals[id] ?? 0)
        }
        let segments = Dictionary(uniqueKeysWithValues: rows.map { row in
            (row, series.map { series in
                Segment(series: series.id, kind: series.kind, key: namedSet.contains(series.id) ? series.id : nil,
                        label: series.label, value: byRow[row]?[series.id] ?? 0)
            })
        })
        return (series, segments)
    }

    /// Each bar's own: each bar's four largest known values, by rank; the rest of its known values are Other.
    private static func eachBarsOwn(rows: [String], cells: [String: [String?: Int]], split: Split, statistic: Statistic)
        -> ([Series], [String: [Segment]]) {
        var ranked: [String: [(key: String, value: Int)]] = [:]
        var other: [String: Int] = [:]
        var unknown: [String: Int] = [:]
        for row in rows {
            let known = largestFirst(cells[row] ?? [:])
            ranked[row] = Array(known.prefix(namedLimit))
            other[row] = known.dropFirst(namedLimit).reduce(0) { $0 + $1.value }
            unknown[row] = cells[row]?[nil] ?? 0
        }
        // Only the ranks some bar actually has, then Other and Unknown if some bar has them.
        let ranks = ranked.values.map(\.count).max() ?? 0
        var ids = (0..<ranks).map(rankId)
        if other.values.contains(where: { $0 > 0 }) { ids.append(otherId) }
        if unknown.values.contains(where: { $0 > 0 }) { ids.append(unknownId) }
        var segments: [String: [Segment]] = [:]
        var totals: [String: Int] = [:]
        for row in rows {
            segments[row] = ids.map { id in
                let segment: Segment
                switch id {
                case otherId: segment = Segment(series: id, kind: .other, key: nil, label: split.otherLabel, value: other[row] ?? 0)
                case unknownId: segment = Segment(series: id, kind: .unknown, key: nil, label: split.unknownLabel, value: unknown[row] ?? 0)
                default:
                    let rank = ids.firstIndex(of: id) ?? 0
                    let value = ranked[row].flatMap { rank < $0.count ? $0[rank] : nil }
                    segment = Segment(series: id, kind: .named(rank: rank), key: value?.key,
                                      label: value.map { split.label(for: $0.key, onRow: row, of: statistic) } ?? rankLabels(rank),
                                      value: value?.value ?? 0)
                }
                totals[id, default: 0] += segment.value
                return segment
            }
        }
        let series = ids.map { id in
            let (kind, label) = describe(id, named: (0..<ranks).map(rankId), split: split)
            return Series(id: id, kind: kind, label: kind == .other || kind == .unknown ? label : rankLabels(ids.firstIndex(of: id) ?? 0),
                          total: totals[id] ?? 0)
        }
        return (series, segments)
    }

    /// Ordered (M25-04): every value with photos in the chart, in the split's order, then
    /// Unknown. A value outside the order (none today) goes after the ordered ones, by key.
    private static func ordered(rows: [String], cells: [String: [String?: Int]], split: Split)
        -> ([Series], [String: [Segment]]) {
        var totals: [String?: Int] = [:]
        for values in cells.values { for (key, value) in values { totals[key, default: 0] += value } }
        let order = split.orderedKeys
        let present = totals.compactMap { key, value in key.flatMap { value > 0 ? $0 : nil } }
        let ranked = present.filter(order.contains).sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }
            + present.filter { !order.contains($0) }.sorted { Array($0.utf8).lexicographicallyPrecedes($1.utf8) }
        var series = ranked.map { key in
            // M33-04: phones and tablets in a Stops down split are one more value, in the grey of Other.
            key == ApertureScale.phoneKey && split.id == Dimension.stopsDownSplit.id
                ? Series(id: key, kind: .other, label: split.label(for: key), total: totals[key] ?? 0)
                : Series(id: key, kind: .ordered(step: order.firstIndex(of: key) ?? order.count - 1, steps: order.count),
                         label: split.label(for: key), total: totals[key] ?? 0)
        }
        if (totals[nil] ?? 0) > 0 { series.append(Series(id: unknownId, kind: .unknown, label: split.unknownLabel, total: totals[nil] ?? 0)) }
        let segments = Dictionary(uniqueKeysWithValues: rows.map { row in
            (row, series.map { series in
                let key = series.kind == .unknown ? nil : series.id
                return Segment(series: series.id, kind: series.kind, key: key, label: series.label, value: cells[row]?[key] ?? 0)
            })
        })
        return (series, segments)
    }

    private static func rankLabels(_ rank: Int) -> String { Split.rankLabels[min(rank, Split.rankLabels.count - 1)] }

    private static func describe(_ id: String, named: [String], split: Split) -> (Series.Kind, String) {
        switch id {
        case otherId: (.other, split.otherLabel)
        case unknownId: (.unknown, split.unknownLabel)
        default: (.named(rank: named.firstIndex(of: id) ?? 0), split.label(for: id))
        }
    }

    /// Known values, largest first, ties in SQLite's text order (by bytes), as the series order has them.
    private static func largestFirst(_ cells: [String?: Int]) -> [(key: String, value: Int)] {
        cells.compactMap { key, value in key.flatMap { value > 0 ? (key: $0, value: value) : nil } }
            .sorted { $0.value != $1.value ? $0.value > $1.value : Array($0.key.utf8).lexicographicallyPrecedes($1.key.utf8) }
    }

    /// No photo of the chart has a value for the split (M20-05): every segment is Unknown.
    public var nothingToSplit: Bool {
        series.contains { $0.total > 0 } && series.allSatisfy { $0.kind == .unknown || $0.total == 0 }
    }

    /// A bar's segments in stack order; none for a row of another summary.
    public func segments(for row: SummaryRow) -> [Segment] { segments[row.key] ?? [] }

    /// A list row's segments, for its strip (M20-01): its bar's, or for a list row the
    /// chart draws as several bars (the timelines' "Smaller items"), their sums by series.
    public func listSegments(for row: SummaryRow) -> [Segment] { listSegments(combining: [row.key]) }

    /// M28-01: the strip of a row of the screen's list, or of an item "Smaller items" opens
    /// into: a bar's own segments; the list's "Smaller items" as `listSegments(for:)`; an item
    /// the chart folds, its own photos by the bar's rule, as its bar would have them (each bar's
    /// own: its own four largest values by rank). Every series of the legend, empty ones included.
    public func strip(for row: SummaryRow) -> [Segment] {
        if row.isOther { return listSegments(for: row) }
        if let own = segments[row.key] { return own }
        return itemSegments(itemCells[row.key] ?? [:], row: row.key)
    }

    /// M28-01: the "mostly" line of a row of the screen's list, or of an item "Smaller items"
    /// opens into, from its own photos; `nil` for a row with none.
    public func mostlyLine(for row: SummaryRow) -> Mostly? {
        if let line = mostly[row.key] { return line }
        guard !row.isOther, let cells = itemCells[row.key] else { return nil }
        return Self.mostly(cells, split: split, row: row.key, statistic: statistic)
    }

    /// One group's photos as segments of the legend's series, by the chart's rule.
    private func itemSegments(_ cells: [String?: Int], row: String) -> [Segment] {
        switch rule {
        case .sharedSeries:
            let named = Set(series.filter { if case .named = $0.kind { true } else { false } }.map(\.id))
            var values: [String: Int] = [:]
            for (key, value) in cells {
                let id = key.map { named.contains($0) ? $0 : Self.otherId } ?? Self.unknownId
                values[id, default: 0] += value
            }
            return series.map { series in
                Segment(series: series.id, kind: series.kind, key: named.contains(series.id) ? series.id : nil,
                        label: series.label, value: values[series.id] ?? 0)
            }
        case .ordered:
            return series.map { series in
                let key = series.kind == .unknown ? nil : series.id
                return Segment(series: series.id, kind: series.kind, key: key, label: series.label, value: cells[key] ?? 0)
            }
        case .eachBarsOwn:
            let known = Self.largestFirst(cells)
            let ranks = series.filter { if case .named = $0.kind { true } else { false } }.count
            let other = known.dropFirst(ranks).reduce(0) { $0 + $1.value }
            return series.map { series in
                switch series.kind {
                case .other: return Segment(series: series.id, kind: .other, key: nil, label: split.otherLabel, value: other)
                case .unknown: return Segment(series: series.id, kind: .unknown, key: nil, label: split.unknownLabel, value: cells[nil] ?? 0)
                case .named(let rank), .ordered(let rank, _):
                    let value = rank < known.count ? known[rank] : nil
                    return Segment(series: series.id, kind: series.kind, key: value?.key,
                                   label: value.map { split.label(for: $0.key, onRow: row, of: statistic) } ?? Self.rankLabels(rank),
                                   value: value?.value ?? 0)
                }
            }
        }
    }

    /// The strip of several list rows taken together (M20-06), such as the rows a share
    /// card folds into "Smaller items": their segments summed by series.
    public func listSegments(combining listRowKeys: [String]) -> [Segment] {
        if listRowKeys.count == 1, let own = segments[listRowKeys[0]] { return own }
        let mapping = Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys)
        let wanted = Set(listRowKeys)
        var values: [String: Int] = [:]
        for (bar, segments) in segments where wanted.contains(mapping.list(bar)) {
            for segment in segments { values[segment.series, default: 0] += segment.value }
        }
        return series.map { series in
            Segment(series: series.id, kind: series.kind, key: rule != .eachBarsOwn && series.kind != .other && series.kind != .unknown ? series.id : nil,
                    label: series.label, value: values[series.id] ?? 0)
        }
    }

    /// The "mostly" line of several list rows taken together, such as the rows a
    /// share card folds into "Smaller items".
    public func mostly(combining listRowKeys: [String]) -> Mostly? {
        var cells: [String?: Int] = [:]
        for key in listRowKeys { cells.merge(listCells[key] ?? [:], uniquingKeysWith: +) }
        // Rows taken together are no one camera: a phone lens keeps its full name.
        return Self.mostly(cells, split: split, row: listRowKeys.count == 1 ? listRowKeys[0] : SummaryRow.otherKey, statistic: statistic)
    }

    /// The list row a statistic group key is counted in, as the summary folds it.
    public func listRow(for groupKey: String) -> String? {
        let mapping = Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys)
        return mapping.chart(groupKey).map(mapping.list)
    }

    /// The chart row (bar) a statistic group key is counted in, as the summary folds it.
    public func chartRow(for groupKey: String) -> String? {
        Self.mapping(timeline: timeline, chartKeys: chartKeys, listKeys: listKeys).chart(groupKey)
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

    /// The row's largest known value, ties as in the stack, so with each bar's own the
    /// "mostly" line names a bar's accent segment.
    private static func mostly(_ cells: [String?: Int], split: Split, row: String, statistic: Statistic) -> Mostly? {
        let total = cells.values.reduce(0, +)
        guard total > 0 else { return nil }
        guard let largest = largestFirst(cells).first else {
            return Mostly(key: nil, label: split.unknownLabel, value: total, share: 1)
        }
        return Mostly(key: largest.key, label: split.label(for: largest.key, onRow: row, of: statistic), value: largest.value,
                      share: Double(largest.value) / Double(total))
    }
}
