import AppKit
import AsterCore
import Foundation
import OSLog

/// Removing a source, the sample library, and Reset.
extension Library {
    /// Takes a source out of the store and forgets its date range (M14-05). M40-02: in the
    /// background, since the store has one writer and another source's scan can hold it for
    /// minutes; its tile says it is being removed. `false`: it could not be, and it stays.
    func removeFromStore(_ id: String, _ recordId: Int64) async -> Bool {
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
}
