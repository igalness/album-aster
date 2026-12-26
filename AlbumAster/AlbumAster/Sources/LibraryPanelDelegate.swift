import AppKit
import Foundation

/// Enables items in an open dialog by name (M9-01), and turns away a wrong
/// pick with a message inside the dialog, which stays open.
final class LibraryPanelDelegate: NSObject, NSOpenSavePanelDelegate, Sendable {
    private let matches: @Sendable (URL) -> Bool
    private let wrongPick: @Sendable (URL) -> String

    init(matches: @escaping @Sendable (URL) -> Bool, wrongPick: @escaping @Sendable (URL) -> String) {
        self.matches = matches
        self.wrongPick = wrongPick
    }

    /// The library by its name; ordinary folders too, so the user can move around.
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        if matches(url) { return true }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard !matches(url) else { return }
        throw NSError(domain: "AlbumAster", code: 1, userInfo: [NSLocalizedDescriptionKey: wrongPick(url)])
    }
}
