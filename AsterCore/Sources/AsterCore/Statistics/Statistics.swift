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
        var conditions: [String] = []
        var arguments: [any DatabaseValueConvertible] = []
        if let sourceIds = filters.sourceIds {
            conditions.append("m.source_id IN (\(placeholders(sourceIds.count)))")
            arguments += sourceIds.sorted().map { $0 as any DatabaseValueConvertible }
        }
        conditions.append("m.media_kind IN (\(placeholders(filters.mediaKinds.count)))")
        arguments += filters.mediaKinds.map(\.rawValue).sorted().map { $0 as any DatabaseValueConvertible }
        if let lens = filters.lens {
            conditions.append("aster_lens(m.lens) = ?")
            arguments.append(lens)
        }
        if let inclusion = dimension.inclusion {
            conditions.append("(\(inclusion))")
        }

        let order = switch dimension.ordering {
        case .countDescending: "value DESC, key"
        case .keyAscending, .fixed: "key"
        case .numericAscending: "CAST(key AS REAL), key"
        }
        let sql = """
            SELECT COALESCE(\(dimension.keyExpression), ?) AS key, \(measure.aggregate) AS value
            FROM media_item m
            WHERE \(conditions.joined(separator: " AND "))
            GROUP BY key
            ORDER BY key = ?, \(order)
            """
        let all: [any DatabaseValueConvertible] = [dimension.unknownKey] + arguments + [dimension.unknownKey]
        let groups = try store.writer.read { db in
            try Row.fetchAll(db, sql: sql, arguments: StatementArguments(all)).map { row in
                let key: String = row["key"]
                return GroupCount(key: key, value: row["value"] ?? 0, isUnknown: key == dimension.unknownKey)
            }
        }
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

    /// For each lens, the clean brand of the cameras that took most of its
    /// photos, so a lens is drawn in its camera brand's colour.
    /// Clean brands, largest first, over every real source: the order brand
    /// colours are handed out in. The sample library takes part only when
    /// it is the only source, so it never shifts the colours of real brands.
    public func brandOrder() throws -> [String] {
        let real = try FilterSet.allSources(in: store)
        let filters = real.sourceIds?.isEmpty == false ? real : FilterSet()
        return try groupedCounts(.brand, filters: filters).filter { !$0.isUnknown }.map(\.key)
    }

    public func lensBrands(filters: FilterSet = FilterSet()) throws -> [String: String] {
        var conditions = ["aster_lens(m.lens) IS NOT NULL"]
        var arguments: [any DatabaseValueConvertible] = []
        if let sourceIds = filters.sourceIds {
            conditions.append("m.source_id IN (\(placeholders(sourceIds.count)))")
            arguments += sourceIds.sorted().map { $0 as any DatabaseValueConvertible }
        }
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
    /// included). `nil` when none of its photos has both.
    public func cropFactor(forLens lens: String, filters: FilterSet = FilterSet()) throws -> Double? {
        var conditions = ["aster_lens(m.lens) = ?", "m.focal_length > 0"]
        var arguments: [any DatabaseValueConvertible] = [lens]
        if let sourceIds = filters.sourceIds {
            conditions.append("m.source_id IN (\(placeholders(sourceIds.count)))")
            arguments += sourceIds.sorted().map { $0 as any DatabaseValueConvertible }
        }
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
