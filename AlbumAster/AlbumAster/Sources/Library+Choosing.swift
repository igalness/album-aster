import AppKit
import AsterCore
import Foundation
import OSLog

/// Choosing a Lightroom library or a folder, and remembering it.
extension Library {
    /// The user's own Pictures folder. In the sandbox `URL.picturesDirectory`
    /// is the container's, so the real home folder is looked up.
    static var userPictures: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(filePath: home, directoryHint: .isDirectory).appending(path: "Pictures", directoryHint: .isDirectory)
    }

    /// An open dialog for one kind of library: items are enabled by name, not by
    /// file type (M9-01), and libraries stay closed (not browsable).
    static func libraryPanel(title: String, message: String, matches: @escaping @Sendable (URL) -> Bool,
                                     wrongPick: @escaping @Sendable (URL) -> String) -> (NSOpenPanel, LibraryPanelDelegate) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        // A library without its package flag shows as a plain folder; it must still be choosable.
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        let delegate = LibraryPanelDelegate(matches: matches, wrongPick: wrongPick)
        panel.delegate = delegate
        return (panel, delegate)
    }

    /// Shows the open dialog in `~/Pictures`; scans the library the user picks.
    func chooseLightroomLibrary() {
        let (panel, delegate) = Self.libraryPanel(
            title: "Choose your Lightroom library",
            message: "Pick \u{201C}\(LibraryPick.lightroomLibraryName)\u{201D}. Album Aster reads it and never changes it.",
            matches: LibraryPick.isLightroomLibrary,
            wrongPick: { Notice.wrongPick(.notALightroomLibrary(name: $0.lastPathComponent)).message })
        let preselected = Self.userPictures.appending(path: LibraryPick.lightroomLibraryName, directoryHint: .isDirectory)
        panel.directoryURL = FileManager.default.fileExists(atPath: preselected.path) ? preselected : Self.userPictures
        let answer = panel.runModal()
        withExtendedLifetime(delegate) {}
        guard answer == .OK, let url = panel.url else { return }
        openLightroom(url)
    }

    /// Shows the open dialog for a folder of photos; adds and scans it.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Add a folder of photos"
        panel.message = "Pick a folder. Album Aster reads its photos and subfolders and never changes them."
        panel.prompt = "Add Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL.picturesDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    /// Takes something the user picked, dropped or opened with the app: a
    /// Lightroom library or a folder. Keeps a read-only bookmark so later
    /// launches need no dialog, and scans it.
    ///
    /// M19-01: a drop that is a folder only once resolved (a Finder alias or a
    /// symbolic link to one) is that folder. Anything that is neither a library
    /// nor a folder gets a message above the grid and changes no tile: it used
    /// to fail the Lightroom tile, whatever that tile had scanned.
    func open(_ url: URL) {
        let url = (try? URL(resolvingAliasFileAt: url)) ?? url
        if LibraryPick.isPhotosLibrary(url), Self.readsPhotosLibraryDatabase {
            openPhotosLibrary(url)
        } else if LibraryPick.isLightroomLibrary(url) {
            openLightroom(url)
        } else if Self.isFolder(url) {
            addFolder(url)
        } else {
            post(.notALibraryOrFolder)
        }
    }

    /// A folder, by its resource values or, failing those, by the file system.
    private static func isFolder(_ url: URL) -> Bool {
        if let isDirectory = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory { return isDirectory }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Checks the pick first: a wrong one gets a message and changes nothing,
    /// so the library scanned before stays (M9-01).
    private func openLightroom(_ url: URL) {
        if let problem = Self.check(url, LibraryPick.checkLightroom) {
            post(.wrongPick(problem))
            return
        }
        dismissWrongPick()
        // A different library replaces the earlier one.
        let location = LightroomSource(library: url, workingDirectory: url).location
        let current = lightroom.record?.location
            ?? (lightroom.isScanning ? lightroom.url.map { LightroomSource(library: $0, workingDirectory: $0).location } : nil)
        if lightroom.isRemoving || (current != nil && current != location) { replaceLightroom(with: url) } else { connectLightroom(url) }
    }

    private func connectLightroom(_ url: URL) {
        if let data = Self.bookmark(url) { defaults.set(data, forKey: Self.bookmarkKey) }
        lightroom.url = url
        scan(lightroom.id)
    }

    /// M40-02: takes the old library out in the background (after stopping its scan, if one runs),
    /// then connects the new one. Until then the old one stays connected, also if the app quits.
    /// The library picked last wins.
    private func replaceLightroom(with url: URL) {
        let running = nextLightroom != nil
        nextLightroom = url
        guard !running else { return }
        let scan = scanTasks[lightroom.id]
        scan?.cancel()
        Task {
            await scan?.value
            if let old = lightroom.record, !(await removeFromStore(lightroom.id, old.id)) {
                nextLightroom = nil
                return
            }
            // Reset meanwhile: nothing to connect.
            guard let url = nextLightroom else { return }
            nextLightroom = nil
            lightroom = SourceState(id: lightroom.id, kind: .lightroom)
            scanGeneration += 1
            connectLightroom(url)
        }
    }

    private func addFolder(_ url: URL) {
        let id = Self.folderId(url)
        if !folders.contains(where: { $0.id == id }) {
            guard let data = Self.bookmark(url) else { return }
            defaults.set(folderBookmarks() + [data], forKey: Self.folderBookmarksKey)
            folders.append(SourceState(id: id, kind: .folder, url: url))
            refresh()
        }
        scan(id)
    }

    /// Runs a check on a picked or dropped item with access to it.
    static func check(_ url: URL, _ check: (URL) -> LibraryPick.Problem?) -> LibraryPick.Problem? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return check(url)
    }

    func dismissWrongPick() { notices.removeAll { $0.id == Notice.wrongPickId } }

    func folderBookmarks() -> [Data] { defaults.array(forKey: Self.folderBookmarksKey) as? [Data] ?? [] }

    static func folderId(_ url: URL) -> String { FolderSource(folder: url).location }

    static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    /// Where a bookmark pointed when it was made, without resolving it: for a
    /// folder on a drive that is not connected.
    static func bookmarkedURL(_ data: Data) -> URL? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path.map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    func resolve(_ data: Data, refresh: ((Data) -> Void)?) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale, let refresh, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = Self.bookmark(url) { refresh(fresh) }
        }
        return url
    }
}
