import Foundation

/// What the user picked in an open dialog or dropped on the window (M9-01).
///
/// Libraries are recognised by name, not by file type: macOS reports a
/// Lightroom library as a dynamic type of its own (`dyn.ah62d4qmuhk2x45dwrvy0e6xbsm6u`,
/// a package and a directory), which no type made from the extension matches,
/// so a type filter greys the library out. The contents are checked after the
/// pick, so a wrong item gets a message instead of a scan that fails.
public enum LibraryPick {
    public static let lightroomExtension = "lrlibrary"
    public static let photosExtension = "photoslibrary"
    /// The names macOS gives the libraries in `~/Pictures`.
    public static let lightroomLibraryName = "Lightroom Library.lrlibrary"
    public static let photosLibraryName = "Photos Library.photoslibrary"

    public enum Problem: Error, Equatable, Sendable {
        /// The name does not end in `.lrlibrary`.
        case notALightroomLibrary(name: String)
        /// A `.lrlibrary` without an account folder holding `Managed Catalog.mcat`.
        case noLightroomCatalog(name: String)
        /// The name does not end in `.photoslibrary`.
        case notAPhotosLibrary(name: String)
        /// A `.photoslibrary` without `database/Photos.sqlite`.
        case noPhotosDatabase(name: String)
    }

    /// True when the name ends in `.lrlibrary`, in any case, after at least one other character.
    public static func isLightroomLibrary(_ url: URL) -> Bool { hasExtension(url, lightroomExtension) }

    /// True when the name ends in `.photoslibrary`, in any case, after at least one other character.
    public static func isPhotosLibrary(_ url: URL) -> Bool { hasExtension(url, photosExtension) }

    static func hasExtension(_ url: URL, _ ext: String) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let suffix = "." + ext
        return name.hasSuffix(suffix) && name.count > suffix.count
    }

    /// Nil when `url` is a Lightroom library Album Aster can read.
    public static func checkLightroom(_ url: URL) -> Problem? {
        let name = url.lastPathComponent
        guard isLightroomLibrary(url) else { return .notALightroomLibrary(name: name) }
        guard (try? LightroomLibrary.locate(url)) != nil else { return .noLightroomCatalog(name: name) }
        return nil
    }

    /// Nil when `url` is a Photos library with a database to read camera details from.
    public static func checkPhotos(_ url: URL) -> Problem? {
        let name = url.lastPathComponent
        guard isPhotosLibrary(url) else { return .notAPhotosLibrary(name: name) }
        let database = url.appending(path: "database/\(PhotosDatabase.databaseName)")
        guard FileManager.default.fileExists(atPath: database.path) else { return .noPhotosDatabase(name: name) }
        return nil
    }
}
