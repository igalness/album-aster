#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import Foundation
import OSLog

/// Tile states without causing them, invented sources, and waiting for scans, for checks and renders.
extension Library {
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
}
#endif
