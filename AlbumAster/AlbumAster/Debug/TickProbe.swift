#if DEBUG
// Debug builds only.
import Foundation

/// M29-00g: where a range tick's time goes. Off unless a timing run turns it on; then each
/// probed part adds its time and its count, and the tick's steps leave a mark.
@MainActor
enum TickProbe {
    static var on = false
    private(set) static var times: [String: Duration] = [:]
    private(set) static var counts: [String: Int] = [:]
    private(set) static var marks: [String: ContinuousClock.Instant] = [:]

    static func reset() {
        times = [:]
        counts = [:]
        marks = [:]
    }

    static func count(_ name: String) {
        guard on else { return }
        counts[name, default: 0] += 1
    }

    static func mark(_ name: String, at instant: ContinuousClock.Instant = .now) {
        guard on else { return }
        marks[name] = instant
    }

    static func add(_ name: String, _ time: Duration) {
        guard on else { return }
        times[name, default: .zero] += time
        counts[name, default: 0] += 1
    }

    static func measure<T>(_ name: String, _ work: () -> T) -> T {
        guard on else { return work() }
        let start = ContinuousClock.now
        let result = work()
        times[name, default: .zero] += ContinuousClock.now - start
        counts[name, default: 0] += 1
        return result
    }
}
#endif
