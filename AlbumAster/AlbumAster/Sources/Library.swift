import AppKit
import AsterCore
import Foundation
import UniformTypeIdentifiers

/// The app's sources and its local store. Owns scanning: one scan per
/// source at a time, off the main thread, replacing that source's items in
/// one transaction when it finishes.
@MainActor @Observable
final class Library {
    enum Phase: Equatable {
        case idle
        case scanning(ImportProgress?)
        case failed(String)
    }

    /// What the Lightroom tile shows.
    struct LightroomState: Equatable {
        /// The library the user picked, if any.
        var url: URL?
        var record: SourceRecord?
        var photoCount = 0
        var phase = Phase.idle
    }

    let store: MediaStore
    private(set) var lightroom = LightroomState()
    private var scanTask: Task<Void, Never>?

    static let bookmarkKey = "lightroom.bookmark"
    private let defaults: UserDefaults

    /// Opens the store in the app container and remembers the picked library.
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
        lightroom.url = resolveBookmark()
        refresh()
    }

    // MARK: reading the store

    /// Reloads what the tiles show from the store.
    func refresh() {
        let records = (try? store.sources()) ?? []
        let record = records.first { $0.kind == LightroomSource.kind }
        lightroom.record = record
        lightroom.photoCount = record.flatMap { try? store.itemCount(inSource: $0.id, kind: .photo) } ?? 0
    }

    var isScanning: Bool {
        if case .scanning = lightroom.phase { true } else { false }
    }

    // MARK: choosing a library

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

    /// Takes a library the user picked, dropped or opened with the app, keeps
    /// a bookmark to it so later launches need no dialog, and scans it.
    func open(_ url: URL) {
        guard url.pathExtension.lowercased() == "lrlibrary" else {
            lightroom.phase = .failed("That is not a Lightroom library. Choose a file ending in .lrlibrary.")
            return
        }
        if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
            defaults.set(data, forKey: Self.bookmarkKey)
        }
        // A different library replaces the earlier one.
        if let old = lightroom.record, old.location != LightroomSource(library: url, workingDirectory: url).location {
            try? store.removeSource(old.id)
        }
        lightroom.url = url
        scanLightroom()
    }

    private func resolveBookmark() -> URL? {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
                defaults.set(fresh, forKey: Self.bookmarkKey)
            }
        }
        return url
    }

    // MARK: scanning

    /// Scans (or rescans) the picked library. Without one, asks for it.
    func scanLightroom() {
        guard !isScanning else { return }
        guard let url = lightroom.url else { chooseLightroomLibrary(); return }
        lightroom.phase = .scanning(nil)
        let store = store
        let workingDirectory = FileManager.default.temporaryDirectory
        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let outcome: Phase
            do {
                try store.importSource(LightroomSource(library: url, workingDirectory: workingDirectory)) { progress in
                    try Task.checkCancellation()
                    Task { @MainActor in self?.progressed(progress) }
                }
                outcome = .idle
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed(Self.message(for: error))
            }
            await self?.finished(outcome)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    private func progressed(_ progress: ImportProgress) {
        guard isScanning else { return }
        lightroom.phase = .scanning(progress)
    }

    /// Bumped after every scan, so open statistics know to reload.
    private(set) var scanGeneration = 0

    private func finished(_ outcome: Phase) {
        scanTask = nil
        scanGeneration += 1
        lightroom.phase = outcome
        refresh()
        FileHandle.standardError.write(Data("Album Aster: Lightroom scan ended: \(outcome), \(lightroom.photoCount) photos\n".utf8))
    }

    /// Plain words for what went wrong. M4 settles the final wording.
    nonisolated static func message(for error: Error) -> String {
        switch error {
        case LightroomError.unsupportedSchemaVersion(let version):
            "This library uses Lightroom format \(version), which Album Aster does not know yet. Nothing was imported."
        case LightroomError.noAccountFolder, LightroomError.notACatalog:
            "This does not look like a Lightroom library. Nothing was imported."
        case LightroomError.catalogChangedDuringCopy:
            "Lightroom kept changing the library while it was being read. Quit Lightroom and scan again."
        default:
            "The library could not be copied or opened. Check there is free disk space, then scan again."
        }
    }
}
