import AppKit
import AsterCore
import Foundation
import UniformTypeIdentifiers

/// The app's sources and its local store. Owns scanning: each source scans
/// off the main thread, several at once, and replaces its own items in one
/// transaction when it finishes.
@MainActor @Observable
final class Library {
    enum Phase: Equatable {
        case idle
        case scanning(ImportProgress?)
        case failed(String)
    }

    enum Kind: Equatable {
        case lightroom
        case folder
    }

    /// What one tile shows.
    struct SourceState: Identifiable, Equatable {
        /// "lightroom", or the folder's path.
        let id: String
        let kind: Kind
        /// The library or folder the user picked, if any.
        var url: URL?
        var record: SourceRecord?
        var photoCount = 0
        var videoCount = 0
        var phase = Phase.idle

        var name: String {
            switch kind {
            case .lightroom: "Lightroom"
            case .folder: url?.lastPathComponent ?? record?.name ?? "Folder"
            }
        }

        var isScanning: Bool { if case .scanning = phase { true } else { false } }
    }

    let store: MediaStore
    private(set) var lightroom = SourceState(id: "lightroom", kind: .lightroom)
    private(set) var folders: [SourceState] = []
    private var scanTasks: [String: Task<Void, Never>] = [:]
    /// Bumped after every scan, so open statistics know to reload.
    private(set) var scanGeneration = 0

    static let bookmarkKey = "lightroom.bookmark"
    static let folderBookmarksKey = "folder.bookmarks"
    private let defaults: UserDefaults

    /// Opens the store in the app container and remembers the picked sources.
    convenience init() {
        let folder = URL.applicationSupportDirectory.appending(path: "Album Aster", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A store that cannot open is a broken install; there is nothing to show without it.
        let store = try! MediaStore(path: folder.appending(path: "library.sqlite").path)
        self.init(store: store, defaults: .standard)
    }

    init(store: MediaStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        lightroom.url = (defaults.data(forKey: Self.bookmarkKey)).flatMap { resolve($0) { [defaults] in defaults.set($0, forKey: Self.bookmarkKey) } }
        folders = folderBookmarks().compactMap { data in
            resolve(data, refresh: nil).map { url in SourceState(id: Self.folderId(url), kind: .folder, url: url) }
        }
        refresh()
    }

    var all: [SourceState] { [lightroom] + folders }

    func state(_ id: String) -> SourceState? { all.first { $0.id == id } }

    var isScanning: Bool { all.contains(where: \.isScanning) }

    // MARK: reading the store

    /// Reloads what the tiles show from the store.
    func refresh() {
        let records = (try? store.sources()) ?? []
        func fill(_ state: inout SourceState, _ record: SourceRecord?) {
            state.record = record
            state.photoCount = record.flatMap { try? store.itemCount(inSource: $0.id, kind: .photo) } ?? 0
            state.videoCount = record.flatMap { try? store.itemCount(inSource: $0.id, kind: .video) } ?? 0
        }
        fill(&lightroom, records.first { $0.kind == LightroomSource.kind })
        for index in folders.indices {
            let location = FolderSource(folder: folders[index].url!).location
            fill(&folders[index], records.first { $0.kind == FolderSource.kind && $0.location == location })
        }
    }

    private func update(_ id: String, _ change: (inout SourceState) -> Void) {
        if id == lightroom.id { change(&lightroom) }
        if let index = folders.firstIndex(where: { $0.id == id }) { change(&folders[index]) }
    }

    // MARK: choosing

    /// Shows the open dialog in `~/Pictures`; scans the library the user picks.
    func chooseLightroomLibrary() {
        let panel = NSOpenPanel()
        panel.title = "Choose your Lightroom library"
        panel.message = "Pick \u{201C}Lightroom Library.lrlibrary\u{201D}. Album Aster only reads it."
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL.picturesDirectory
        if let type = UTType(filenameExtension: "lrlibrary") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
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
    func open(_ url: URL) {
        if url.pathExtension.lowercased() == "lrlibrary" {
            openLightroom(url)
        } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            addFolder(url)
        } else {
            lightroom.phase = .failed("Drop a Lightroom library or a folder of photos.")
        }
    }

    private func openLightroom(_ url: URL) {
        if let data = Self.bookmark(url) { defaults.set(data, forKey: Self.bookmarkKey) }
        // A different library replaces the earlier one.
        if let old = lightroom.record, old.location != LightroomSource(library: url, workingDirectory: url).location {
            try? store.removeSource(old.id)
        }
        lightroom.url = url
        scan(lightroom.id)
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

    /// Removes a folder: its records leave the store, and nothing on disk changes.
    func removeFolder(_ id: String) {
        guard let state = folders.first(where: { $0.id == id }), !state.isScanning else { return }
        if let record = state.record { try? store.removeSource(record.id) }
        let kept = folderBookmarks().filter { data in resolve(data, refresh: nil).map(Self.folderId) != id }
        defaults.set(kept, forKey: Self.folderBookmarksKey)
        folders.removeAll { $0.id == id }
        scanGeneration += 1
    }

    private func folderBookmarks() -> [Data] { defaults.array(forKey: Self.folderBookmarksKey) as? [Data] ?? [] }

    static func folderId(_ url: URL) -> String { FolderSource(folder: url).location }

    static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    private func resolve(_ data: Data, refresh: ((Data) -> Void)?) -> URL? {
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

    // MARK: scanning

    func scanLightroom() { scan(lightroom.id) }

    /// Scans (or rescans) a source. Lightroom is read in full; a folder reads
    /// only files that are new or changed since its last scan.
    func scan(_ id: String) {
        guard let state = state(id), !state.isScanning else { return }
        guard let url = state.url else {
            if state.kind == .lightroom { chooseLightroomLibrary() }
            return
        }
        update(id) { $0.phase = .scanning(nil) }
        let store = store
        let kind = state.kind
        let workingDirectory = FileManager.default.temporaryDirectory
        scanTasks[id] = Task.detached(priority: .userInitiated) { [weak self] in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let report: @Sendable (ImportProgress) throws -> Void = { progress in
                try Task.checkCancellation()
                Task { @MainActor in self?.progressed(id, progress) }
            }
            let outcome: Phase
            var detail = ""
            do {
                switch kind {
                case .lightroom:
                    try store.importSource(LightroomSource(library: url, workingDirectory: workingDirectory), progress: report)
                case .folder:
                    let previous = try FolderSource.previousItems(in: store, folder: url)
                    let result = try store.importSource(FolderSource(folder: url, previous: previous), progress: report)
                    let s = result.summary
                    detail = " (files read \(s.filesRead), unchanged \(s.filesReused), RAW+JPEG pairs \(s.rawJPEGPairs), videos \(s.videos), unreadable \(s.unreadable))"
                }
                outcome = .idle
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed(Self.message(for: error, kind: kind))
            }
            await self?.finished(id, outcome, detail: detail)
        }
    }

    func cancelScan(_ id: String? = nil) {
        scanTasks[id ?? lightroom.id]?.cancel()
    }

    private func progressed(_ id: String, _ progress: ImportProgress) {
        update(id) { if $0.isScanning { $0.phase = .scanning(progress) } }
    }

    private func finished(_ id: String, _ outcome: Phase, detail: String) {
        scanTasks[id] = nil
        scanGeneration += 1
        update(id) { $0.phase = outcome }
        refresh()
        let state = state(id)
        FileHandle.standardError.write(Data(
            "Album Aster: scan ended: \(state?.name ?? id): \(outcome), \(state?.photoCount ?? 0) photos, \(state?.videoCount ?? 0) videos\(detail)\n".utf8
        ))
    }

    /// Plain words for what went wrong. M4 settles the final wording.
    nonisolated static func message(for error: Error, kind: Kind) -> String {
        switch error {
        case LightroomError.unsupportedSchemaVersion(let version):
            "This library uses Lightroom format \(version), which Album Aster does not know yet. Nothing was imported."
        case LightroomError.noAccountFolder, LightroomError.notACatalog:
            "This does not look like a Lightroom library. Nothing was imported."
        case LightroomError.catalogChangedDuringCopy:
            "Lightroom kept changing the library while it was being read. Quit Lightroom and scan again."
        default:
            kind == .folder
                ? "The folder could not be read. Check it is still there, then scan again."
                : "The library could not be copied or opened. Check there is free disk space, then scan again."
        }
    }
}
