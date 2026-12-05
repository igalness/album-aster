import Foundation

/// M11-01: when a source's first scan is complete, so its statistics can open
/// by themselves. Most sources are complete when their scan ends. Apple Photos
/// is complete when its tile reaches its normal scanned state: pass one, then
/// reading iCloud details from the Photos library file if linked, then pass
/// two (camera details from originals on this Mac) all done.
public struct FirstScanCompletion: Sendable {
    /// Apple Photos first scans whose pass one ended, waiting for the later passes.
    public private(set) var waiting: Set<String> = []

    public init() {}

    /// A scan ended. Returns the source's id when that completes its first scan.
    /// - Parameters:
    ///   - wasFirst: the source had no results before this scan.
    ///   - sourceExists: it has results now (false when cancelled, failed or declined).
    ///   - hasLaterPasses: more passes follow (Apple Photos); completion waits for `settled`.
    public mutating func scanEnded(_ id: String, wasFirst: Bool, sourceExists: Bool, hasLaterPasses: Bool) -> String? {
        waiting.remove(id)
        guard wasFirst, sourceExists else { return nil }
        if hasLaterPasses {
            waiting.insert(id)
            return nil
        }
        return id
    }

    /// The later passes stopped. `normal` is whether the tile shows its normal
    /// scanned state; paused part way it does not, and the wait is dropped,
    /// since the user chose to stop. Returns the id when that completes a first
    /// scan; nothing for passes that ran on their own (a rescan, or iCloud details alone).
    public mutating func settled(_ id: String, normal: Bool) -> String? {
        guard waiting.remove(id) != nil, normal else { return nil }
        return id
    }

    /// Reset or source removed.
    public mutating func forget(_ id: String? = nil) {
        if let id { waiting.remove(id) } else { waiting = [] }
    }

    /// The statistics open by themselves only when nothing else asks for the
    /// user's attention: the sources grid is showing, no sheet or dialog is up,
    /// and no other scan is running.
    public static func opensStatistics(onSourcesScreen: Bool, dialogShowing: Bool, otherScanRunning: Bool) -> Bool {
        onSourcesScreen && !dialogShowing && !otherScanRunning
    }
}

/// M23-02: when a rescan started with a tile's Rescan button is complete, so its
/// statistics can open by themselves, beside `FirstScanCompletion`. A rescan is
/// complete when its scan ends; for Apple Photos when its tile reaches its normal
/// scanned state, all passes done, as for a first scan. The extra condition: it opens
/// only if no statistics screen was opened between pressing Rescan and the scan ending,
/// even if the grid is showing again at the end. The other conditions are
/// `FirstScanCompletion.opensStatistics`, unchanged.
///
/// Never for a rescan started anywhere else (Command-R on the statistics screen), a
/// scan that failed or was cancelled, or passes that run on their own.
public struct RescanCompletion: Sendable {
    /// Rescans started from a tile and not ended, with no statistics screen opened since.
    public private(set) var started: Set<String> = []
    /// Apple Photos rescans from a tile whose pass one ended, waiting for the later passes.
    public private(set) var waiting: Set<String> = []

    public init() {}

    /// The tile's Rescan button started a scan of `id`.
    public mutating func startedFromTile(_ id: String) {
        waiting.remove(id)
        started.insert(id)
    }

    /// A statistics screen opened, any source's: no rescan running now opens by itself.
    public mutating func statisticsOpened() {
        started = []
        waiting = []
    }

    /// The user cancelled the scan of `id`.
    public mutating func cancelled(_ id: String) {
        started.remove(id)
        waiting.remove(id)
    }

    /// A scan of `id` ended. Returns the id when that completes a rescan started from its tile.
    /// - Parameters:
    ///   - succeeded: it ended with results, not failed or cancelled.
    ///   - hasLaterPasses: more passes follow (Apple Photos); completion waits for `settled`.
    public mutating func scanEnded(_ id: String, succeeded: Bool, hasLaterPasses: Bool) -> String? {
        waiting.remove(id)
        guard started.remove(id) != nil, succeeded else { return nil }
        if hasLaterPasses {
            waiting.insert(id)
            return nil
        }
        return id
    }

    /// The later passes stopped; `normal` is whether the tile shows its normal scanned
    /// state (paused part way it does not, and the wait is dropped). Returns the id when
    /// that completes a rescan from its tile; nothing for passes that ran on their own.
    public mutating func settled(_ id: String, normal: Bool) -> String? {
        guard waiting.remove(id) != nil, normal else { return nil }
        return id
    }

    /// Reset or source removed.
    public mutating func forget(_ id: String? = nil) {
        if let id {
            started.remove(id)
            waiting.remove(id)
        } else {
            started = []
            waiting = []
        }
    }
}
