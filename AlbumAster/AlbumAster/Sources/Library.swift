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
    private(set) var lightroom = SourceState(id: "lightroom", kind: .lightroom)
    private(set) var folders: [SourceState] = []
    private(set) var applePhotos = SourceState(id: "applePhotos", kind: .applePhotos)
    /// The invented sample library: made from code, removable, never rescanned.
    private(set) var sample = SourceState(id: "sample", kind: .sample)
    private(set) var headerPass = HeaderPass()
    private(set) var photosAccess = PhotoKitLibrary.access
    private var headerTask: Task<Void, Never>?
    /// Bumped whenever results that are still growing change: a first scan
    /// committed more items, or pass two read more headers (M10-01). Open
    /// statistics re-count on a throttle when it moves.
    private(set) var liveGeneration = 0
    /// Sources whose running scan is their first: it commits as it goes, so
    /// its statistics fill in live. A rescan replaces the old results in one go.
    private(set) var firstScans: Set<String> = []
    /// Apple Photos first scans waiting for their later passes (M11-01).
    private var completion = FirstScanCompletion()
    /// A source whose first scan just completed, so its statistics can open by
    /// themselves (M11-01). `serial` makes each completion a new value.
    struct CompletedFirstScan: Equatable {
        let id: String
        let serial: Int
    }
    private(set) var completedFirstScan: CompletedFirstScan?
    /// M23-02: rescans started from a tile, waiting to complete.
    private var rescanCompletion = RescanCompletion()
    /// A source whose rescan, started from its tile, just completed, so its statistics
    /// can open by themselves (M23-02), by the same conditions as a first scan.
    private(set) var completedTileRescan: CompletedFirstScan?
    /// How often a first scan commits what it has read.
    nonisolated static let liveCommitInterval = Duration.seconds(1)
    static let headerPausedKey = "applePhotos.headerPaused"

    /// Messages shown above the grid, newest first.
    private(set) var notices: [Notice] = []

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

    private func markRunning(_ id: String, _ running: Bool) {
        defaults.set(running, forKey: Self.runningKey(id))
    }

    private func noticeInterruptedScans() {
        for state in all where defaults.bool(forKey: Self.runningKey(state.id)) {
            post(.interrupted(state.name, sourceId: state.id))
            markRunning(state.id, false)
        }
    }
    private var scanTasks: [String: Task<Void, Never>] = [:]
    /// Bumped after every scan, so open statistics know to reload.
    private(set) var scanGeneration = 0

    static let bookmarkKey = "lightroom.bookmark"
    static let folderBookmarksKey = "folder.bookmarks"
    private let defaults: UserDefaults
    /// The defaults domain a reset removes: the app's own, or a test suite's.
    private let defaultsDomain: String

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

    private func update(_ id: String, _ change: (inout SourceState) -> Void) {
        if id == lightroom.id { change(&lightroom) }
        if id == applePhotos.id { change(&applePhotos) }
        if id == sample.id { change(&sample) }
        if let index = folders.firstIndex(where: { $0.id == id }) { change(&folders[index]) }
    }

    // MARK: choosing

    /// The user's own Pictures folder. In the sandbox `URL.picturesDirectory`
    /// is the container's, so the real home folder is looked up.
    static var userPictures: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(filePath: home, directoryHint: .isDirectory).appending(path: "Pictures", directoryHint: .isDirectory)
    }

    /// An open dialog for one kind of library: items are enabled by name, not by
    /// file type (M9-01), and libraries stay closed (not browsable).
    private static func libraryPanel(title: String, message: String, matches: @escaping @Sendable (URL) -> Bool,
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

    /// The library picked to replace the one connected, while that one is taken out of the store.
    private var nextLightroom: URL?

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

    private var removals: [String: Task<Bool, Never>] = [:]

    /// Takes a source out of the store and forgets its date range (M14-05). M40-02: in the
    /// background, since the store has one writer and another source's scan can hold it for
    /// minutes; its tile says it is being removed. `false`: it could not be, and it stays.
    private func removeFromStore(_ id: String, _ recordId: Int64) async -> Bool {
        update(id) { $0.phase = .removing }
        let store = store
        let task = Task.detached(priority: .userInitiated) { (try? store.removeSource(recordId)) != nil }
        removals[id] = task
        let removed = await task.value
        removals[id] = nil
        update(id) { $0.phase = .idle }
        if removed {
            DateRangeMemory(defaults: defaults).save(nil, for: recordId)
            tilePhotos.remove(recordId)
        } else {
            post(.notRemoved(state(id)?.name ?? "This source", sourceId: id))
        }
        return removed
    }

    /// Removes a folder: its records leave the store, and nothing on disk changes.
    func removeFolder(_ id: String) {
        guard let state = folders.first(where: { $0.id == id }), !state.isScanning, !state.isRemoving else { return }
        guard let record = state.record else { return forgetFolder(id) }
        update(id) { $0.phase = .removing }
        Task { if await removeFromStore(id, record.id) { forgetFolder(id) } }
    }

    private func forgetFolder(_ id: String) {
        let kept = folderBookmarks().filter { data in (resolve(data, refresh: nil) ?? Self.bookmarkedURL(data)).map(Self.folderId) != id }
        defaults.set(kept, forKey: Self.folderBookmarksKey)
        folders.removeAll { $0.id == id }
        rescanCompletion.forget(id)
        scanGeneration += 1
    }

    // MARK: reset

    /// Settings › Reset (M6-04): stops every scan, then forgets every source,
    /// all scan data and every stored setting, saved permissions included.
    /// Nothing in any library or folder is touched, and the macOS Photos
    /// permission stays. Afterwards the grid is the empty first run.
    func reset() async {
        headerRestart.paused()
        rescanTurns = []
        nextLightroom = nil
        let running = Array(scanTasks.values) + [headerTask, photosDatabaseTask].compactMap { $0 }
        for task in running { task.cancel() }
        for task in running { await task.value }
        for task in removals.values { _ = await task.value }
        scanTasks = [:]
        headerTask = nil
        photosDatabaseTask = nil
        do {
            try AppReset.run(store: store, defaults: defaults, domain: defaultsDomain, tilePhotos: tilePhotos.files)
        } catch {
            FileHandle.standardError.write(Data("Album Aster: reset failed: \(error)\n".utf8))
        }
        tilePhotos.resetToDefault()
        // M25-03: the saved views went with the settings.
        SavedViewList.shared(for: defaults).reload()
        lightroom = SourceState(id: "lightroom", kind: .lightroom)
        applePhotos = SourceState(id: "applePhotos", kind: .applePhotos)
        sample = SourceState(id: "sample", kind: .sample)
        folders = []
        headerPass = HeaderPass()
        firstScans = []
        completion.forget()
        rescanCompletion.forget()
        iCloudOffer = nil
        iCloudOfferAnswer = nil
        readingICloudDetails = false
        notices = []
        photosDatabaseMessage = nil
        hasPhotosLibraryFile = false
        photosAccess = PhotoKitLibrary.access
        refresh()
        scanGeneration += 1
        liveGeneration += 1
    }

    // MARK: the sample library

    /// Adds the invented sample library. It needs no file, permission or dialog.
    func addSample() {
        guard sample.record == nil, !sample.isScanning else { return }
        sample.phase = .scanning(nil)
        firstScans.insert(sample.id)
        let store = store
        scanTasks[sample.id] = Task.detached(priority: .userInitiated) { [weak self] in
            let outcome: Phase
            let report: @Sendable (ImportProgress) throws -> Void = { progress in
                try Task.checkCancellation()
                Task { @MainActor in self?.progressed("sample", progress) }
            }
            do {
                #if DEBUG
                // UI tests: a sample that takes about eight seconds, to watch a first scan fill in.
                if CommandLine.arguments.contains("-slowSample") {
                    try store.importSource(SlowSource(SampleSource()), liveCommitInterval: Self.liveCommitInterval, progress: report)
                } else {
                    try store.importSource(SampleSource(), liveCommitInterval: Self.liveCommitInterval, progress: report)
                }
                #else
                try store.importSource(SampleSource(), liveCommitInterval: Self.liveCommitInterval, progress: report)
                #endif
                outcome = .idle
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed("The sample library could not be made")
            }
            await self?.finished("sample", outcome, detail: "")
        }
    }

    /// Removes the sample library from the store. There is nothing on disk to touch.
    func removeSample() {
        guard let record = sample.record, !sample.isScanning, !sample.isRemoving else { return }
        sample.phase = .removing
        Task {
            guard await removeFromStore(sample.id, record.id) else { return }
            sample = SourceState(id: sample.id, kind: .sample)
            scanGeneration += 1
        }
    }

    /// Runs a check on a picked or dropped item with access to it.
    private static func check(_ url: URL, _ check: (URL) -> LibraryPick.Problem?) -> LibraryPick.Problem? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return check(url)
    }

    private func dismissWrongPick() { notices.removeAll { $0.id == Notice.wrongPickId } }

    private func folderBookmarks() -> [Data] { defaults.array(forKey: Self.folderBookmarksKey) as? [Data] ?? [] }

    static func folderId(_ url: URL) -> String { FolderSource(folder: url).location }

    static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    /// Where a bookmark pointed when it was made, without resolving it: for a
    /// folder on a drive that is not connected.
    static func bookmarkedURL(_ data: Data) -> URL? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path.map { URL(filePath: $0, directoryHint: .isDirectory) }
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

    /// A tile's Rescan button (M23-02): the same scan, and its statistics open when it
    /// completes, unless a statistics screen is opened before then.
    func rescanFromTile(_ id: String) {
        if id == applePhotos.id { scanApplePhotos() } else { scan(id) }
        if let state = state(id), state.isScanning, state.record != nil { rescanCompletion.startedFromTile(id) }
    }

    /// M34-00a: sources to rescan one after another (Stops down's note on All sources). The next
    /// starts once the one before has finished; Apple Photos once its later passes have settled.
    private var rescanTurns: [String] = []

    /// Rescans `ids` one after another, from the first; ids already waiting are not added again.
    func rescanInTurn(_ ids: [String]) {
        for id in ids where !rescanTurns.contains(id) { rescanTurns.append(id) }
        nextRescanTurn()
    }

    /// Starts the next waiting rescan, if nothing else is scanning or reading.
    private func nextRescanTurn() {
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

    // MARK: Apple Photos

    /// Asks for access the first time (the macOS prompt), then runs pass one:
    /// every asset's date, location, kind and flags, imported in one
    /// transaction. Pass two starts straight after.
    func scanApplePhotos() {
        guard !applePhotos.isScanning else { return }
        applePhotos.phase = .scanning(nil)
        if applePhotos.record == nil { firstScans.insert(applePhotos.id) }
        let estimates = ICloudSheet.worthEstimating(isFirstScan: applePhotos.record == nil, readsDatabase: Self.readsPhotosLibraryDatabase,
                                                    isLinked: hasPhotosLibraryFile, declined: iCloudOfferDeclined)
        markRunning(applePhotos.id, true)
        dismissNotices(for: applePhotos.id)
        let store = store
        scanTasks[applePhotos.id] = Task.detached(priority: .userInitiated) { [weak self] in
            let access = await PhotoKitLibrary.requestAccess()
            await self?.setPhotosAccess(access)
            guard access == .full || access == .limited else {
                await self?.accessDeclined()
                return
            }
            if access == .limited { await self?.post(.photosLimited) }
            let start = ContinuousClock.now
            let outcome: Phase
            var estimate: ICloudEstimate?
            do {
                let assets = PhotoKitLibrary.fetchAssets()
                let previous = try ApplePhotosSource.previousItems(in: store)
                let result = try store.importSource(ApplePhotosSource(assets: assets, previous: previous),
                                                    liveCommitInterval: Self.liveCommitInterval) { progress in
                    try Task.checkCancellation()
                    Task { @MainActor in self?.progressed("applePhotos", progress) }
                }
                // M11-02: how many originals are in iCloud only, from a sample, in a few seconds at most.
                if estimates {
                    let estimateStart = ContinuousClock.now
                    let ids = try store.items(inSource: result.sourceId).filter { ApplePhotosHeader.needsHeader($0) }.map(\.sourceItemId)
                    let found = ICloudEstimate.run(ids: ids, shouldStop: { Task.isCancelled })
                    try Task.checkCancellation()
                    estimate = found
                    FileHandle.standardError.write(Data(
                        "Album Aster: iCloud estimate in \(ContinuousClock.now - estimateStart): \(found.notLocal) of \(found.known) sampled photos in iCloud only, \(found.failed) unreadable\n".utf8
                    ))
                }
                outcome = .idle
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed("Scan failed")
                await self?.post(.couldNotRead("Apple Photos", sourceId: "applePhotos", isFolder: false))
            }
            await self?.finished("applePhotos", outcome, detail: " (pass one \(ContinuousClock.now - start))")
            await self?.passOneEnded(estimate: estimate)
        }
    }

    /// After pass one: offer the Photos library file when the estimate says
    /// so (M11-02), and once that is answered, read iCloud details from a
    /// linked file, then run pass two.
    private func passOneEnded(estimate: ICloudEstimate?) {
        if applePhotos.record != nil,
           ICloudSheet.shows(estimate: estimate, readsDatabase: Self.readsPhotosLibraryDatabase,
                             isLinked: hasPhotosLibraryFile, declined: iCloudOfferDeclined),
           let estimate {
            iCloudOfferAnswer = nil
            iCloudOffer = ICloudOffer(estimate: estimate)
            return
        }
        continueAfterPassOne()
    }

    private func continueAfterPassOne() {
        fillFromPhotosDatabase { [weak self] in
            // M33-01: a scan the user started reads once more the headers read before 1.5.0.
            self?.startHeaderPass(userAsked: false, rereadsOlder: true)
            self?.applePhotosMaybeSettled()
        }
    }

    // MARK: the iCloud details sheet (M11-02)

    struct ICloudOffer: Identifiable, Equatable {
        let estimate: ICloudEstimate
        var id: Int { 0 }
    }

    enum ICloudOfferAnswer { case choose, notNow }

    /// The sheet that offers the Photos library file, while it is up.
    private(set) var iCloudOffer: ICloudOffer?
    private var iCloudOfferAnswer: ICloudOfferAnswer?

    /// "Not now" was chosen for this Mac's system photo library. Reset forgets it;
    /// the tile's "Add iCloud details" stays the way back.
    static let iCloudOfferDeclinedKey = "applePhotos.iCloudOfferDeclined"
    private var iCloudOfferDeclined: Bool { defaults.bool(forKey: Self.iCloudOfferDeclinedKey) }

    /// A button in the sheet was pressed (or Escape, which is "Not now"); the sheet closes.
    func answerICloudOffer(_ answer: ICloudOfferAnswer) {
        if iCloudOfferAnswer == nil { iCloudOfferAnswer = answer }
        iCloudOffer = nil
    }

    /// The sheet has gone: open the dialog, or carry on without the file.
    /// The dialog waits for the sheet to close, since a window cannot show both.
    func iCloudOfferClosed() {
        let answer = iCloudOfferAnswer ?? .notNow
        iCloudOfferAnswer = nil
        switch answer {
        case .choose:
            choosePhotosLibraryFile { [weak self] in
                self?.startHeaderPass(userAsked: false, rereadsOlder: true)
                self?.applePhotosMaybeSettled()
            }
        case .notNow:
            defaults.set(true, forKey: Self.iCloudOfferDeclinedKey)
            continueAfterPassOne()
        }
    }

    private func setPhotosAccess(_ access: PhotoKitLibrary.Access) {
        photosAccess = access
        observedPhotosAccess = access
    }

    /// The Photos access last read from macOS, kept apart from `photosAccess`
    /// so a simulated state is left alone until the real one changes.
    @ObservationIgnored private var observedPhotosAccess = PhotoKitLibrary.access

    /// M16-01: Apple Photos is in the store, but this copy of the app may not
    /// read it: access was given to another copy (signed differently, so macOS
    /// keeps it apart), or turned off. Its tile says so and offers the way back.
    var photosAccessMissing: Bool {
        applePhotos.record != nil && !applePhotos.isScanning && (photosAccess == .notDetermined || photosAccess == .denied)
    }

    /// The tile's "Allow access" for a scanned library (M16-01): the macOS
    /// prompt, asked for only because the user clicked; then tile photos and
    /// camera details carry on. No rescan: the scan is already in the store.
    func allowPhotosAccess() {
        Task { @MainActor in
            let access = await PhotoKitLibrary.requestAccess()
            setPhotosAccess(access)
            photosAccessGiven()
        }
    }

    /// The app came to the front: Photos access may have been turned on in
    /// System Settings meanwhile (M16-01). Reading the status never prompts.
    func photosAccessMayHaveChanged() {
        let now = PhotoKitLibrary.access
        guard now != observedPhotosAccess else { return }
        setPhotosAccess(now)
        photosAccessGiven()
    }

    private func photosAccessGiven() {
        guard photosAccess == .full || photosAccess == .limited, applePhotos.record != nil else { return }
        tilePhotos.pick(applePhotos, store: store)
        resumeHeaderPassIfNeeded()
    }

    /// Photos access was declined. Before a first scan that is a calm choice,
    /// not an error: the tile says how to allow it later (M6-03). Only a
    /// library that was scanned before and lost its access gets a notice.
    private func accessDeclined() {
        if applePhotos.record != nil { post(.photosDenied) }
        finished(applePhotos.id, .idle, detail: " (Photos access not allowed)")
        // M40-04: no later passes follow, so the sources waiting their turn go on.
        nextRescanTurn()
    }

    /// The Photos pane of System Settings, where access can be turned on.
    func openPhotosSettings() { NSWorkspace.shared.open(Notice.photosSettingsURL) }

    // MARK: Apple Photos camera details from the library's database (M4-01)

    /// The one switch for reading camera details from the Photos library's own
    /// database (M4-01). On in 1.0.0 and explained in the review notes. Turning
    /// it off hides "Add camera details from iCloud photos…", ignores a dropped
    /// Photos library and never reads the database; nothing else changes.
    static let readsPhotosLibraryDatabase = true

    static let photosLibraryBookmarkKey = "photosLibrary.bookmark"
    /// Whether the user has given Album Aster the Photos library file to read
    /// camera details from. Stored, not read from the defaults, so the tile
    /// and statistics update when it changes.
    private(set) var hasPhotosLibraryFile = false

    /// Apple Photos asks for the Photos library file as its main step (M9-02):
    /// most photos lack camera details because their originals are in iCloud.
    var needsICloudDetails: Bool { canAddICloudDetails && headerPass.coverage.needsICloudStep }

    /// Linking the Photos library file could still add camera details (M10-03):
    /// some photos are in iCloud only, and no file is linked or being read.
    var canAddICloudDetails: Bool {
        Self.readsPhotosLibraryDatabase && applePhotos.record != nil
            && headerPass.coverage.offersICloudDetails(isLinked: hasPhotosLibraryFile, isReading: readingICloudDetails)
    }
    private(set) var photosDatabaseMessage: String?

    /// Shows the open dialog with "Photos Library.photoslibrary" in ~/Pictures
    /// selected when it is there. The same name check as Lightroom: before
    /// M9-01 any item could be picked here and was then added as a folder.
    func choosePhotosLibraryFile(then continuation: (@MainActor () -> Void)? = nil) {
        let (panel, delegate) = Self.libraryPanel(
            title: "Choose your Photos library",
            message: "Pick \u{201C}\(LibraryPick.photosLibraryName)\u{201D} to read camera details for photos stored in iCloud. Album Aster reads it and never changes it.",
            matches: LibraryPick.isPhotosLibrary,
            wrongPick: { Notice.wrongPick(.notAPhotosLibrary(name: $0.lastPathComponent)).message })
        let preselected = Self.userPictures.appending(path: LibraryPick.photosLibraryName, directoryHint: .isDirectory)
        panel.directoryURL = FileManager.default.fileExists(atPath: preselected.path) ? preselected : Self.userPictures
        let answer = panel.runModal()
        withExtendedLifetime(delegate) {}
        guard answer == .OK, let url = panel.url else {
            continuation?()
            return
        }
        openPhotosLibrary(url, then: continuation)
    }

    /// Links the picked Photos library file and reads camera details from it,
    /// then runs `continuation` (also when the pick is refused).
    private func openPhotosLibrary(_ url: URL, then continuation: (@MainActor () -> Void)? = nil) {
        guard Self.readsPhotosLibraryDatabase else {
            continuation?()
            return
        }
        if let problem = Self.check(url, LibraryPick.checkPhotos) {
            post(.wrongPick(problem))
            continuation?()
            return
        }
        dismissWrongPick()
        guard let data = Self.bookmark(url) else {
            post(.wrongPick(.noPhotosDatabase(name: url.lastPathComponent)))
            continuation?()
            return
        }
        defaults.set(data, forKey: Self.photosLibraryBookmarkKey)
        hasPhotosLibraryFile = true
        fillFromPhotosDatabase(then: continuation)
    }

    /// Reads camera details for every photo still without them from a copy of
    /// the Photos library's database. Runs before pass two, which then only
    /// has the rest to do.
    func fillFromPhotosDatabase(then continuation: (@MainActor () -> Void)? = nil) {
        // A linked file that can no longer be found (moved or deleted) is forgotten,
        // so "Add iCloud details" is offered again rather than nothing (M10-03).
        if let data = defaults.data(forKey: Self.photosLibraryBookmarkKey), resolve(data, refresh: nil) == nil {
            forgetPhotosLibraryFile()
        }
        guard Self.readsPhotosLibraryDatabase,
              let data = defaults.data(forKey: Self.photosLibraryBookmarkKey),
              let url = resolve(data, refresh: { [defaults] in defaults.set($0, forKey: Self.photosLibraryBookmarkKey) }),
              let sourceId = applePhotos.record?.id else {
            continuation?()
            return
        }
        let store = store
        let workingDirectory = FileManager.default.temporaryDirectory
        readingICloudDetails = true
        photosDatabaseTask = Task.detached(priority: .userInitiated) { [weak self] in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let start = ContinuousClock.now
            var message: String?
            var log: String
            do {
                let result = try PhotosDatabase.read(url, workingDirectory: workingDirectory)
                // Cancelled while reading: nothing is written (M10-01).
                try Task.checkCancellation()
                let filled = try PhotosDatabase.fill(store: store, sourceId: sourceId, details: result.details)
                log = "Photos database (schema \(result.schemaVersion ?? "?")): \(result.details.count) assets with details, \(filled) photos filled in \(ContinuousClock.now - start)"
            } catch is CancellationError {
                log = "Photos database: cancelled, nothing filled"
                await self?.forgetPhotosLibraryFile()
            } catch PhotosDatabaseError.unknownSchema(let detail) {
                message = "This Photos library has a format Album Aster does not know, so camera details come from files only."
                log = "Photos database refused: \(detail)"
            } catch {
                message = "The Photos library could not be read. Camera details come from files only."
                log = "Photos database failed: \(error)"
            }
            FileHandle.standardError.write(Data("Album Aster: \(log)\n".utf8))
            await self?.photosDatabaseFinished(message, continuation: continuation)
        }
    }

    /// Reading camera details from the Photos library's database (after it is linked, or after a rescan).
    private(set) var readingICloudDetails = false
    private var photosDatabaseTask: Task<Void, Never>?

    /// Stops reading iCloud details before anything is written, and forgets the
    /// Photos library file, so "Add iCloud details" is offered again.
    func cancelICloudDetails() {
        rescanCompletion.cancelled(applePhotos.id)
        photosDatabaseTask?.cancel()
    }

    private func forgetPhotosLibraryFile() {
        defaults.removeObject(forKey: Self.photosLibraryBookmarkKey)
        hasPhotosLibraryFile = false
    }

    private func photosDatabaseFinished(_ message: String?, continuation: (@MainActor () -> Void)?) {
        readingICloudDetails = false
        photosDatabaseTask = nil
        photosDatabaseMessage = message
        if let message { post(.photosDatabase(message)) }
        refresh()
        scanGeneration += 1
        continuation?()
    }

    /// Runs pass two over every photo that still needs a header, unless the
    /// user paused it (then `userAsked` resumes it).
    /// M33-01: `rereadsOlder` reads once more the headers read before 1.5.0; only a scan the user
    /// started, or the user's own Resume, does. A pass resumed at launch never does.
    func startHeaderPass(userAsked: Bool, rereadsOlder: Bool = false) {
        guard let sourceId = applePhotos.record?.id else { return }
        guard headerTask == nil else {
            // M40-05: Resume while the paused pass finishes its last batch: it goes on right after.
            if userAsked, headerPass.status == .paused {
                defaults.set(false, forKey: Self.headerPausedKey)
                headerPass.status = .running
                headerRestart.resumed()
            }
            return
        }
        if userAsked { defaults.set(false, forKey: Self.headerPausedKey) }
        guard !defaults.bool(forKey: Self.headerPausedKey) else {
            headerPass.status = .paused
            return
        }
        guard photosAccess == .full || photosAccess == .limited else { return }
        headerPass.status = .running
        let store = store
        let start = ContinuousClock.now
        headerTask = Task.detached(priority: .utility) { [weak self] in
            let result = try? ApplePhotosHeaderPass.run(
                store: store, sourceId: sourceId, rereadsOlder: rereadsOlder || userAsked,
                shouldStop: { Task.isCancelled },
                progress: { _ in
                    let coverage = try? ApplePhotosHeaderPass.coverage(store: store, sourceId: sourceId)
                    Task { @MainActor in self?.headerProgressed(coverage) }
                }
            )
            await self?.headerFinished(result, elapsed: ContinuousClock.now - start)
        }
    }

    private var headerRestart = PassRestart()

    /// Stops pass two after the current batch; it stays paused across launches until resumed.
    func pauseHeaderPass() {
        defaults.set(true, forKey: Self.headerPausedKey)
        headerTask?.cancel()
        headerRestart.paused()
        headerPass.status = .paused
        applePhotosMaybeSettled()
    }

    private func resumeHeaderPassIfNeeded() {
        guard applePhotos.record != nil, headerPass.coverage.pending > 0 else { return }
        startHeaderPass(userAsked: false)
    }

    private func headerProgressed(_ coverage: ApplePhotosHeaderPass.Coverage?) {
        if let coverage { headerPass.coverage = coverage }
        // Open statistics re-count on their own throttle, not on every batch.
        liveGeneration += 1
    }

    private func headerFinished(_ result: ApplePhotosHeaderPass.Progress?, elapsed: Duration) {
        headerTask = nil
        if headerPass.status == .running { headerPass.status = .idle }
        refresh()
        if headerRestart.ended() {
            startHeaderPass(userAsked: true)
            if headerTask != nil { return }
        }
        scanGeneration += 1
        applePhotosMaybeSettled()
        let c = headerPass.coverage
        FileHandle.standardError.write(Data(
            "Album Aster: header pass \(headerPass.status == .paused ? "paused" : "ended") after \(elapsed): tried \(result?.done ?? 0), read \(c.read), in iCloud only \(c.notLocal), failed \(c.failed), not tried \(c.pending)\n".utf8
        ))
    }

    func cancelScan(_ id: String? = nil) {
        rescanCompletion.cancelled(id ?? lightroom.id)
        scanTasks[id ?? lightroom.id]?.cancel()
    }

    private func progressed(_ id: String, _ progress: ImportProgress) {
        update(id) { if $0.isScanning { $0.phase = .scanning(progress) } }
        guard firstScans.contains(id), state(id)?.isScanning == true else { return }
        // A first scan's first commit makes its source: the tile can open it now.
        if state(id)?.record == nil { refresh() }
        liveGeneration += 1
    }

    private func dismissNotices(for id: String) {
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

    private func finished(_ id: String, _ outcome: Phase, detail: String) {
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

    /// Apple Photos' later passes (iCloud details, pass two) stopped: if its tile
    /// now shows its normal scanned state, a first scan waiting on them is complete.
    private func applePhotosMaybeSettled() {
        guard !applePhotos.isScanning, !readingICloudDetails, headerPass.status != .running else { return }
        let normal = !(headerPass.status == .paused && headerPass.coverage.pending > 0)
        completed(completion.settled(applePhotos.id, normal: normal))
        rescanCompleted(rescanCompletion.settled(applePhotos.id, normal: normal))
        nextRescanTurn()
    }

    private func completed(_ id: String?) {
        guard let id else { return }
        completedFirstScan = CompletedFirstScan(id: id, serial: (completedFirstScan?.serial ?? 0) + 1)
    }

    private func rescanCompleted(_ id: String?) {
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

    #if DEBUG
    /// Debug: shows one of the error states without causing it (`-simulate <case>`).
    static let simulatedCases = ["lightroom-format", "lightroom-copy", "folder-read", "photos-denied", "photos-limited", "interrupted"]

    func simulate(_ name: String) {
        switch name {
        case "lightroom-format":
            post(.unknownLightroomFormat("1.3"))
            lightroom.phase = .failed(Self.message(for: LightroomError.unsupportedSchemaVersion("1.3"), kind: .lightroom))
        case "lightroom-copy":
            post(.couldNotRead("Lightroom", sourceId: lightroom.id, isFolder: false))
            lightroom.phase = .failed("Library could not be opened")
        case "folder-read":
            post(.couldNotRead(folders.first?.name ?? "Wedding", sourceId: folders.first?.id ?? "folder", isFolder: true))
        case "photos-denied":
            // Declined before a first scan: a calm tile, no notice (M6-03).
            if applePhotos.record != nil { post(.photosDenied) }
            photosAccess = .denied
        case "photos-limited":
            post(.photosLimited)
            photosAccess = .limited
        case "interrupted":
            post(.interrupted("Lightroom", sourceId: lightroom.id))
        // Tile states for the minimum-window screens (M9-03); invented numbers, no real library.
        case "lightroom-scanning":
            lightroom.phase = .scanning(ImportProgress(itemsRead: 12_480, expectedTotal: 47_270))
        case "lightroom-scanned":
            lightroom.record = Self.fakeRecord(-1, kind: LightroomSource.kind, name: "Lightroom")
            lightroom.photoCount = 47_270
        case "photos-reading":
            fakeApplePhotos(ApplePhotosHeaderPass.Coverage(read: 6_120, pending: 9_870, notLocal: 2_422))
            headerPass.status = .running
        case "photos-needs-icloud":
            fakeApplePhotos(ApplePhotosHeaderPass.Coverage(read: 3_105, notLocal: 15_307))
        case "photos-scanned":
            fakeApplePhotos(ApplePhotosHeaderPass.Coverage(read: 3_105, notLocal: 12, fromLibrary: 15_295))
            hasPhotosLibraryFile = true
        case "photos-no-access", "photos-access-off":
            // M16-01: scanned, but this copy of the app may not read Photos.
            fakeApplePhotos(ApplePhotosHeaderPass.Coverage(read: 3_105, notLocal: 12, fromLibrary: 15_295))
            hasPhotosLibraryFile = true
            photosAccess = name == "photos-no-access" ? .notDetermined : .denied
        case "folder-long-name":
            var folder = SourceState(id: "/Volumes/Archive/long", kind: .folder,
                                     url: URL(filePath: "/Volumes/Archive/Anna and Ben\u{2019}s wedding, Lake Como, June 2019", directoryHint: .isDirectory))
            folder.record = Self.fakeRecord(-3, kind: FolderSource.kind, name: folder.name)
            folder.photoCount = 2_318
            folder.videoCount = 41
            folders.append(folder)
        case "folder-removing":
            if !folders.isEmpty { folders[folders.count - 1].phase = .removing }
        case "lightroom-first-scan":
            // M10-01: a first scan past its first commit can be opened.
            lightroom.phase = .scanning(ImportProgress(itemsRead: 12_000, expectedTotal: 47_270))
            lightroom.record = Self.fakeRecord(-1, kind: LightroomSource.kind, name: "Lightroom")
            firstScans.insert(lightroom.id)
        case "photos-icloud-reading":
            fakeApplePhotos(ApplePhotosHeaderPass.Coverage(read: 3_105, notLocal: 15_307))
            hasPhotosLibraryFile = true
            readingICloudDetails = true
        case "folder-scanning":
            var folder = SourceState(id: "/Volumes/Archive/scanning", kind: .folder,
                                     url: URL(filePath: "/Volumes/Archive/Iceland 2024", directoryHint: .isDirectory))
            folder.phase = .scanning(ImportProgress(itemsRead: 640, expectedTotal: nil))
            folders.append(folder)
        default: break
        }
    }

    /// Rendered screens and UI tests (M15-07): a folder of invented photos in
    /// the app's own temporary folder, added and scanned without the open dialog.
    func addInventedFolder(named name: String = "Invented trips") {
        let folder = FileManager.default.temporaryDirectory.appending(path: "invented-\(UUID().uuidString)/\(name)", directoryHint: .isDirectory)
        guard (try? InventedPhotos.write(into: folder)) != nil else { return }
        let id = Self.folderId(folder)
        folders.append(SourceState(id: id, kind: .folder, url: folder))
        scan(id)
    }

    /// M28-05: the large invented library (about 88,000 photos, never anyone's own) as one
    /// folder source, for UI tests (isolated runs only): the sample and the fixture fold no
    /// list, this one folds on every statistic. The folder itself is empty and never scanned;
    /// its items go straight into the store under the folder's location.
    func addLargeInventedFolder() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "invented-\(UUID().uuidString)/Invented large", directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        folders.append(SourceState(id: Self.folderId(folder), kind: .folder, url: folder))
        let location = FolderSource(folder: folder).location
        Task.detached { [store] in
            _ = try? store.importSource(LargeInventedFolderSource(location: location))
            await MainActor.run { self.refresh() }
        }
    }

    /// M30b-00: invented gear with names of chosen lengths as one folder source, for the panel
    /// checks (isolated runs only). Like the large invented folder, its items go straight into
    /// the store under the folder's location; the folder itself is empty and never scanned.
    func addGearNamesFolder() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "invented-\(UUID().uuidString)/Invented gear names", directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        folders.append(SourceState(id: Self.folderId(folder), kind: .folder, url: folder))
        let location = FolderSource(folder: folder).location
        Task.detached { [store] in
            _ = try? store.importSource(GearNamesFolderSource(location: location))
            await MainActor.run { self.refresh() }
        }
    }

    /// M34-00a: a folder of invented photos as 1.4.0 read them (no maximum aperture read), for
    /// the rescan note's fit check (isolated runs only). Its items go straight into the store
    /// under the folder's location; the folder itself is empty and never scanned.
    func addBefore15Folder(named name: String) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "invented-\(UUID().uuidString)/\(name)", directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        folders.append(SourceState(id: Self.folderId(folder), kind: .folder, url: folder))
        let location = FolderSource(folder: folder).location
        Task.detached { [store] in
            _ = try? store.importSource(Before15FolderSource(location: location, name: name))
            await MainActor.run { self.refresh() }
        }
    }

    /// M19-01: the synthetic Lightroom library of the core's tests, written into the
    /// temporary folder and opened as the Lightroom library (isolated runs only), so
    /// the Lightroom tile can be scanned, rescanned and dropped on without anyone's library.
    func addFixtureLightroom() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard let url = try? FixtureLightroom.write(into: folder) else { return }
        open(url)
    }

    /// M40-04: `ids` waiting to be rescanned after Apple Photos, whose access is then refused,
    /// as `scanApplePhotos` finds it. No question is asked and no photo library is read.
    func simulatePhotosRefused(thenRescan ids: [String]) {
        applePhotos.phase = .scanning(nil)
        rescanTurns = ids
        accessDeclined()
    }

    /// Waits until no scan or removal is running, for rendered screens.
    func waitForScans() async {
        while let task = scanTasks.values.first { await task.value }
        while !removals.isEmpty || all.contains(where: \.isRemoving) { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private static func fakeRecord(_ id: Int64, kind: String, name: String) -> SourceRecord {
        SourceRecord(id: id, kind: kind, name: name, location: name, importedAt: Date.now.ISO8601Format())
    }

    private func fakeApplePhotos(_ coverage: ApplePhotosHeaderPass.Coverage) {
        applePhotos.record = Self.fakeRecord(-2, kind: ApplePhotosSource.kind, name: "Apple Photos")
        applePhotos.photoCount = coverage.photos
        headerPass.coverage = coverage
        photosAccess = .full
    }
    #endif
}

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
