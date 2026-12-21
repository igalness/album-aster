import CoreLocation
import Foundation
import GRDB
import AppKit
import Photos

/// The system photo library through PhotoKit. Read-only: nothing here
/// changes the library, and originals that are only in iCloud are never
/// downloaded (network access is off for every request).
public enum PhotoKitLibrary {
    public enum Access: Sendable, Equatable {
        case notDetermined, denied, limited, full
    }

    public static var access: Access { access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    /// Shows the macOS Photos permission prompt the first time.
    public static func requestAccess() async -> Access {
        access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    private static func access(_ status: PHAuthorizationStatus) -> Access {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// Pass one: every image and video asset with what PhotoKit knows without
    /// opening its file.
    public static func fetchAssets() -> [PhotoAsset] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PhotoAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video else { return }
            assets.append(photoAsset(asset))
        }
        return assets
    }

    static func photoAsset(_ asset: PHAsset) -> PhotoAsset {
        var flags: Set<PhotoAsset.Flag> = []
        let subtypes = asset.mediaSubtypes
        if subtypes.contains(.photoLive) { flags.insert(.livePhoto) }
        if subtypes.contains(.photoDepthEffect) { flags.insert(.portrait) }
        if subtypes.contains(.photoPanorama) { flags.insert(.panorama) }
        if subtypes.contains(.photoHDR) { flags.insert(.hdr) }
        if subtypes.contains(.photoScreenshot) { flags.insert(.screenshot) }
        if asset.burstIdentifier != nil { flags.insert(.burst) }
        let coordinate = asset.location?.coordinate
        return PhotoAsset(
            id: asset.localIdentifier, kind: asset.mediaType == .video ? .video : .photo,
            creationDate: asset.creationDate, modificationDate: asset.modificationDate,
            latitude: coordinate?.latitude, longitude: coordinate?.longitude,
            width: asset.pixelWidth, height: asset.pixelHeight,
            duration: asset.mediaType == .video ? asset.duration : nil,
            isFavorite: asset.isFavorite, flags: flags
        )
    }

    public enum HeaderResult: Sendable {
        case header(MediaItem)
        /// The original is in iCloud only.
        case notLocal
        case failed
    }

    /// Pass two for a batch: the header of each photo's original, read from
    /// the bytes Photos hands over for it. Never downloads. Call off the main thread.
    public static func readHeaders(ids: [String]) -> [String: HeaderResult] {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        let options = PHImageRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        options.isSynchronous = true
        var results: [String: HeaderResult] = [:]
        assets.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            var outcome = HeaderResult.failed
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let data, var item = FileHeaderReader.item(data: data, id: id) {
                    item.fileName = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo })?.originalFilename
                    outcome = .header(item)
                } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                    outcome = .notLocal
                }
            }
            results[id] = outcome
        }
        for id in ids where results[id] == nil { results[id] = .failed }
        return results
    }

    /// A tile photo (M15-03): the picture Photos keeps on this Mac for the
    /// asset, as a small JPEG. Network access is off, so a photo whose original
    /// is in iCloud is never downloaded; Photos' own local preview of it is used
    /// when there is one. A hidden asset is never returned, even one hidden
    /// after the scan. `nil` when nothing is on this Mac. Call off the main thread.
    public static func tileThumbnail(id: String, longEdge: Int = TileThumbnail.longEdge) -> Data? {
        let fetch = PHFetchOptions()
        fetch.includeHiddenAssets = false
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: fetch).firstObject,
              asset.mediaType == .image, !asset.mediaSubtypes.contains(.photoScreenshot) else { return nil }
        let size = CGSize(width: longEdge, height: longEdge)
        for delivery in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let options = PHImageRequestOptions()
            options.deliveryMode = delivery
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            options.isSynchronous = true
            var picture: CGImage?
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, _ in
                picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            if let picture, let jpeg = TileThumbnail.jpeg(picture) { return jpeg }
        }
        return nil
    }
}

/// Pass two over a whole library, in batches written back as they finish so
/// charts fill in. Stops between batches when asked; the next run carries on
/// with whatever still needs a header, so quitting and relaunching resumes.
public enum ApplePhotosHeaderPass {
    public struct Progress: Sendable, Hashable {
        public var done = 0
        public var total = 0
        public var notLocal = 0
        public var failed = 0

        public init(done: Int = 0, total: Int = 0, notLocal: Int = 0, failed: Int = 0) {
            self.done = done
            self.total = total
            self.notLocal = notLocal
            self.failed = failed
        }
    }

    public static let batchSize = 200

    /// Reads headers for every photo of `sourceId` that needs one.
    /// `shouldStop` is checked between batches; `progress` hears each batch.
    /// M33-01: `rereadsOlder` (a scan the user started) reads once more the photos read before
    /// 1.5.0, for their maximum aperture and lens specification.
    @discardableResult
    public static func run(
        store: MediaStore, sourceId: Int64, rereadsOlder: Bool = false,
        readHeaders: ([String]) -> [String: PhotoKitLibrary.HeaderResult] = PhotoKitLibrary.readHeaders,
        shouldStop: () -> Bool = { false },
        progress: (Progress) -> Void = { _ in }
    ) throws -> Progress {
        let pending = try store.items(inSource: sourceId).filter { ApplePhotosHeader.needsHeader($0, rereadsOlder: rereadsOlder) }
        var state = Progress(total: pending.count)
        progress(state)
        var index = 0
        while index < pending.count, !shouldStop() {
            let batch = Array(pending[index..<min(index + batchSize, pending.count)])
            let results = readHeaders(batch.map(\.sourceItemId))
            let updated = batch.map { item -> MediaItem in
                let readBefore = ApplePhotosHeader.state(of: item) == .read
                switch results[item.sourceItemId] ?? .failed {
                case .header(let header): return ApplePhotosHeader.merge(header: header, into: item)
                case .notLocal where readBefore, .failed where readBefore:
                    return ApplePhotosHeader.keepOlderRead(item)
                case .notLocal:
                    state.notLocal += 1
                    return ApplePhotosHeader.markNotLocal(item)
                case .failed:
                    state.failed += 1
                    return ApplePhotosHeader.markFailed(item)
                }
            }
            try store.replaceItems(updated, inSource: sourceId)
            index += batch.count
            state.done = index
            progress(state)
        }
        return state
    }

    /// How many photos still have no header, and how many of those are in iCloud only.
    public static func remaining(store: MediaStore, sourceId: Int64) throws -> (pending: Int, notLocal: Int) {
        let counts = try coverage(store: store, sourceId: sourceId)
        return (counts.pending + counts.notLocal, counts.notLocal)
    }

    /// Photos of a source by header state, counted in SQL.
    public struct Coverage: Sendable, Hashable {
        public var read = 0
        /// Not tried yet.
        public var pending = 0
        /// Original in iCloud only: not read, not downloaded.
        public var notLocal = 0
        public var failed = 0
        /// Camera details from the Photos library's database instead of the file.
        public var fromLibrary = 0
        public var photos: Int { read + pending + notLocal + failed + fromLibrary }
        /// Photos with camera details, from either route.
        public var withDetails: Int { read + fromLibrary }

        public init(read: Int = 0, pending: Int = 0, notLocal: Int = 0, failed: Int = 0, fromLibrary: Int = 0) {
            self.fromLibrary = fromLibrary
            self.read = read
            self.pending = pending
            self.notLocal = notLocal
            self.failed = failed
        }
    }

    public static func coverage(store: MediaStore, sourceId: Int64) throws -> Coverage {
        try store.writer.read { db in
            var coverage = Coverage()
            let rows = try Row.fetchAll(db, sql: """
                SELECT a.value AS state, COUNT(*) AS n FROM media_item m
                LEFT JOIN item_attribute a ON a.item_id = m.id AND a.key = ?
                WHERE m.source_id = ? AND m.media_kind = 'photo' GROUP BY a.value
                """, arguments: [ApplePhotosHeader.stateKey, sourceId])
            for row in rows {
                let n: Int = row["n"]
                switch (row["state"] as String?).flatMap(ApplePhotosHeader.State.init) {
                case .read: coverage.read += n
                case .notLocal: coverage.notLocal += n
                case .failed: coverage.failed += n
                case .library: coverage.fromLibrary += n
                case nil: coverage.pending += n
                }
            }
            return coverage
        }
    }
}

/// The M3-04 measurement: library size, pass-one time, and the header read
/// for a sample of photos spread across the library.
public enum PhotoKitMeasurement {
    public static func run(sample: Int = 500) -> String {
        var lines: [String] = []
        let clock = ContinuousClock()
        var assets: [PhotoAsset] = []
        let fetch = clock.measure { assets = PhotoKitLibrary.fetchAssets() }
        let photos = assets.filter { $0.kind == .photo && !$0.flags.contains(.screenshot) }
        let screenshots = assets.filter { $0.flags.contains(.screenshot) }.count
        let videos = assets.filter { $0.kind == .video }.count
        var items: [MediaItem] = []
        let map = clock.measure { items = assets.map { $0.passOneItem(cached: nil) } }
        lines.append("access: \(PhotoKitLibrary.access)")
        lines.append("assets: \(assets.count) (photos \(photos.count), screenshots \(screenshots), videos \(videos))")
        lines.append("with location: \(assets.filter { $0.latitude != nil }.count), with a country after lookup: \(items.filter { $0.countryName != nil }.count)")
        lines.append("pass one: fetch \(fetch), map and country lookup \(map)")

        let step = max(1, photos.count / max(1, sample))
        let ids = stride(from: 0, to: photos.count, by: step).prefix(sample).map { photos[$0].id }
        var results: [String: PhotoKitLibrary.HeaderResult] = [:]
        let read = clock.measure {
            for start in stride(from: 0, to: ids.count, by: 100) {
                results.merge(PhotoKitLibrary.readHeaders(ids: Array(ids[start..<min(start + 100, ids.count)]))) { a, _ in a }
            }
        }
        var local = 0, notLocal = 0, failed = 0, withCamera = 0, withLens = 0, withFocal = 0
        for result in results.values {
            switch result {
            case .header(let item):
                local += 1
                if item.modelRaw != nil { withCamera += 1 }
                if item.lens != nil { withLens += 1 }
                if item.focalLength != nil { withFocal += 1 }
            case .notLocal: notLocal += 1
            case .failed: failed += 1
            }
        }
        let seconds = Double(read.components.seconds) + Double(read.components.attoseconds) / 1e18
        lines.append("header sample: \(ids.count) photos in \(String(format: "%.2f", seconds)) s (\(String(format: "%.1f", seconds / Double(max(1, ids.count)) * 1000)) ms each)")
        lines.append("  original on this Mac: \(local), in iCloud only: \(notLocal), failed: \(failed)")
        lines.append("  of those read: camera \(withCamera), lens \(withLens), focal length \(withFocal)")
        if ids.count > 0 {
            let projected = seconds / Double(ids.count) * Double(photos.count)
            lines.append("projected full header pass for \(photos.count) photos: \(Int(projected)) s")
            lines.append("projected originals on this Mac: about \(Int(Double(local) / Double(ids.count) * Double(photos.count)))")
        }
        return lines.joined(separator: "\n")
    }
}
