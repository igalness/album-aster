/// What a chart groups by. A dimension is data, not code: it names a SQL
/// expression over the `media_item` table (aliased `m`). Adding one never
/// touches importers, the store schema or views.
public struct Dimension: Sendable, Hashable, Identifiable {
    public enum Ordering: Sendable, Hashable {
        /// Largest group first, ties by key.
        case countDescending
        /// By key as text, for timelines such as years.
        case keyAscending
        /// By key as a number, for focal lengths.
        case numericAscending
        /// In this order, for buckets such as focal ranges. Keys not listed
        /// follow in text order.
        case fixed([String])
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
    /// A SQL condition limiting which items the dimension covers at all.
    /// Items outside it are left out, not counted as unknown.
    public let inclusion: String?
    /// M32-04: a key whose items are counted by the same query but left out of the chart and
    /// its totals, for a line under it (Apertures with all lenses: phones and tablets).
    public let leftOutKey: String?
    /// M33-05: the same key worked out once per group of photos that share its inputs, for a
    /// key that costs a call into Swift per photo (Stops down): the inputs as a select list with
    /// aliases, and the key over those aliases. Counts of photos group by the inputs in SQL
    /// first. `keyExpression` stays the key per photo for every other use.
    public let grouped: Grouped?

    public struct Grouped: Sendable, Hashable {
        /// "m.source_id AS i_source, …".
        public let inputs: String
        /// The aliases, for GROUP BY: "i_source, …".
        public let columns: String
        /// The key over the aliases.
        public let key: String

        public init(inputs: String, columns: String, key: String) {
            self.inputs = inputs
            self.columns = columns
            self.key = key
        }
    }

    public init(
        id: String, name: String, keyExpression: String, unknownKey: String,
        ordering: Ordering, topN: Int? = nil, inclusion: String? = nil, leftOutKey: String? = nil, grouped: Grouped? = nil
    ) {
        self.id = id
        self.name = name
        self.keyExpression = keyExpression
        self.unknownKey = unknownKey
        self.ordering = ordering
        self.topN = topN
        self.inclusion = inclusion
        self.leftOutKey = leftOutKey
        self.grouped = grouped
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
    /// One lens by its clean name (see `Dimension.lensName`). `nil` means every lens.
    public var lens: String?
    /// Whole months, each end optional (M14-02). `nil` is all time: no date condition at all.
    public var dateRange: DateRange?

    public init(sourceIds: Set<Int64>? = nil, mediaKinds: Set<MediaKind> = [.photo], lens: String? = nil,
                dateRange: DateRange? = nil) {
        self.sourceIds = sourceIds
        self.mediaKinds = mediaKinds
        self.lens = lens
        self.dateRange = dateRange
    }
}

extension FilterSet {
    /// "All sources": every source in the store except the sample library,
    /// which is invented data and never mixes with the user's own.
    public static func allSources(in store: MediaStore, mediaKinds: Set<MediaKind> = [.photo]) throws -> FilterSet {
        let ids = try store.sources().filter { $0.kind != SampleSource.kind }.map(\.id)
        return FilterSet(sourceIds: Set(ids), mediaKinds: mediaKinds)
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
