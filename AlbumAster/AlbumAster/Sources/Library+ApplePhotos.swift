import AppKit
import AsterCore
import Foundation
import OSLog

/// Apple Photos: its scan, access, the iCloud details sheet, and the camera details read after it.
extension Library {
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

    struct ICloudOffer: Identifiable, Equatable {
        let estimate: ICloudEstimate
        var id: Int { 0 }
    }

    enum ICloudOfferAnswer { case choose, notNow }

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
    func accessDeclined() {
        if applePhotos.record != nil { post(.photosDenied) }
        finished(applePhotos.id, .idle, detail: " (Photos access not allowed)")
        // M40-04: no later passes follow, so the sources waiting their turn go on.
        nextRescanTurn()
    }

    /// The Photos pane of System Settings, where access can be turned on.
    func openPhotosSettings() { NSWorkspace.shared.open(Notice.photosSettingsURL) }

    /// The one switch for reading camera details from the Photos library's own
    /// database (M4-01). On in 1.0.0 and explained in the review notes. Turning
    /// it off hides "Add camera details from iCloud photos…", ignores a dropped
    /// Photos library and never reads the database; nothing else changes.
    static let readsPhotosLibraryDatabase = true

    static let photosLibraryBookmarkKey = "photosLibrary.bookmark"

    /// Apple Photos asks for the Photos library file as its main step (M9-02):
    /// most photos lack camera details because their originals are in iCloud.
    var needsICloudDetails: Bool { canAddICloudDetails && headerPass.coverage.needsICloudStep }

    /// Linking the Photos library file could still add camera details (M10-03):
    /// some photos are in iCloud only, and no file is linked or being read.
    var canAddICloudDetails: Bool {
        Self.readsPhotosLibraryDatabase && applePhotos.record != nil
            && headerPass.coverage.offersICloudDetails(isLinked: hasPhotosLibraryFile, isReading: readingICloudDetails)
    }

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
    func openPhotosLibrary(_ url: URL, then continuation: (@MainActor () -> Void)? = nil) {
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

    /// Stops pass two after the current batch; it stays paused across launches until resumed.
    func pauseHeaderPass() {
        defaults.set(true, forKey: Self.headerPausedKey)
        headerTask?.cancel()
        headerRestart.paused()
        headerPass.status = .paused
        applePhotosMaybeSettled()
    }

    func resumeHeaderPassIfNeeded() {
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

    /// Apple Photos' later passes (iCloud details, pass two) stopped: if its tile
    /// now shows its normal scanned state, a first scan waiting on them is complete.
    private func applePhotosMaybeSettled() {
        guard !applePhotos.isScanning, !readingICloudDetails, headerPass.status != .running else { return }
        let normal = !(headerPass.status == .paused && headerPass.coverage.pending > 0)
        completed(completion.settled(applePhotos.id, normal: normal))
        rescanCompleted(rescanCompletion.settled(applePhotos.id, normal: normal))
        nextRescanTurn()
    }
}
