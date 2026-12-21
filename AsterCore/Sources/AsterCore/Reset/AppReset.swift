import Foundation

/// "Reset Album Aster" (M6-04): forgets everything the app keeps on this Mac
/// and touches nothing else.
///
/// Goes: every source and all scan data in the store, the saved tile photos,
/// and every stored setting (saved folder and library permissions, appearance choices, chart
/// choices). Stays: everything in any library or folder, which the app never
/// writes to, and the macOS Photos permission, which only the user can
/// change in System Settings.
public enum AppReset {
    /// Empties `store` and removes the defaults domain `domain` (the app's
    /// bundle identifier for the standard defaults, or a suite name).
    /// `tilePhotos`: the saved tile photos (M15-03), all deleted.
    public static func run(store: MediaStore, defaults: UserDefaults, domain: String, tilePhotos: TilePhotoFiles? = nil) throws {
        tilePhotos?.removeAll()
        try store.removeAllSources()
        defaults.removePersistentDomain(forName: domain)
    }
}

extension MediaStore {
    /// Deletes every source and everything imported from them, then compacts
    /// the file so the deleted data does not linger on disk.
    public func removeAllSources() throws {
        defer { maximums.changed() }
        try writer.write { db in try db.execute(sql: "DELETE FROM source") }
        try writer.writeWithoutTransaction { db in try db.execute(sql: "VACUUM") }
    }
}
