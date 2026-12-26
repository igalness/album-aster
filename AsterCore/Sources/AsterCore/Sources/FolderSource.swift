import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// What a folder scan saw.
public struct FolderScanSummary: Sendable, Hashable {
    /// Image and video files found, twins included.
    public var mediaFiles = 0
    /// Files whose header was read because they are new or changed.
    public var filesRead = 0
    /// Files left unread because their size and modification date match the last scan.
    public var filesReused = 0
    /// RAW files with a same-named JPEG beside them, counted once.
    public var rawJPEGPairs = 0
    public var videos = 0
    /// Image files ImageIO could not read.
    public var unreadable = 0
    /// Items kept from the last scan because their subfolder could not be listed (M40-01).
    public var keptUnlisted = 0
}

public enum FolderError: Error, Equatable, Sendable {
    /// The folder is missing (its drive may not be connected) or may not be read.
    case cannotBeListed
}

/// Any folder of image and video files, with all its subfolders. Read-only:
/// only file headers are read, and no file is modified, moved or copied.
///
/// M40-01: a folder that cannot be listed fails the scan, so an earlier import stays as it
/// was; it never counts as empty. A subfolder that cannot be listed keeps the items it had
/// at the last scan, and the rest of the folder is read.
public struct FolderSource: LibrarySource {
    public static let kind = "folder"

    public let folder: URL
    /// The last scan's items by source item ID; files whose size and
    /// modification date are unchanged are taken from here without reading.
    public let previous: [String: MediaItem]

    public init(folder: URL, previous: [String: MediaItem] = [:]) {
        self.folder = folder
        self.previous = previous
    }

    public var displayName: String { folder.lastPathComponent }
    public var location: String { folder.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/") }

    /// The items this folder's last import left in `store`, for an incremental rescan.
    public static func previousItems(in store: MediaStore, folder: URL) throws -> [String: MediaItem] {
        let location = FolderSource(folder: folder).location
        guard let record = try store.sources().first(where: { $0.kind == kind && $0.location == location }) else { return [:] }
        return Dictionary(try store.items(inSource: record.id).map { ($0.sourceItemId, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func scan(_ emit: (MediaItem) throws -> Void) throws -> FolderScanSummary {
        try scan(expectedTotal: { _ in }, emit)
    }

    public func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> FolderScanSummary {
        var summary = FolderScanSummary()
        let (groups, unlisted) = try mediaGroups()
        summary.mediaFiles = groups.reduce(0) { $0 + $1.files.count }
        try expectedTotal(groups.count)
        for group in groups {
            // M33-01: a photo read before 1.5.0 has no maximum aperture row: read once more.
            if let cached = previous[group.id], cached.attributes[Self.stampKey] == .text(group.stamp),
               cached.kind != .photo || MaximumAperture.wasRead(cached) {
                summary.filesReused += group.files.count
                if cached.kind == .video { summary.videos += 1 }
                if group.twin != nil { summary.rawJPEGPairs += 1 }
                try emit(cached)
                continue
            }
            summary.filesRead += group.files.count
            var item: MediaItem
            if group.isVideo {
                item = Self.videoItem(at: group.primary.url, id: group.id)
                summary.videos += 1
            } else if let read = FileHeaderReader.item(at: group.primary.url, id: group.id)
                        ?? group.twin.flatMap({ FileHeaderReader.item(at: $0.url, id: group.id) }) {
                item = read
            } else {
                summary.unreadable += 1
                continue
            }
            if let twin = group.twin {
                summary.rawJPEGPairs += 1
                item.attributes["folder.twin"] = .text(twin.relativePath)
            }
            item.attributes[Self.stampKey] = .text(group.stamp)
            CountryLookup.shared.fillCountry(&item)
            try emit(item)
        }
        if !unlisted.isEmpty {
            let read = Set(groups.map(\.id))
            for (id, item) in previous where !read.contains(id) && unlisted.contains(where: { id.hasPrefix($0 + "/") }) {
                summary.keptUnlisted += 1
                if item.kind == .video { summary.videos += 1 }
                try emit(item)
            }
        }
        // Its drive may have gone while it was read: what is missing then is not deleted.
        try checkListable()
        return summary
    }

    // MARK: files

    static let stampKey = "folder.stamp"

    struct File {
        let url: URL
        let relativePath: String
        let size: Int
        let modified: Date
    }

    /// One item's files: a single image or video, or a RAW with its JPEG twin.
    struct Group {
        let primary: File
        let twin: File?
        let isVideo: Bool
        var id: String { primary.relativePath }
        var files: [File] { [primary] + (twin.map { [$0] } ?? []) }
        /// Size and modification date of every file, to spot changes on rescan.
        var stamp: String {
            files.map { "\($0.relativePath):\($0.size):\($0.modified.timeIntervalSince1970)" }.joined(separator: "|")
        }
    }

    /// Throws unless the folder itself can be listed.
    private func checkListable() throws {
        guard let directory = opendir(folder.path(percentEncoded: false)) else { throw FolderError.cannotBeListed }
        closedir(directory)
    }

    /// The media files, grouped, and the subfolders that could not be listed (relative paths).
    func mediaGroups() throws -> (groups: [Group], unlisted: [String]) {
        try checkListable()
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let base = folder.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/") + "/"
        func relativePath(_ url: URL) -> String {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
        }
        var unlisted: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, _ in
                unlisted.append(relativePath(url).trimmingSuffix("/"))
                return true
            }
        ) else { throw FolderError.cannotBeListed }
        var files: [(file: File, video: Bool, raw: Bool)] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            let video = Self.isVideoFile(url)
            guard video || FileHeaderReader.isImageFile(url) else { continue }
            files.append((File(url: url, relativePath: relativePath(url), size: values?.fileSize ?? 0,
                               modified: values?.contentModificationDate ?? .distantPast), video, FileHeaderReader.isRAWFile(url)))
        }
        files.sort { $0.file.relativePath < $1.file.relativePath }

        // A RAW and a JPEG with the same name in the same folder are one photo.
        func stem(_ file: File) -> String { (file.relativePath as NSString).deletingPathExtension.lowercased() }
        let rawStems = Set(files.filter(\.raw).map { stem($0.file) })
        var twins: [String: File] = [:]
        for entry in files where !entry.raw && !entry.video && rawStems.contains(stem(entry.file))
            && ["jpg", "jpeg"].contains(entry.file.url.pathExtension.lowercased()) {
            twins[stem(entry.file)] = entry.file
        }
        var groups: [Group] = []
        var pairedStems: Set<String> = []
        for entry in files {
            let key = stem(entry.file)
            if entry.raw {
                let twin = pairedStems.contains(key) ? nil : twins[key]
                if twin != nil { pairedStems.insert(key) }
                groups.append(Group(primary: entry.file, twin: twin, isVideo: false))
            } else if !entry.video, twins[key]?.relativePath == entry.file.relativePath {
                continue // counted with its RAW
            } else {
                groups.append(Group(primary: entry.file, twin: nil, isVideo: entry.video))
            }
        }
        return (groups, unlisted)
    }

    static func isVideoFile(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    /// A video: its duration and creation date when AVFoundation can read
    /// them, and its file details. An unreadable file is still a video.
    static func videoItem(at url: URL, id: String) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: .video)
        item.fileName = url.lastPathComponent
        item.fileFormat = url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased()
        item.fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let details = VideoDetails.load(url)
        item.duration = details.duration
        item.captureDate = details.creationDate
        return item
    }
}

/// Reads a video's duration and creation date by waiting on AVFoundation's
/// async loading; scans run on a background thread, so blocking it is fine.
private final class VideoDetails: @unchecked Sendable {
    var duration: Double?
    var creationDate: String?

    static func load(_ url: URL) -> VideoDetails {
        let details = VideoDetails()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let asset = AVURLAsset(url: url)
            if let time = try? await asset.load(.duration), time.isNumeric, time.seconds > 0 {
                details.duration = time.seconds
            }
            if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                details.creationDate = formatter.string(from: date)
            }
            done.signal()
        }
        done.wait()
        return details
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
    }
}
