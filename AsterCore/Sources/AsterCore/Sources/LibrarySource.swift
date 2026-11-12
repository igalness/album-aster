/// A library Album Aster can scan. Adding a source means adding one type that
/// conforms to this protocol; the store, statistics and charts stay untouched.
public protocol LibrarySource {
    /// Whatever the scan wants to report beyond the items, such as skipped counts.
    associatedtype ScanSummary: Sendable

    /// A stable identifier for the kind of source, such as `lightroom`.
    static var kind: String { get }
    /// What the user sees, such as the library's file name.
    var displayName: String { get }
    /// Identifies this library among sources of the same kind, such as its path.
    /// Re-importing the same kind and location replaces the earlier import.
    var location: String { get }

    /// Reads the library and calls `emit` with every item. Must never write to the library.
    func scan(_ emit: (MediaItem) throws -> Void) throws -> ScanSummary

    /// The same, also calling `expectedTotal` once, before the first item, when
    /// the source knows how many items it will emit. Sources that cannot tell
    /// need not implement it.
    func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> ScanSummary
}

extension LibrarySource {
    public func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> ScanSummary {
        try scan(emit)
    }
}

/// How far an import has got.
public struct ImportProgress: Sendable, Hashable {
    public var itemsRead: Int
    /// `nil` when the source cannot say in advance.
    public var expectedTotal: Int?

    public init(itemsRead: Int, expectedTotal: Int?) {
        self.itemsRead = itemsRead
        self.expectedTotal = expectedTotal
    }

    /// 0 to 1, or `nil` without a total.
    public var fraction: Double? {
        guard let expectedTotal, expectedTotal > 0 else { return nil }
        return min(1, Double(itemsRead) / Double(expectedTotal))
    }
}
