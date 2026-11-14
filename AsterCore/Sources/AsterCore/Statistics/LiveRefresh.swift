import Foundation

/// When an open statistics screen re-counts while a scan runs (M10-01): at
/// most once per interval, with one trailing refresh for changes inside it,
/// and always once more when the scan ends.
public struct RefreshThrottle: Sendable {
    public enum Decision: Sendable, Equatable {
        /// Refresh now.
        case now
        /// Refresh after this wait; later changes until then are covered by it.
        case after(Duration)
        /// A refresh is already waiting and will include this change.
        case alreadyScheduled
    }

    public let interval: Duration
    private var lastRefresh: ContinuousClock.Instant?
    /// A trailing refresh is waiting.
    public private(set) var isScheduled = false

    public init(interval: Duration = .seconds(2)) {
        self.interval = interval
    }

    /// The data changed at `now`.
    public mutating func changed(at now: ContinuousClock.Instant) -> Decision {
        if isScheduled { return .alreadyScheduled }
        if let lastRefresh, now - lastRefresh < interval {
            isScheduled = true
            return .after(interval - (now - lastRefresh))
        }
        lastRefresh = now
        return .now
    }

    /// The trailing refresh from `.after` ran.
    public mutating func scheduledRefreshRan(at now: ContinuousClock.Instant) {
        isScheduled = false
        lastRefresh = now
    }

    /// The scan ended: refresh now whatever the interval says, and drop a
    /// waiting refresh, which this one covers.
    public mutating func scanEnded(at now: ContinuousClock.Instant) -> Decision {
        isScheduled = false
        lastRefresh = now
        return .now
    }
}

/// The statistics counted per source (M5-02), so opening one is instant.
/// `nil` is All sources. Each entry remembers the scan generation it was
/// counted in, and is never served once a scan has changed the numbers: not
/// after a later scan finished, and not while a scan feeding it is running.
public struct StatisticsCache<Value> {
    private var entries: [Int64?: (value: Value, generation: Int)] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// The results for `id` if they are still current. `live` says a scan that
    /// changes these numbers as it goes is running; such results are dropped.
    public mutating func cached(_ id: Int64?, generation: Int, live: Bool) -> Value? {
        // A newer generation means a scan finished since: everything is stale.
        if entries.values.contains(where: { $0.generation != generation }) { entries = [:] }
        if live { entries[id] = nil }
        return entries[id]?.value
    }

    public mutating func store(_ value: Value, for id: Int64?, generation: Int) {
        entries[id] = (value, generation)
    }

    /// A scan ended: forget everything except the open screen's results,
    /// which reload in place and so count as current.
    public mutating func scanEnded(generation: Int, keeping open: Int64??) {
        guard let open, let kept = entries[open] else {
            entries = [:]
            return
        }
        entries = [open: (kept.value, generation)]
    }

    public mutating func removeAll() { entries = [:] }
}
