import Foundation
import Testing
@testable import AsterCore

/// M6-04: after a reset the store and the saved permissions are empty.
@Suite struct AppResetTests {
    @Test func resetEmptiesTheStoreAndTheDefaults() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore(path: temp.url.appending(path: "library.sqlite").path)
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
        try store.importSource(SampleSource())
        let domain = "AppResetTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        // The keys the app keeps: bookmarks, appearance and chart choices.
        defaults.set(Data([1, 2, 3]), forKey: "lightroom.bookmark")
        defaults.set([Data([4]), Data([5])], forKey: "folder.bookmarks")
        defaults.set(Data([6]), forKey: "photosLibrary.bookmark")
        defaults.set("safelight", forKey: "accent")
        defaults.set("bar", forKey: "chartStyle.brands")
        #expect(try store.sources().count == 2)

        try AppReset.run(store: store, defaults: defaults, domain: domain)

        #expect(try store.sources().isEmpty)
        #expect(try store.itemCount() == 0)
        let leftovers = try store.writer.read { db in
            try ["album", "item_album", "item_keyword", "item_person", "item_attribute"].map {
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") ?? 0
            }
        }
        #expect(leftovers == [0, 0, 0, 0, 0])
        #expect(defaults.data(forKey: "lightroom.bookmark") == nil)
        #expect(defaults.array(forKey: "folder.bookmarks") == nil)
        #expect(defaults.data(forKey: "photosLibrary.bookmark") == nil)
        #expect(defaults.string(forKey: "accent") == nil)
        #expect(defaults.string(forKey: "chartStyle.brands") == nil)
        #expect(defaults.persistentDomain(forName: domain)?.isEmpty ?? true)
    }

    /// M25-03: Reset forgets every saved view, with the app's other settings.
    @Test func resetForgetsEverySavedView() throws {
        let store = try MediaStore.inMemory()
        let domain = "AppResetTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        var views = SavedViews()
        views.save(SavedView(statistic: "cameras", chartKind: .bar, split: "lensName", range: nil, lens: nil), as: "Cameras by Lens")
        views.save(SavedView(statistic: "lenses", chartKind: .overTime, split: nil, range: nil, lens: nil), as: "Lenses over time")
        SavedViewMemory(defaults: defaults).save(views)
        #expect(SavedViewMemory(defaults: defaults).load().views.count == 2)

        try AppReset.run(store: store, defaults: defaults, domain: domain)

        #expect(defaults.object(forKey: SavedViewMemory.key) == nil)
        #expect(SavedViewMemory(defaults: UserDefaults(suiteName: domain)!).load().views.isEmpty)
    }

    /// M15-03: Reset deletes every saved tile photo.
    @Test func resetDeletesTheTilePhotos() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let id = try store.importSource(SampleSource()).sourceId
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        try files.replace([Data([1]), Data([2])], for: id)
        let domain = "AppResetTests-\(UUID().uuidString)"
        try AppReset.run(store: store, defaults: UserDefaults(suiteName: domain)!, domain: domain, tilePhotos: files)
        #expect(files.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: files.root.path))
    }

    @Test func storeWorksAfterReset() throws {
        let store = try MediaStore.inMemory()
        try store.importSource(SampleSource())
        try store.removeAllSources()
        try store.importSource(SampleSource())
        #expect(try store.itemCount(inSource: store.sources()[0].id, kind: .photo) == SampleSourceTests.photos)
    }
}
