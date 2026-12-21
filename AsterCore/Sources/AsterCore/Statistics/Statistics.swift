import GRDB

/// One bar or slice: a group key and its measured value.
public struct GroupCount: Sendable, Hashable {
    public let key: String
    public let value: Double
    /// True for the group holding items with no value for the dimension.
    public let isUnknown: Bool
}

/// Answers grouped queries from the store. Knows nothing about any source.
public struct Statistics: Sendable {
    public let store: MediaStore

    public init(store: MediaStore) {
        self.store = store
    }

    /// Groups items matching `filters` by `dimension` and applies `measure`
    /// to each group. Items with no value land in the dimension's unknown
    /// group, which is always last.
    public func groupedCounts(
        _ dimension: Dimension,
        measure: Measure = .itemCount,
        filters: FilterSet = FilterSet()
    ) throws -> [GroupCount] {
        try ensureMaximums(dimension)
        let query = groupedQuery(dimension, measure: measure, filters: filters)
        let groups = try store.writer.read { db in try Self.fetchGroups(db, query, dimension: dimension) }
        return Self.fixedOrder(groups, dimension)
    }

    /// M33-02: a count on Stops down reads the store's maxima: worked out first if a write
    /// happened since they last were (once after a scan, and when the store opens).
    func ensureMaximums(_ dimensions: Dimension...) throws {
        if dimensions.contains(where: \.needsMaximums) { try store.maximums.ensure(store) }
    }

    /// The same query as `groupedCounts`, the same SQL and the same rows, as an access that
    /// stops when its task is cancelled (M24-03), as `cancellableSplitCounts` does for splits:
    /// Over time counted ahead reads Years' groups with it. Throws `CancellationError` when cancelled.
    public func cancellableGroupedCounts(
        _ dimension: Dimension,
        measure: Measure = .itemCount,
        filters: FilterSet = FilterSet()
    ) async throws -> [GroupCount] {
        try ensureMaximums(dimension)
        let query = groupedQuery(dimension, measure: measure, filters: filters)
        let groups = try await store.writer.read { db in try Self.fetchGroups(db, query, dimension: dimension) }
        return Self.fixedOrder(groups, dimension)
    }

    private struct GroupedQuery: Sendable {
        let sql: String
        let arguments: StatementArguments
    }

    private func groupedQuery(_ dimension: Dimension, measure: Measure, filters: FilterSet) -> GroupedQuery {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds, .lens, .dateRange])
        if let inclusion = dimension.inclusion {
            conditions.append("(\(inclusion))")
        }

        let order = switch dimension.ordering {
        case .countDescending: "value DESC, key"
        case .keyAscending, .fixed: "key"
        case .numericAscending: "CAST(key AS REAL), key"
        }
        var sql = """
            SELECT COALESCE(\(dimension.keyExpression), ?) AS key, \(measure.aggregate) AS value
            FROM media_item m
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY key
            ORDER BY key = ?, \(order)
            """
        // M33-05: a key worked out per group of photos sharing its inputs, not per photo.
        if let grouped = dimension.grouped, measure == .itemCount {
            sql = """
                SELECT COALESCE(\(grouped.key), ?) AS key, SUM(n) AS value
                FROM (SELECT \(grouped.inputs), COUNT(*) AS n FROM media_item m
                      WHERE \(conditions.joined(separator: " AND ")) GROUP BY \(grouped.columns))
                GROUP BY key
                ORDER BY key = ?, \(order)
                """
        }
        let all: [any DatabaseValueConvertible] = [dimension.unknownKey] + arguments + [dimension.unknownKey]
        return GroupedQuery(sql: sql, arguments: StatementArguments(all))
    }

    private static func fetchGroups(_ db: Database, _ query: GroupedQuery, dimension: Dimension) throws -> [GroupCount] {
        try Row.fetchAll(db, sql: query.sql, arguments: query.arguments).map { row in
            let key: String = row["key"]
            return GroupCount(key: key, value: row["value"] ?? 0, isUnknown: key == dimension.unknownKey)
        }
    }

    /// Buckets such as focal ranges in their fixed order; any other dimension as given.
    static func fixedOrder(_ groups: [GroupCount], _ dimension: Dimension) -> [GroupCount] {
        guard case .fixed(let order) = dimension.ordering else { return groups }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return groups.enumerated().sorted { a, b in
            if a.element.isUnknown != b.element.isUnknown { return b.element.isUnknown }
            let ra = rank[a.element.key] ?? order.count, rb = rank[b.element.key] ?? order.count
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    private func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    /// The parts of a `FilterSet` a query honours.
    enum Part { case sources, mediaKinds, lens, dateRange }

    /// SQL conditions over `media_item m` for `parts` of `filters`, with their arguments.
    func sqlConditions(_ filters: FilterSet, _ parts: Set<Part>) -> ([String], [any DatabaseValueConvertible]) {
        var conditions: [String] = []
        var arguments: [any DatabaseValueConvertible] = []
        if parts.contains(.sources), let sourceIds = filters.sourceIds {
            conditions.append("m.source_id IN (\(placeholders(sourceIds.count)))")
            arguments += sourceIds.sorted().map { $0 as any DatabaseValueConvertible }
        }
        if parts.contains(.mediaKinds) {
            conditions.append("m.media_kind IN (\(placeholders(filters.mediaKinds.count)))")
            arguments += filters.mediaKinds.map(\.rawValue).sorted().map { $0 as any DatabaseValueConvertible }
        }
        if parts.contains(.lens), let lens = filters.lens {
            conditions.append("aster_lens(m.lens) = ?")
            arguments.append(lens)
        }
        if parts.contains(.dateRange), let range = filters.dateRange {
            let condition = range.condition()
            conditions.append(condition.sql)
            arguments += condition.arguments.map { $0 as any DatabaseValueConvertible }
        }
        return (conditions, arguments)
    }

    /// Photos per month for the date range's track (M14-02), ignoring the
    /// filters' lens and range, so the track never changes while the handles
    /// move. The track starts in January of the first year on the Years axis;
    /// dated photos before it are counted as `earlier`, by the same rule
    /// Years folds them into "Earlier" with.
    public func monthHistogram(filters: FilterSet = FilterSet()) throws -> MonthHistogram {
        let (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds])
        let sql = """
            SELECT \(Dimension.monthKeyExpression) AS month, COUNT(*) AS n
            FROM media_item m \(conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "))
            GROUP BY month
            """
        var counts: [Month: Int] = [:]
        var undated = 0
        try store.writer.read { db in
            for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
                let n: Int = row["n"]
                if let key: String = row["month"], let month = Month(key: key) {
                    counts[month, default: 0] += n
                } else {
                    undated += n
                }
            }
        }
        guard let oldest = counts.keys.min(), let newest = counts.keys.max() else {
            return MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: undated)
        }
        let years = Dictionary(grouping: counts, by: { $0.key.year }).map { (year: $0.key, count: $0.value.reduce(0) { $0 + $1.value }) }
        let start = Month(year: AxisTails.firstYear(years) ?? oldest.year, month: 1)
        let earlier = counts.filter { $0.key < start }.reduce(0) { $0 + $1.value }
        return MonthHistogram(counts: counts, start: start, end: newest, earlier: earlier, undated: undated)
    }

    /// Clean brands, largest first, over every real source: the order brand
    /// colours are handed out in. The sample library takes part only when
    /// it is the only source, so it never shifts the colours of real brands.
    public func brandOrder() throws -> [String] {
        let real = try FilterSet.allSources(in: store)
        let filters = real.sourceIds?.isEmpty == false ? real : FilterSet()
        return try groupedCounts(.brand, filters: filters).filter { !$0.isUnknown }.map(\.key)
    }

    /// For each lens, the clean brand of the cameras that took most of its
    /// photos, so a lens is drawn in its camera brand's colour.
    /// Honours the sources and the date range of `filters`.
    public func lensBrands(filters: FilterSet = FilterSet()) throws -> [String: String] {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .dateRange])
        conditions.insert("aster_lens(m.lens) IS NOT NULL", at: 0)
        let sql = """
            SELECT aster_lens(m.lens) AS lens, aster_brand(m.make_raw, m.model_raw) AS brand, COUNT(*) AS n
            FROM media_item m WHERE \(conditions.joined(separator: " AND ")) AND brand IS NOT NULL
            GROUP BY lens, brand ORDER BY lens, n DESC, brand
            """
        return try store.writer.read { db in
            var brands: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
                let lens: String = row["lens"]
                if brands[lens] == nil { brands[lens] = row["brand"] }
            }
            return brands
        }
    }

    /// The crop factor a lens was used at: the median of its photos' 35mm
    /// equivalent over the focal length as shot (derived equivalents
    /// included). `nil` when none of its photos has both. Honours the sources
    /// and the date range of `filters`.
    public func cropFactor(forLens lens: String, filters: FilterSet = FilterSet()) throws -> Double? {
        let (parts, partArguments) = sqlConditions(filters, [.sources, .dateRange])
        let conditions = ["aster_lens(m.lens) = ?", "m.focal_length > 0"] + parts
        let arguments: [any DatabaseValueConvertible] = [lens] + partArguments
        let sql = """
            SELECT aster_focal35(m.make_raw, m.model_raw, m.focal_length, m.focal_length_35) / m.focal_length AS ratio
            FROM media_item m WHERE \(conditions.joined(separator: " AND ")) AND ratio IS NOT NULL
            ORDER BY ratio
            """
        let ratios = try store.writer.read { db in try Double.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) }
        guard !ratios.isEmpty else { return nil }
        let middle = ratios.count / 2
        return ratios.count.isMultiple(of: 2) ? (ratios[middle - 1] + ratios[middle]) / 2 : ratios[middle]
    }
}
