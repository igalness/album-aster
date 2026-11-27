import AppKit
import AsterCore
import Foundation
import OSLog

/// Photos on the library tiles (M15-03): each source's saved set, shown at
/// once at launch, and a new set picked in the background that replaces it
/// when all of it is ready. Everything is read-only: thumbnails come from
/// PhotoKit with network access off, from a folder's files through its saved
/// bookmark, or from a Lightroom library's own previews.
@MainActor @Observable
final class TilePhotos {
    static let enabledKey = "tilePhotos.enabled"

    /// One source's stack as drawn; a new `id` whenever the set changes, for the cross-fade.
    struct Stack: Identifiable {
        var id = UUID()
        let images: [NSImage]
    }

    let files: TilePhotoFiles
    private let defaults: UserDefaults
    /// The stacks shown, by store source ID. A source with none shows its icon.
    private(set) var stacks: [Int64: Stack] = [:]
    /// "Photos on library tiles" in Settings (M15-05), on unless turned off.
    private(set) var isEnabled: Bool
    private var picking: [Int64: (token: UUID, task: Task<Void, Never>)] = [:]

    /// What a pick ended with.
    enum Outcome: Sendable {
        /// A whole new set, saved.
        case saved([Data])
        /// Fewer than two usable photos in the source: no stack.
        case none
        /// Photos could not be read (an offline drive, a missing library, no access): the saved set stays.
        case keep
    }

    init(files: TilePhotoFiles, defaults: UserDefaults) {
        self.files = files
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        guard isEnabled else { return }
        // The saved set, at once: small files, read before the first frame.
        for id in files.sourceIds {
            let images = files.saved(for: id).compactMap { NSImage(contentsOf: $0) }
            if images.count >= 2 { stacks[id] = Stack(images: images) }
        }
    }

    /// The stack for a source, when the switch is on.
    func stack(for sourceId: Int64?) -> Stack? {
        guard isEnabled, let sourceId else { return nil }
        return stacks[sourceId]
    }

    /// "All sources" (M15-04): one photo from each of up to three sources, in
    /// tile order, each from a different place in its own set. With photos from
    /// only one source, a single print (M16-01) rather than the icon.
    func allSourcesStack(_ sourceIds: [Int64]) -> Stack? {
        guard isEnabled else { return nil }
        let parts = sourceIds.compactMap { stacks[$0] }.prefix(3)
        guard !parts.isEmpty else { return nil }
        let key = parts.map(\.id.uuidString).joined()
        if let cached = allSources, cached.key == key { return cached.stack }
        let stack = Stack(images: parts.enumerated().map { index, part in part.images[(index + 1) % part.images.count] })
        allSources = (key, stack)
        return stack
    }

    @ObservationIgnored private var allSources: (key: String, stack: Stack)?

    /// Picks a new set for one source in the background; it replaces the saved
    /// set only when all of it is ready. The sample library never gets one.
    func pick(_ state: Library.SourceState, store: MediaStore) {
        guard isEnabled, state.kind != .sample, let sourceId = state.record?.id else { return }
        picking[sourceId]?.task.cancel()
        let files = files, kind = state.kind, url = state.url
        let token = UUID()
        let task = Task.detached(priority: .utility) { () -> Outcome in
            Self.pick(sourceId: sourceId, kind: kind, url: url, store: store)
        }
        let watcher = Task { [weak self] in
            let outcome = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard let self else { return }
            if self.picking[sourceId]?.token == token { self.picking[sourceId] = nil }
            guard !Task.isCancelled, self.isEnabled else { return }
            switch outcome {
            case .saved(let photos):
                do {
                    try files.replace(photos, for: sourceId)
                    self.stacks[sourceId] = Stack(images: photos.compactMap(NSImage.init(data:)))
                } catch {
                    FileHandle.standardError.write(Data("Album Aster: tile photos not saved: \(error)\n".utf8))
                }
            case .none:
                files.remove(sourceId)
                self.stacks[sourceId] = nil
            case .keep:
                break
            }
        }
        picking[sourceId] = (token, watcher)
    }

    /// Picks for every source given, as at launch.
    func pickAll(_ states: [Library.SourceState], store: MediaStore) {
        for state in states { pick(state, store: store) }
    }

    nonisolated private static let log = Logger(subsystem: "com.igalness.albumaster", category: "tilePhotos")

    /// M16-01: why a source gets the photos it gets, or none, in the log (Console,
    /// category "tilePhotos") and on standard error, so a review can tell.
    nonisolated static func note(_ sourceId: Int64, _ kind: Library.Kind, _ message: String) {
        let line = "tile photos for source \(sourceId) (\(kind)): \(message)"
        log.notice("\(line, privacy: .public)")
        FileHandle.standardError.write(Data("Album Aster: \(line)\n".utf8))
    }

    /// Off the main thread: choose, read and make the thumbnails.
    nonisolated static func pick(sourceId: Int64, kind: Library.Kind, url: URL?, store: MediaStore) -> Outcome {
        guard let candidates = try? store.tilePhotoCandidates(inSource: sourceId) else {
            note(sourceId, kind, "the store could not be read; the saved set stays")
            return .keep
        }
        let groups = TilePhotoChoice.choose(from: candidates)
        guard !groups.isEmpty else {
            note(sourceId, kind, "fewer than two usable photos (\(candidates.count) candidates); no stack")
            return .none
        }
        let start = ContinuousClock.now
        var read: (TilePhotoCandidate) -> Data?
        var stopAccess: () -> Void = {}
        switch kind {
        case .applePhotos:
            // Never the permission prompt from here: only with access already given.
            let access = PhotoKitLibrary.access
            guard [.full, .limited].contains(access) else {
                note(sourceId, kind, "no Photos access for this copy of the app (\(access)); nothing asks for it, and the saved set stays")
                return .keep
            }
            read = { PhotoKitLibrary.tileThumbnail(id: $0.sourceItemId) }
        case .folder:
            guard let url else {
                note(sourceId, kind, "no saved location for the folder; the saved set stays")
                return .keep
            }
            let accessing = url.startAccessingSecurityScopedResource()
            stopAccess = { if accessing { url.stopAccessingSecurityScopedResource() } }
            read = { candidate in
                TileThumbnail.jpeg(contentsOf: url.appending(path: candidate.sourceItemId))
                    ?? candidate.twin.flatMap { TileThumbnail.jpeg(contentsOf: url.appending(path: $0)) }
            }
        case .lightroom:
            guard let url else {
                note(sourceId, kind, "no saved location for the library; the saved set stays")
                return .keep
            }
            let accessing = url.startAccessingSecurityScopedResource()
            stopAccess = { if accessing { url.stopAccessingSecurityScopedResource() } }
            let previews = (try? LightroomPreviews(library: url))?.previewURLs(for: groups.flatMap { $0.map(\.sourceItemId) }) ?? [:]
            read = { previews[$0.sourceItemId].flatMap { TileThumbnail.jpeg(contentsOf: $0) } }
        case .sample:
            return .none
        }
        defer { stopAccess() }
        let photos = TilePhotoPicker.read(groups, shouldStop: { Task.isCancelled }, with: read)
        let outcome = photos.count >= 2 && !Task.isCancelled
        var line = "\(photos.count) of \(groups.count) read in \(ContinuousClock.now - start)"
        if Task.isCancelled { line += "; stopped for a newer pick" }
        else if !outcome { line += "; fewer than two could be read (offline, in iCloud only, or unreadable), so the saved set stays" }
        note(sourceId, kind, line)
        return outcome ? .saved(photos) : .keep
    }

    /// The source was removed: its saved photos go with it.
    func remove(_ sourceId: Int64) {
        picking[sourceId]?.task.cancel()
        picking[sourceId] = nil
        files.remove(sourceId)
        stacks[sourceId] = nil
    }

    /// Deletes the saved photos of sources no longer in the store.
    func prune(keeping sourceIds: Set<Int64>) {
        for id in picking.keys where !sourceIds.contains(id) {
            picking[id]?.task.cancel()
            picking[id] = nil
        }
        files.prune(keeping: sourceIds)
        stacks = stacks.filter { sourceIds.contains($0.key) }
    }

    /// Reset, or the switch turned off: every saved photo deleted.
    func removeAll() {
        for entry in picking.values { entry.task.cancel() }
        picking = [:]
        files.removeAll()
        stacks = [:]
    }

    /// Settings › "Photos on library tiles" (M15-05). Off shows the icons and
    /// deletes the saved photos; on picks a set for every source.
    func setEnabled(_ on: Bool, sources: [Library.SourceState], store: MediaStore) {
        guard on != isEnabled else { return }
        isEnabled = on
        defaults.set(on, forKey: Self.enabledKey)
        if on {
            pickAll(sources, store: store)
        } else {
            removeAll()
        }
    }

    /// Reset removed the defaults: back on, with nothing saved.
    func resetToDefault() {
        removeAll()
        isEnabled = true
    }

    #if DEBUG
    /// Rendered screens: a stack from pictures given, without saving anything.
    func show(_ images: [NSImage], for sourceId: Int64) { stacks[sourceId] = Stack(images: images) }
    /// Waits for every pick under way, for rendered screens and tests.
    func waitForPicks() async {
        while let entry = picking.values.first { await entry.task.value }
    }
    #endif
}
