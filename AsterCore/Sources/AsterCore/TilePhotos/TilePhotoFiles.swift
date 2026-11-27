import CoreGraphics
import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers

/// The saved set of tile photos (M15-03): small JPEGs in the app's Caches
/// folder, one folder per source named by its store ID, `1.jpg` to `3.jpg`.
/// Nothing else is kept, and nothing leaves this Mac.
public struct TilePhotoFiles: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// `Tile Photos` in the app's Caches folder (inside the sandbox container).
    public static var standard: TilePhotoFiles {
        TilePhotoFiles(root: URL.cachesDirectory.appending(path: "Tile Photos", directoryHint: .isDirectory))
    }

    private func folder(_ sourceId: Int64) -> URL { root.appending(path: String(sourceId), directoryHint: .isDirectory) }

    /// The source's saved photos, in stack order; none when it has no saved set.
    public func saved(for sourceId: Int64) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(sourceId).path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") }
            .sorted { (Int($0.dropLast(4)) ?? 0) < (Int($1.dropLast(4)) ?? 0) }
            .map { folder(sourceId).appending(path: $0) }
    }

    /// Sources that have a saved set.
    public var sourceIds: [Int64] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).compactMap(Int64.init).sorted()
    }

    /// Nothing saved at all: the folder is gone or empty.
    public var isEmpty: Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).isEmpty
    }

    /// Replaces a source's saved set with `photos` as a whole: they are written
    /// beside it first, so a failed write leaves the old set as it was.
    public func replace(_ photos: [Data], for sourceId: Int64) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let incoming = root.appending(path: ".incoming-\(sourceId)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        do {
            for (index, photo) in photos.enumerated() {
                try photo.write(to: incoming.appending(path: "\(index + 1).jpg"))
            }
            try? fm.removeItem(at: folder(sourceId))
            try fm.moveItem(at: incoming, to: folder(sourceId))
        } catch {
            try? fm.removeItem(at: incoming)
            throw error
        }
    }

    /// Deletes one source's saved photos: the source was removed, or no longer has two usable photos.
    public func remove(_ sourceId: Int64) {
        try? FileManager.default.removeItem(at: folder(sourceId))
    }

    /// Deletes every saved photo: Reset, or the Settings switch turned off.
    public func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Deletes the saved photos of any source not in `sourceIds`, and anything half written.
    public func prune(keeping sourceIds: Set<Int64>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            if let id = Int64(name), sourceIds.contains(id) { continue }
            try? FileManager.default.removeItem(at: root.appending(path: name))
        }
    }
}

/// Small JPEG thumbnails made with ImageIO (M15-03).
public enum TileThumbnail {
    /// Pixels on the long edge: 240 points at 2x, about twice what a print in the stack needs.
    public static let longEdge = 480
    static let quality = 0.82

    /// The picture at `url` as a JPEG, its long edge `longEdge` or the
    /// original's if smaller, upright. An embedded preview is used when it is
    /// large enough. `nil` when the file is missing or not a picture.
    public static func jpeg(contentsOf url: URL, longEdge: Int = longEdge) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? longEdge
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? longEdge
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longEdge, max(width, height)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // An embedded preview smaller than asked: make it from the full picture instead.
        if max(image.width, image.height) < min(longEdge, max(width, height)) * 3 / 4 {
            var always = options
            always[kCGImageSourceCreateThumbnailFromImageAlways] = true
            if let full = CGImageSourceCreateThumbnailAtIndex(source, 0, always as CFDictionary) { image = full }
        }
        return jpeg(image)
    }

    /// `image` as a JPEG, as it is.
    public static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// Reads one photo from each group (M15-03).
public enum TilePhotoPicker {
    /// For each group, the first candidate `read` can make a thumbnail of;
    /// a group with none is left out. In group order.
    public static func read(_ groups: [[TilePhotoCandidate]], shouldStop: () -> Bool = { false },
                            with read: (TilePhotoCandidate) -> Data?) -> [Data] {
        var photos: [Data] = []
        for group in groups {
            for candidate in group {
                if shouldStop() { return photos }
                if let photo = read(candidate) {
                    photos.append(photo)
                    break
                }
            }
        }
        return photos
    }
}

/// A Lightroom library's own previews (M15-01): the grid thumbnails Lightroom
/// keeps in `previews/`, listed in `previews.db` by the catalog's local
/// document ID. Read-only: both databases are opened so they are never written.
public struct LightroomPreviews {
    let accountFolder: URL

    public init(library: URL) throws {
        accountFolder = try LightroomLibrary.locate(library).accountFolder
    }

    /// The preview to use for each item (by its `fullDocId`) that has one on
    /// disk: the smallest of at least `TileThumbnail.longEdge` pixels on its long
    /// side, else the largest there is.
    public func previewURLs(for fullDocIds: [String]) -> [String: URL] {
        guard !fullDocIds.isEmpty else { return [:] }
        let catalog = accountFolder.appending(path: LightroomLibrary.catalogName)
        let previews = accountFolder.appending(path: "previews.db")
        guard FileManager.default.fileExists(atPath: previews.path) else { return [:] }
        // The catalog runs in WAL mode: immutable never writes beside it, but cannot see the
        // last minutes' changes. A photo added since has no match, so another one is tried.
        guard let localIds = try? Self.readOnly(catalog, immutable: true).read({ db in
            try Row.fetchAll(db, sql: "SELECT fullDocId, localDocId FROM docs WHERE fullDocId IN (\(Self.marks(fullDocIds.count)))",
                             arguments: StatementArguments(fullDocIds))
        }) else { return [:] }
        let byLocal = Dictionary(localIds.map { (Int64($0[1] as Int64), $0[0] as String) }, uniquingKeysWith: { a, _ in a })
        guard !byLocal.isEmpty, let rows = try? Self.readOnly(previews, immutable: false).read({ db in
            try Row.fetchAll(db, sql: """
                SELECT CAST(localAssetId AS INTEGER), longSide, path FROM RenditionPath
                WHERE CAST(localAssetId AS INTEGER) IN (\(Self.marks(byLocal.count)))
                """, arguments: StatementArguments(Array(byLocal.keys)))
        }) else { return [:] }
        var found: [String: (side: Double, url: URL)] = [:]
        let wanted = Double(TileThumbnail.longEdge)
        for row in rows {
            guard let fullDocId = byLocal[row[0]], let url = resolve(row[2]),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            let side: Double = row[1]
            if let current = found[fullDocId] {
                let better = side >= wanted ? (current.side < wanted || side < current.side) : (current.side < wanted && side > current.side)
                guard better else { continue }
            }
            found[fullDocId] = (side, url)
        }
        return found.mapValues(\.url)
    }

    /// The stored path is absolute, from wherever the library was when Lightroom
    /// wrote it: read the part after the account folder's name inside this library.
    func resolve(_ stored: String) -> URL? {
        let marker = "/" + accountFolder.lastPathComponent + "/"
        guard let range = stored.range(of: marker, options: .backwards) else { return nil }
        let relative = String(stored[range.upperBound...])
        guard !relative.isEmpty, !relative.split(separator: "/").contains("..") else { return nil }
        return accountFolder.appending(path: relative)
    }

    private static func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }

    private static func readOnly(_ url: URL, immutable: Bool) throws -> DatabaseQueue {
        var config = Configuration()
        config.readonly = true
        // GRDB opens a file URL as given, so the flags ride on the URI.
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = "file"
        components.queryItems = [URLQueryItem(name: "mode", value: "ro")] + (immutable ? [URLQueryItem(name: "immutable", value: "1")] : [])
        return try DatabaseQueue(path: components.string!, configuration: config)
    }
}
