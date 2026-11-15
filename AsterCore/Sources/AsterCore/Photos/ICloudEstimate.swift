import Foundation

/// M11-02: a quick guess, right after pass one, of how many photos have their
/// original in iCloud only. It reads the header of a sample of photos spread
/// across the library, the way pass two does, with network access off, and
/// stops at a time limit. Nothing is written and nothing is downloaded.
public struct ICloudEstimate: Sendable, Hashable {
    /// Photos whose original was on this Mac.
    public var local = 0
    /// Photos whose original is in iCloud only.
    public var notLocal = 0
    /// Photos that could not be read either way; they say nothing about iCloud.
    public var failed = 0

    public init(local: Int = 0, notLocal: Int = 0, failed: Int = 0) {
        self.local = local
        self.notLocal = notLocal
        self.failed = failed
    }

    /// Photos that told us where their original is.
    public var known: Int { local + notLocal }

    /// The share of originals not on this Mac, 0 to 1; 0 when nothing is known.
    public var notLocalShare: Double { known > 0 ? Double(notLocal) / Double(known) : 0 }

    public static let sampleSize = 200
    public static let batchSize = 20
    public static let timeLimit = Duration.seconds(3)

    /// Up to `size` ids spread evenly across `ids`, so old and new photos both count.
    public static func spread(_ ids: [String], size: Int = sampleSize) -> [String] {
        guard ids.count > size, size > 0 else { return ids }
        let step = Double(ids.count) / Double(size)
        return (0..<size).map { ids[Int(Double($0) * step)] }
    }

    /// Reads the sample in small batches and stops once `timeLimit` has passed,
    /// so a library of large local originals still answers within a few seconds.
    public static func run(
        ids: [String],
        readHeaders: ([String]) -> [String: PhotoKitLibrary.HeaderResult] = PhotoKitLibrary.readHeaders,
        timeLimit: Duration = timeLimit,
        clock: some Clock<Duration> = ContinuousClock(),
        shouldStop: () -> Bool = { false }
    ) -> ICloudEstimate {
        let sample = spread(ids)
        let start = clock.now
        var estimate = ICloudEstimate()
        var index = 0
        while index < sample.count, !shouldStop(), start.duration(to: clock.now) < timeLimit {
            let batch = Array(sample[index..<min(index + batchSize, sample.count)])
            let results = readHeaders(batch)
            for id in batch {
                switch results[id] ?? .failed {
                case .header: estimate.local += 1
                case .notLocal: estimate.notLocal += 1
                case .failed: estimate.failed += 1
                }
            }
            index += batch.count
        }
        return estimate
    }
}

/// M11-02: whether to offer the Photos library file in a sheet, unasked, after
/// a first Apple Photos scan.
public enum ICloudSheet {
    /// Offer the file when at least this share of originals is in iCloud only.
    /// One photo in five without camera details visibly changes the camera and
    /// lens charts; below that the tile's "Add iCloud details" is enough.
    public static let threshold = 0.2
    /// Fewer photos than this that answered make no estimate (a tiny library
    /// or one that could not be read): the sheet is not shown.
    public static let minimumKnown = 20

    public static func shows(estimate: ICloudEstimate?, readsDatabase: Bool, isLinked: Bool, declined: Bool) -> Bool {
        guard readsDatabase, !isLinked, !declined, let estimate else { return false }
        guard estimate.notLocal > 0, estimate.known >= minimumKnown else { return false }
        return estimate.notLocalShare >= threshold
    }

    /// Whether to run the estimate at all: it costs a few seconds, so only when
    /// its answer could show the sheet.
    public static func worthEstimating(isFirstScan: Bool, readsDatabase: Bool, isLinked: Bool, declined: Bool) -> Bool {
        isFirstScan && readsDatabase && !isLinked && !declined
    }
}
