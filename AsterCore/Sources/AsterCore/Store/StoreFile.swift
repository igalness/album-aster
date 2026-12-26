import Foundation
import GRDB

/// M40-03: the store's file when it cannot be opened.
public enum StoreFile {
    /// Whether `error` says the file itself is damaged, rather than that it could not be reached
    /// or written (no permission, no free space).
    public static func isDamaged(_ error: Error) -> Bool {
        guard let code = (error as? DatabaseError)?.resultCode else { return false }
        return code == .SQLITE_NOTADB || code == .SQLITE_CORRUPT
    }

    /// Renames the store at `path`, with its `-wal` and `-shm`, so a new one can be made in its
    /// place. Nothing is deleted. Returns where it went.
    @discardableResult
    public static func setAside(path: String, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = (path as NSString).deletingPathExtension + " (damaged \(formatter.string(from: now))"
        var aside = base + ").sqlite"
        var number = 2
        while fm.fileExists(atPath: aside) {
            aside = base + " \(number)).sqlite"
            number += 1
        }
        // The log and index first: a new store must never open beside the old one's.
        for suffix in ["-wal", "-shm", ""] where fm.fileExists(atPath: path + suffix) {
            try fm.moveItem(atPath: path + suffix, toPath: aside + suffix)
        }
        return URL(filePath: aside)
    }
}
