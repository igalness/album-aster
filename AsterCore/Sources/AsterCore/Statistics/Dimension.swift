/// What a chart groups by. A dimension is data, not code: it names a SQL
/// expression over the `media_item` table (aliased `m`). Adding one never
/// touches importers, the store schema or views.
public struct Dimension: Sendable, Hashable, Identifiable {
    public enum Ordering: Sendable, Hashable {
        /// Largest group first, ties by key.
        case countDescending
        /// By key, for timelines and ranges.
        case keyAscending
    }

    public let id: String
    public let name: String
    /// A SQL expression giving the group key as text, or NULL when the item
    /// has no value. It may use `m.<column>` or a subquery on `item_attribute`.
    public let keyExpression: String
    /// The key that items with no value are counted under. Always sorted last.
    public let unknownKey: String
    public let ordering: Ordering
    /// How many groups a chart shows before folding the rest into "smaller
    /// items". `nil` shows every group. Applied by the chart layer.
    public let topN: Int?

    public init(id: String, name: String, keyExpression: String, unknownKey: String, ordering: Ordering, topN: Int? = nil) {
        self.id = id
        self.name = name
        self.keyExpression = keyExpression
        self.unknownKey = unknownKey
        self.ordering = ordering
        self.topN = topN
    }
}

/// What a chart counts. `aggregate` is a SQL aggregate over `media_item` rows (aliased `m`).
public struct Measure: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let aggregate: String

    public init(id: String, name: String, aggregate: String) {
        self.id = id
        self.name = name
        self.aggregate = aggregate
    }
}

/// Narrows every statistics query. New filters are new fields here.
public struct FilterSet: Sendable, Hashable {
    /// `nil` means every source ("All sources").
    public var sourceIds: Set<Int64>?
    /// 1.0.0 charts count photos only.
    public var mediaKinds: Set<MediaKind>

    public init(sourceIds: Set<Int64>? = nil, mediaKinds: Set<MediaKind> = [.photo]) {
        self.sourceIds = sourceIds
        self.mediaKinds = mediaKinds
    }
}

/// Registered dimensions and measures, looked up by id.
public struct DimensionRegistry: Sendable {
    public private(set) var dimensions: [Dimension] = []
    public private(set) var measures: [Measure] = []

    public init() {}

    /// Adds a dimension, replacing any with the same id.
    public mutating func register(_ dimension: Dimension) {
        dimensions.removeAll { $0.id == dimension.id }
        dimensions.append(dimension)
    }

    /// Adds a measure, replacing any with the same id.
    public mutating func register(_ measure: Measure) {
        measures.removeAll { $0.id == measure.id }
        measures.append(measure)
    }

    public func dimension(_ id: String) -> Dimension? { dimensions.first { $0.id == id } }
    public func measure(_ id: String) -> Measure? { measures.first { $0.id == id } }

    /// Everything Album Aster ships with.
    public static var standard: DimensionRegistry {
        var registry = DimensionRegistry()
        Dimension.builtIn.forEach { registry.register($0) }
        Measure.builtIn.forEach { registry.register($0) }
        return registry
    }
}
