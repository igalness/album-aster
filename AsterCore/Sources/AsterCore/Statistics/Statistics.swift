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
            conditions.append("m.lens = ?")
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
}
