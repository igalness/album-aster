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
}
