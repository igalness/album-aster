import Foundation
import Synchronization

/// Time spent in each phase of a scan, added up per phase name. A scan
/// records into the recorder bound with `ScanPhases.$recorder`; without one,
/// measuring costs a task-local read.
public enum ScanPhases {
    public final class Recorder: Sendable {
        private let storage = Mutex<[(name: String, duration: Duration)]>([])

        public init() {}

        public func add(_ name: String, _ duration: Duration) {
            storage.withLock { phases in
                if let index = phases.firstIndex(where: { $0.name == name }) {
                    phases[index].duration += duration
                } else {
                    phases.append((name, duration))
                }
            }
        }

        /// Phases in the order they first ran.
        public var phases: [(name: String, duration: Duration)] { storage.withLock { $0 } }

        /// One line per phase, in seconds.
        public var report: String {
            phases.map { "\($0.name) \(String(format: "%.2f", Double($0.duration.components.seconds) + Double($0.duration.components.attoseconds) / 1e18)) s" }
                .joined(separator: "\n")
        }
    }

    @TaskLocal public static var recorder: Recorder?

    @discardableResult
    public static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard let recorder else { return try body() }
        let start = ContinuousClock.now
        defer { recorder.add(name, ContinuousClock.now - start) }
        return try body()
    }
}
