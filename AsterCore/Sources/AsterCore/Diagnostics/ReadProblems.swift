import Foundation
import Synchronization

/// M40-06: reads of the store that failed while a screen was counted. A count that fails is drawn
/// as nothing, so the screen asks here whether nothing means "no photos" or "could not be read".
public final class ReadProblems: Sendable {
    /// The recorder of the count running now, if any.
    @TaskLocal public static var current: ReadProblems?

    private let messages = Mutex<[String]>([])

    public init() {}

    public var isEmpty: Bool { messages.withLock(\.isEmpty) }
    public var descriptions: [String] { messages.withLock { $0 } }

    /// `work`'s value, or `nil` when it throws; then the failure is recorded.
    public static func read<T>(_ work: () throws -> T) -> T? {
        do {
            return try work()
        } catch is CancellationError {
            return nil
        } catch {
            current?.messages.withLock { $0.append("\(error)") }
            return nil
        }
    }
}
