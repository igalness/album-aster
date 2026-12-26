import AsterCore
import Foundation

/// One scan that is running, as the tile and the statistics screen show it
/// (M10-01): the same status line and counts in both places.
struct ScanActivity: Equatable, Identifiable {
    enum Stop: Equatable {
        case cancelScan(String)
        /// Apple Photos pass two pauses rather than cancels: it resumes where it stopped.
        case pauseCameras
        case cancelICloudDetails
    }

    /// The tile's id: "lightroom", "applePhotos", "sample" or a folder's path.
    let id: String
    let name: String
    let status: String
    /// 0 to 1; `nil` while the total is not known yet.
    let fraction: Double?
    let stop: Stop
    /// The results grow while it runs (a first scan, or Apple Photos pass
    /// two), so what a statistics screen shows is "so far". A rescan replaces
    /// the old results in one go when it ends.
    let isLive: Bool

    var stopTitle: String { stop == .pauseCameras ? "Pause" : "Cancel" }

    // MARK: wording, shared with the tiles

    static func scanningStatus(_ progress: ImportProgress?, kind: Library.Kind) -> String {
        guard let progress else { return kind == .lightroom ? "Copying the catalog…" : "Looking for photos…" }
        let read = progress.itemsRead.formatted()
        if let total = progress.expectedTotal { return "Reading · \(read) of \(total.formatted()) items" }
        return "Reading · \(read) items"
    }

    static func applePhotosStatus(_ progress: ImportProgress?) -> String {
        progress == nil ? "Asking for access, then reading the library…" : "Reading dates and places…"
    }

    static let camerasStatus = "Years and countries ready · reading cameras"
    static let iCloudDetailsStatus = "Reading camera details from the Photos library…"
    static let sampleStatus = "Making the sample library…"
    /// M40-02: Remove waits for a scan that is writing.
    static func removingStatus(waits: Bool) -> String { waits ? "Removing · waits for the scan to end" : "Removing…" }

    /// Pass two's progress: photos tried of all photos.
    static func camerasFraction(_ coverage: ApplePhotosHeaderPass.Coverage) -> Double {
        let tried = coverage.read + coverage.notLocal + coverage.failed + coverage.fromLibrary
        return coverage.photos > 0 ? Double(tried) / Double(coverage.photos) : 1
    }
}

extension Library {
    /// What is scanning for a statistics screen: one source by its store id,
    /// or `nil` for All sources, which counts every source but the sample.
    func activities(for sourceId: Int64?) -> [ScanActivity] {
        var list: [ScanActivity] = []
        let limited = photosAccess == .limited ? "Selected photos only · " : ""
        for state in all {
            if let sourceId {
                guard state.record?.id == sourceId else { continue }
            } else if state.kind == .sample {
                continue
            }
            let first = firstScans.contains(state.id)
            switch (state.kind, state.phase) {
            case (.applePhotos, .scanning(let progress)):
                list.append(ScanActivity(id: state.id, name: state.name, status: limited + ScanActivity.applePhotosStatus(progress),
                                         fraction: progress?.fraction, stop: .cancelScan(state.id), isLive: first))
            case (.sample, .scanning(let progress)):
                list.append(ScanActivity(id: state.id, name: state.name, status: ScanActivity.sampleStatus,
                                         fraction: progress?.fraction, stop: .cancelScan(state.id), isLive: first))
            case (_, .scanning(let progress)):
                list.append(ScanActivity(id: state.id, name: state.name, status: ScanActivity.scanningStatus(progress, kind: state.kind),
                                         fraction: progress?.fraction, stop: .cancelScan(state.id), isLive: first))
            case (.applePhotos, _) where readingICloudDetails:
                list.append(ScanActivity(id: state.id, name: state.name, status: ScanActivity.iCloudDetailsStatus,
                                         fraction: nil, stop: .cancelICloudDetails, isLive: false))
            case (.applePhotos, _) where headerPass.status == .running && state.record != nil:
                list.append(ScanActivity(id: state.id, name: state.name, status: limited + ScanActivity.camerasStatus,
                                         fraction: ScanActivity.camerasFraction(headerPass.coverage), stop: .pauseCameras, isLive: true))
            default:
                break
            }
        }
        return list
    }

    func stop(_ activity: ScanActivity) {
        switch activity.stop {
        case .cancelScan(let id): cancelScan(id)
        case .pauseCameras: pauseHeaderPass()
        case .cancelICloudDetails: cancelICloudDetails()
        }
    }
}

#if DEBUG
/// The first `limit` items of a source: a first scan part way, for rendered screens.
struct PartialSource<Base: LibrarySource>: LibrarySource {
    static var kind: String { Base.kind }
    let base: Base
    let limit: Int
    init(_ base: Base, limit: Int) {
        self.base = base
        self.limit = limit
    }
    var displayName: String { base.displayName }
    var location: String { base.location }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        var count = 0
        _ = try base.scan { item in
            guard count < limit else { return }
            count += 1
            try emit(item)
        }
        return count
    }
}

/// A source that hands over its items slowly (`-slowSample`), so a UI test
/// can watch a first scan fill the charts in. Debug builds only.
struct SlowSource<Base: LibrarySource>: LibrarySource {
    static var kind: String { Base.kind }
    let base: Base
    /// Seconds per item.
    var delay = 0.004
    init(_ base: Base, delay: Double = 0.004) {
        self.base = base
        self.delay = delay
    }
    var displayName: String { base.displayName }
    var location: String { base.location }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Base.ScanSummary {
        try scan(expectedTotal: { _ in }, emit)
    }

    func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> Base.ScanSummary {
        try base.scan(expectedTotal: expectedTotal) { item in
            Thread.sleep(forTimeInterval: delay)
            try emit(item)
        }
    }
}
#endif
