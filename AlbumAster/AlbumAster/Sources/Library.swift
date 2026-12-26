import AppKit
import AsterCore
import Foundation
import OSLog

private let scanLog = Logger(subsystem: "com.igalness.albumaster", category: "scan")

/// The app's sources and its local store. Owns scanning: each source scans
/// off the main thread, several at once, and replaces its own items in one
/// transaction when it finishes.
@MainActor @Observable
final class Library {
    enum Phase: Equatable {
        case idle
        case scanning(ImportProgress?)
        /// M40-02: being taken out of the store, once nothing else writes to it.
        case removing
        case failed(String)
    }

    enum Kind: Equatable {
        case lightroom
        case folder
        case applePhotos
        /// The built-in invented library (M6-01).
        case sample
    }

    /// Apple Photos pass two: camera, lens and focal length from file headers.
    struct HeaderPass: Equatable {
        enum Status: Equatable { case idle, running, paused }
        var status = Status.idle
        var coverage = ApplePhotosHeaderPass.Coverage()
        /// Photos still to try in this run.
        var remaining: Int { coverage.pending }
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
            case .applePhotos: "Apple Photos"
            case .sample: "Sample"
            }
        }

        var isScanning: Bool { if case .scanning = phase { true } else { false } }
        var isRemoving: Bool { phase == .removing }
    }

    let store: MediaStore
    /// Photos on the tiles (M15-03).
    let tilePhotos: TilePhotos
    var lightroom = SourceState(id: "lightroom", kind: .lightroom)
    var folders: [SourceState] = []
    var applePhotos = SourceState(id: "applePhotos", kind: .applePhotos)
    /// The invented sample library: made from code, removable, never rescanned.
    var sample = SourceState(id: "sample", kind: .sample)
    var headerPass = HeaderPass()
    var photosAccess = PhotoKitLibrary.access
    var headerTask: Task<Void, Never>?
    /// Bumped whenever results that are still growing change: a first scan
    /// committed more items, or pass two read more headers (M10-01). Open
    /// statistics re-count on a throttle when it moves.
    var liveGeneration = 0
    /// Sources whose running scan is their first: it commits as it goes, so
    /// its statistics fill in live. A rescan replaces the old results in one go.
    var firstScans: Set<String> = []
    /// Apple Photos first scans waiting for their later passes (M11-01).
    var completion = FirstScanCompletion()
    /// A source whose first scan just completed, so its statistics can open by
    /// themselves (M11-01). `serial` makes each completion a new value.
    struct CompletedFirstScan: Equatable {
        let id: String
        let serial: Int
    }
    private(set) var completedFirstScan: CompletedFirstScan?
    /// M23-02: rescans started from a tile, waiting to complete.
    var rescanCompletion = RescanCompletion()
    /// A source whose rescan, started from its tile, just completed, so its statistics
    /// can open by themselves (M23-02), by the same conditions as a first scan.
    private(set) var completedTileRescan: CompletedFirstScan?
    /// How often a first scan commits what it has read.
    nonisolated static let liveCommitInterval = Duration.seconds(1)
    static let headerPausedKey = "applePhotos.headerPaused"

    /// Messages shown above the grid, newest first.
    var notices: [Notice] = []

    func post(_ notice: Notice) {
        notices.removeAll { $0.id == notice.id }
        notices.insert(notice, at: 0)
    }

    func dismiss(_ notice: Notice) { notices.removeAll { $0.id == notice.id } }

    /// Does what a notice's button says.
    func perform(_ notice: Notice) {
        dismiss(notice)
        switch notice.action {
        case .scanAgain(let id), .resume(let id): scan(id)
        case .openPhotosSettings: NSWorkspace.shared.open(Notice.photosSettingsURL)
        case .chooseLightroom: chooseLightroomLibrary()
        case .choosePhotosLibrary: choosePhotosLibraryFile()
        case nil: break
        }
    }

    // A scan marks itself as running in the defaults; one still marked at
    // launch was interrupted.
    private static func runningKey(_ id: String) -> String { "scanRunning.\(id)" }

    func markRunning(_ id: String, _ running: Bool) {
        defaults.set(running, forKey: Self.runningKey(id))
    }

    private func noticeInterruptedScans() {
        for state in all where defaults.bool(forKey: Self.runningKey(state.id)) {
            post(.interrupted(state.name, sourceId: state.id))
            markRunning(state.id, false)
        }
    }
    var scanTasks: [String: Task<Void, Never>] = [:]
    /// Bumped after every scan, so open statistics know to reload.
    var scanGeneration = 0

    static let bookmarkKey = "lightroom.bookmark"
    static let folderBookmarksKey = "folder.bookmarks"
    let defaults: UserDefaults
    /// The defaults domain a reset removes: the app's own, or a test suite's.
    let defaultsDomain: String

    /// Where the store is: in the app container, or an isolated run's throwaway file.
    static var storePath: String {
        LaunchEnvironment.isolated ? FileManager.default.temporaryDirectory.appending(path: "isolated-store.sqlite").path
            : storeFolder.appending(path: "library.sqlite").path
    }
    private static var storeFolder: URL { URL.applicationSupportDirectory.appending(path: "Album Aster", directoryHint: .isDirectory) }

    #if DEBUG
    /// M40-03: `-isolated -damagedStore` starts on a file that is no database, once.
    private static var damagesStore = CommandLine.arguments.contains("-damagedStore")
    #endif

    /// Opens the store in the app container and remembers the picked sources. Throws when the
    /// store cannot be opened (M40-03): `LibraryOpening` then says so.
    convenience init() throws {
        // UI tests and checks run on a throwaway store and defaults, never on what the
        // user has scanned (M33-00b: in every build).
        if LaunchEnvironment.isolated {
            // A fresh file in the app's temporary folder rather than memory, so
            // statistics can read while a first scan writes (M10-01).
            let path = Self.storePath
            // `-keepIsolated` relaunches on what the previous isolated run left (M14-06).
            if !LaunchEnvironment.keepsIsolated {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            }
            #if DEBUG
            if Self.damagesStore {
                Self.damagesStore = false
                try Data(repeating: 0x41, count: 8192).write(to: URL(filePath: path))
            }
            #endif
            let tiles = FileManager.default.temporaryDirectory.appending(path: "isolated-tile-photos", directoryHint: .isDirectory)
            if !LaunchEnvironment.keepsIsolated { try? FileManager.default.removeItem(at: tiles) }
            self.init(store: try MediaStore(path: path), defaults: LaunchEnvironment.defaults, defaultsDomain: LaunchEnvironment.domain,
                      tilePhotoFiles: TilePhotoFiles(root: tiles))
            tilePhotos.pickAll(realSources, store: store)
            return
        }
        try? FileManager.default.createDirectory(at: Self.storeFolder, withIntermediateDirectories: true)
        let store = try MediaStore(path: Self.storePath)
        self.init(store: store, defaults: .standard, tilePhotoFiles: .standard)
        // M15-03: the saved set shows at once; a new one is picked in the background.
        tilePhotos.pickAll(realSources, store: store)
    }

    /// `tilePhotoFiles`: where tile photos are saved; by default a throwaway
    /// folder, so rendered screens and tests never touch the app's own.
    init(store: MediaStore, defaults: UserDefaults,
         defaultsDomain: String = Bundle.main.bundleIdentifier ?? "com.igalness.albumaster",
         tilePhotoFiles: TilePhotoFiles? = nil) {
        self.store = store
        self.defaults = defaults
        self.defaultsDomain = defaultsDomain
        tilePhotos = TilePhotos(files: tilePhotoFiles ?? TilePhotoFiles(
            root: FileManager.default.temporaryDirectory.appending(path: "tile-photos-\(UUID().uuidString)", directoryHint: .isDirectory)),
            defaults: defaults)
        lightroom.url = (defaults.data(forKey: Self.bookmarkKey)).flatMap { resolve($0) { [defaults] in defaults.set($0, forKey: Self.bookmarkKey) } }
        // M15-03: a folder whose drive is not connected keeps its tile (and its saved
        // photos), from the path the bookmark recorded; a scan then says it cannot be read.
        folders = folderBookmarks().compactMap { data in
            (resolve(data, refresh: nil) ?? Self.bookmarkedURL(data)).map { url in SourceState(id: Self.folderId(url), kind: .folder, url: url) }
        }
        hasPhotosLibraryFile = defaults.data(forKey: Self.photosLibraryBookmarkKey) != nil
        // A first scan the app quit in the middle of left part of a source behind.
        _ = try? store.removeIncompleteImports()
        refresh()
        noticeInterruptedScans()
        resumeHeaderPassIfNeeded()
    }

    var all: [SourceState] { [lightroom, applePhotos] + folders + [sample] }

    func state(_ id: String) -> SourceState? { all.first { $0.id == id } }

    /// Sources with an import in the store.
    var scannedSources: [SourceState] { all.filter { $0.record != nil } }

    /// Scanned sources of the user's own: everything but the sample library.
    /// These are what All sources counts.
    var realSources: [SourceState] { scannedSources.filter { $0.kind != .sample } }

    var isScanning: Bool { all.contains(where: \.isScanning) }

    // MARK: reading the store

    /// Reloads what the tiles show from the store.
    func refresh() {
        let read = try? store.sources()
        let records = read ?? []
        // M14-05: a removed source's date range goes with it, however it was removed.
        // Only from a list actually read: a failed read forgets nothing.
        if let read {
            DateRangeMemory(defaults: defaults).forgetAll(except: Set(read.map(\.id)))
            // M15-03: and its saved tile photos.
            tilePhotos.prune(keeping: Set(read.filter { $0.kind != SampleSource.kind }.map(\.id)))
        }
        func fill(_ state: inout SourceState, _ record: SourceRecord?) {
            state.record = record
            state.photoCount = record.flatMap { try? store.itemCount(inSource: $0.id, kind: .photo) } ?? 0
            state.videoCount = record.flatMap { try? store.itemCount(inSource: $0.id, kind: .video) } ?? 0
        }
        fill(&lightroom, records.first { $0.kind == LightroomSource.kind })
        fill(&applePhotos, records.first { $0.kind == ApplePhotosSource.kind })
        fill(&sample, records.first { $0.kind == SampleSource.kind })
        if let id = applePhotos.record?.id, let coverage = try? ApplePhotosHeaderPass.coverage(store: store, sourceId: id) {
            headerPass.coverage = coverage
        }
        for index in folders.indices {
            let location = FolderSource(folder: folders[index].url!).location
            fill(&folders[index], records.first { $0.kind == FolderSource.kind && $0.location == location })
        }
    }

    func update(_ id: String, _ change: (inout SourceState) -> Void) {
        if id == lightroom.id { change(&lightroom) }
        if id == applePhotos.id { change(&applePhotos) }
        if id == sample.id { change(&sample) }
        if let index = folders.firstIndex(where: { $0.id == id }) { change(&folders[index]) }
    }

    // MARK: choosing

    /// The library picked to replace the one connected, while that one is taken out of the store.
    var nextLightroom: URL?

    var removals: [String: Task<Bool, Never>] = [:]

    // MARK: scanning

    func scanLightroom() { scan(lightroom.id) }

    /// A tile's Rescan button (M23-02): the same scan, and its statistics open when it
    /// completes, unless a statistics screen is opened before then.
    func rescanFromTile(_ id: String) {
        if id == applePhotos.id { scanApplePhotos() } else { scan(id) }
        if let state = state(id), state.isScanning, state.record != nil { rescanCompletion.startedFromTile(id) }
    }

    /// M34-00a: sources to rescan one after another (Stops down's note on All sources). The next
    /// starts once the one before has finished; Apple Photos once its later passes have settled.
    var rescanTurns: [String] = []

    /// Rescans `ids` one after another, from the first; ids already waiting are not added again.
    func rescanInTurn(_ ids: [String]) {
        for id in ids where !rescanTurns.contains(id) { rescanTurns.append(id) }
        nextRescanTurn()
    }

    /// Starts the next waiting rescan, if nothing else is scanning or reading.
    func nextRescanTurn() {
        guard !isScanning, headerPass.status != .running, !readingICloudDetails, iCloudOffer == nil else { return }
        while !rescanTurns.isEmpty {
            let id = rescanTurns.removeFirst()
            guard let state = state(id), state.kind != .sample, state.record != nil else { continue }
            scan(id)
            if self.state(id)?.isScanning == true { return }
        }
    }

    /// A statistics screen opened (M23-02): no rescan running now opens by itself.
    func statisticsOpened() { rescanCompletion.statisticsOpened() }

    /// Scans (or rescans) a source. Lightroom is read in full; a folder reads
    /// only files that are new or changed since its last scan.
    func scan(_ id: String) {
        // The sample is made from code: there is nothing to rescan.
        guard let state = state(id), !state.isScanning, !state.isRemoving, state.kind != .sample else { return }
        if state.kind == .applePhotos {
            scanApplePhotos()
            return
        }
        guard let url = state.url else {
            if state.kind == .lightroom { chooseLightroomLibrary() }
            return
        }
        update(id) { $0.phase = .scanning(nil) }
        if state.record == nil { firstScans.insert(id) }
        markRunning(id, true)
        dismissNotices(for: id)
        let store = store
        let kind = state.kind
        let live = Self.liveCommitInterval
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
            let phases = ScanPhases.Recorder()
            let start = ContinuousClock.now
            defer { Self.logPhases(phases, total: ContinuousClock.now - start, name: state.name) }
            do {
                switch kind {
                case .lightroom:
                    try ScanPhases.$recorder.withValue(phases) {
                        #if DEBUG
                        // M19-01, UI tests: the fixture's 13 photos in about four seconds, to see a rescan run.
                        if CommandLine.arguments.contains("-slowLightroom") {
                            _ = try store.importSource(SlowSource(LightroomSource(library: url, workingDirectory: workingDirectory), delay: 0.3),
                                                       liveCommitInterval: live, progress: report)
                            return
                        }
                        #endif
                        _ = try store.importSource(LightroomSource(library: url, workingDirectory: workingDirectory), liveCommitInterval: live, progress: report)
                    }
                case .applePhotos, .sample:
                    return
                case .folder:
                    let previous = try FolderSource.previousItems(in: store, folder: url)
                    let result = try store.importSource(FolderSource(folder: url, previous: previous), liveCommitInterval: live, progress: report)
                    let s = result.summary
                    detail = " (files read \(s.filesRead), unchanged \(s.filesReused), RAW+JPEG pairs \(s.rawJPEGPairs), videos \(s.videos), unreadable \(s.unreadable))"
                }
                outcome = .idle
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed(Self.message(for: error, kind: kind))
                let name = state.name
                await self?.post(Self.notice(for: error, name: name, sourceId: id, kind: kind))
            }
            await self?.finished(id, outcome, detail: detail)
        }
    }

    // MARK: the iCloud details sheet (M11-02)

    /// The sheet that offers the Photos library file, while it is up.
    var iCloudOffer: ICloudOffer?
    var iCloudOfferAnswer: ICloudOfferAnswer?

    /// The Photos access last read from macOS, kept apart from `photosAccess`
    /// so a simulated state is left alone until the real one changes.
    @ObservationIgnored var observedPhotosAccess = PhotoKitLibrary.access

    // MARK: Apple Photos camera details from the library's database (M4-01)

    /// Whether the user has given Album Aster the Photos library file to read
    /// camera details from. Stored, not read from the defaults, so the tile
    /// and statistics update when it changes.
    var hasPhotosLibraryFile = false

    var photosDatabaseMessage: String?

    /// Reading camera details from the Photos library's database (after it is linked, or after a rescan).
    var readingICloudDetails = false
    var photosDatabaseTask: Task<Void, Never>?

    var headerRestart = PassRestart()

    func cancelScan(_ id: String? = nil) {
        rescanCompletion.cancelled(id ?? lightroom.id)
        scanTasks[id ?? lightroom.id]?.cancel()
    }

    func progressed(_ id: String, _ progress: ImportProgress) {
        update(id) { if $0.isScanning { $0.phase = .scanning(progress) } }
        guard firstScans.contains(id), state(id)?.isScanning == true else { return }
        // A first scan's first commit makes its source: the tile can open it now.
        if state(id)?.record == nil { refresh() }
        liveGeneration += 1
    }

    func dismissNotices(for id: String) {
        notices.removeAll { notice in
            switch notice.action {
            case .scanAgain(let sourceId), .resume(let sourceId): sourceId == id
            default: notice.id == "lightroom-format" && id == lightroom.id
            }
        }
    }

    nonisolated static func notice(for error: Error, name: String, sourceId: String, kind: Kind) -> Notice {
        switch error {
        case LightroomError.unsupportedSchemaVersion(let version): .unknownLightroomFormat(version)
        case LightroomError.catalogChangedDuringCopy: .lightroomBusy(sourceId: sourceId)
        default: .couldNotRead(name, sourceId: sourceId, isFolder: kind == .folder)
        }
    }

    /// How long each phase of a scan took, for the log (Console, category "scan").
    nonisolated static func logPhases(_ phases: ScanPhases.Recorder, total: Duration, name: String) {
        phases.add("scan, total", total)
        let report = phases.report
        scanLog.notice("Scan phases of \(name, privacy: .public):\n\(report, privacy: .public)")
        FileHandle.standardError.write(Data("Album Aster: scan phases of \(name)\n\(report)\n".utf8))
    }

    func finished(_ id: String, _ outcome: Phase, detail: String) {
        markRunning(id, false)
        scanTasks[id] = nil
        let wasFirst = firstScans.remove(id) != nil
        scanGeneration += 1
        update(id) { $0.phase = outcome }
        let refreshStart = ContinuousClock.now
        refresh()
        let succeeded = if case .idle = outcome { state(id)?.record != nil } else { false }
        // M15-03: a scan (first or again) picks a new set of tile photos.
        if succeeded, let state = state(id) { tilePhotos.pick(state, store: store) }
        completed(completion.scanEnded(id, wasFirst: wasFirst, sourceExists: succeeded, hasLaterPasses: id == applePhotos.id))
        rescanCompleted(rescanCompletion.scanEnded(id, succeeded: succeeded && !wasFirst, hasLaterPasses: id == applePhotos.id))
        FileHandle.standardError.write(Data("Album Aster: tile counts refreshed in \(ContinuousClock.now - refreshStart)\n".utf8))
        let state = state(id)
        FileHandle.standardError.write(Data(
            "Album Aster: scan ended: \(state?.name ?? id): \(outcome), \(state?.photoCount ?? 0) photos, \(state?.videoCount ?? 0) videos\(detail)\n".utf8
        ))
        // M34-00a: Apple Photos goes on to its later passes; the next waits for them to settle.
        if id != applePhotos.id { nextRescanTurn() }
    }

    func completed(_ id: String?) {
        guard let id else { return }
        completedFirstScan = CompletedFirstScan(id: id, serial: (completedFirstScan?.serial ?? 0) + 1)
    }

    func rescanCompleted(_ id: String?) {
        guard let id else { return }
        completedTileRescan = CompletedFirstScan(id: id, serial: (completedTileRescan?.serial ?? 0) + 1)
    }

    /// Anything besides `id` is reading: another source's scan, iCloud details
    /// or Apple Photos pass two.
    func otherScanRunning(than id: String) -> Bool {
        all.contains { $0.id != id && $0.isScanning }
            || (id != applePhotos.id && (readingICloudDetails || headerPass.status == .running))
    }

    /// The tile's short status after a failed scan; the notice above the grid says more.
    nonisolated static func message(for error: Error, kind: Kind) -> String {
        switch error {
        case LightroomError.unsupportedSchemaVersion: "Unknown Lightroom format · nothing imported"
        case LightroomError.catalogChangedDuringCopy: "Lightroom was busy · scan again"
        default: kind == .folder ? "Folder could not be read" : "Library could not be opened"
        }
    }
}
