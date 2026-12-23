#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// Renders screens to PNG for review. Started by launching the app binary
/// with `-renderScreens`. The sandbox lets the app write only inside its own
/// container, so each PNG is written to standard output as one line,
/// `ASTER-PNG <name> <base64>`, for the caller to decode. The app quits when
/// done, or after a minute whatever happens.
@MainActor
enum ScreenRenderer {
    static let launchArgument = "-renderScreens"
    static let linePrefix = "ASTER-PNG"

    static var isRequested: Bool { CommandLine.arguments.contains(launchArgument) }

    struct Screen {
        let name: String
        let size: CGSize
        let view: AnyView
        /// Renders with this accent instead of the stored one.
        var accent: AccentColors?
        /// Pixels per point: twice, as on a Retina screen, unless a screen needs its own (the share card's 2.5).
        var scale: CGFloat = 2
        /// Drawn this many times and thrown away first: for a pair to be compared (M37-00d).
        var drawnBefore = 0
    }

    /// Writes each screen to standard output as a PNG at `scale` times its point size.
    static func render(_ screens: [Screen], accent: AccentColors) throws {
        for screen in screens {
            for _ in 0..<screen.drawnBefore { _ = OffscreenRenderer.cgImage(screen.view, size: screen.size, scale: screen.scale, accent: screen.accent ?? accent) }
            // M16-02: the renderer itself is in the release app too, for the share image.
            guard let png = OffscreenRenderer.png(screen.view, size: screen.size, scale: screen.scale,
                                                  accent: screen.accent ?? accent) else { throw RenderError.noImage(screen.name) }
            FileHandle.standardOutput.write(Data("\(linePrefix) \(screen.name) \(png.base64EncodedString())\n".utf8))
            FileHandle.standardError.write(Data("rendered \(screen.name): \(ListColumnLayout.lastVisibleRows.shown) of \(ListColumnLayout.lastVisibleRows.of) list rows\n".utf8))
            ListColumnLayout.lastVisibleRows = (0, 0)
        }
    }

    /// Renders `screens()` and quits. A watchdog quits after 60 seconds.
    static func run(accent: AccentColors, screens: @escaping @MainActor () async throws -> [Screen]) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 300)
            FileHandle.standardError.write(Data("renderScreens: timed out\n".utf8))
            exit(3)
        }
        Task { @MainActor in
            do {
                try render(try await screens(), accent: accent)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("renderScreens: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// A library on a throwaway in-memory store and defaults, so rendering never
    /// changes what the app itself has scanned or remembered.
    static func throwawayLibrary(_ name: String, sample: Bool) -> Library {
        let store = try! MediaStore.inMemory()
        if sample { _ = try? store.importSource(SampleSource()) }
        let defaults = UserDefaults(suiteName: "render-\(name)")!
        defaults.removePersistentDomain(forName: "render-\(name)")
        let library = Library(store: store, defaults: defaults, defaultsDomain: "render-\(name)")
        library.refresh()
        return library
    }

    /// The first run on an empty Mac (M6-03): nothing connected; Photos access
    /// declined; and after a cancelled open dialog, which changes nothing.
    static func firstRunScreens(size: CGSize) -> [Screen] {
        let empty = throwawayLibrary("first-run", sample: false)
        let declined = throwawayLibrary("first-run-declined", sample: false)
        declined.simulate("photos-denied")
        return [
            Screen(name: "first-run-empty", size: size, view: AnyView(SourcesView(library: empty, scrolls: false))),
            Screen(name: "first-run-photos-declined", size: size, view: AnyView(SourcesView(library: declined, scrolls: false))),
        ]
    }

    /// Settings › Reset (M6-04): a library with the sample, reset, back on the empty first run.
    static func resetScreens(size: CGSize) async -> [Screen] {
        let library = throwawayLibrary("reset", sample: true)
        let before = Screen(name: "reset-before", size: size, view: AnyView(SourcesView(library: library, scrolls: false)))
        await library.reset()
        return [before, Screen(name: "reset-after", size: size, view: AnyView(SourcesView(library: library, scrolls: false)))]
    }

    /// App Review screenshots (M6-07, M7-02): five statistics of the sample
    /// library only, in the order Brands, Focal lengths, Cameras, Years, Countries,
    /// then Cameras with a date range and the sources grid (M17-05), at 1440 × 900 points (2880 × 1800 pixels), in
    /// the default Cyan accent. Nothing of the user's own appears: a throwaway
    /// store with only the sample, and throwaway settings.
    static func storeScreens() async -> [Screen] {
        let size = CGSize(width: 1440, height: 900)
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let library = throwawayLibrary("store", sample: true)
        var screens: [Screen] = []
        guard let id = library.sample.record?.id else { return screens }
        // M26-02: each screen with defaults of its own, so a remembered choice never reaches another.
        for (index, statisticId) in ["brands", "focalLengths", "cameras", "years", "countries"].enumerated() {
            guard let statistic = Statistic.standard.first(where: { $0.id == statisticId }) else { continue }
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: library.sample.name, isSample: true,
                                        selected: statistic, defaults: freshDefaults("render-store-\(statisticId)"))
            await model.load()
            screens.append(Screen(name: "store/\(index + 1)-\(statisticId)", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
        }
        // 1.1.0 (M17-05): a date range on Cameras, and the sources grid with the sample.
        if let cameras = Statistic.standard.first(where: { $0.id == "cameras" }) {
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: library.sample.name, isSample: true,
                                        selected: cameras, defaults: freshDefaults("render-store-cameras-date-range"))
            await model.load()
            await model.applyRange(DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!))
            screens.append(Screen(name: "store/6-cameras-date-range", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
        }
        screens.append(Screen(name: "store/7-sources", size: size,
                              view: AnyView(SourcesView(library: library, scrolls: false)), accent: cyan))
        // 1.2.0 (M21-02): two split charts, Years by Camera, and Brands by Camera with names inside the segments.
        for (index, statisticId, splitId) in [(8, "years", "camera"), (9, "brands", "camera")] {
            guard let statistic = Statistic.standard.first(where: { $0.id == statisticId }) else { continue }
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: library.sample.name, isSample: true,
                                        selected: statistic, defaults: freshDefaults("render-store-split-\(statisticId)"))
            await model.load()
            await model.applySplit(Split(id: splitId), for: statistic)
            screens.append(Screen(name: "store/\(index)-\(statisticId)-by-\(splitId)", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
        }
        return screens
    }

    /// The sources grid with the sample library, and its eight statistics (M6-01).
    static func sampleScreens(size: CGSize) async -> [Screen] {
        let library = throwawayLibrary("sample", sample: true)
        var screens = [Screen(name: "sample-sources", size: size, view: AnyView(SourcesView(library: library, scrolls: false)))]
        guard let id = library.sample.record?.id else { return screens }
        for statistic in Statistic.standard {
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: library.sample.name, isSample: true, selected: statistic)
            await model.load()
            let name = String(format: "sample-%02d-%@-%@", statistic.number, statistic.id, model.chartStyle(for: statistic).rawValue)
            screens.append(Screen(name: name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false))))
        }
        // One lens on the log axis (M7-01): a cropped-sensor zoom, with the 35mm equivalent under each tick.
        if let statistic = Statistic.standard.first(where: { $0.id == "focalLengths" }) {
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: library.sample.name, isSample: true, selected: statistic)
            await model.load()
            model.lens = "XF18-55mmF2.8-4 R LM OIS"
            await model.loadLensStatistics()
            screens.append(Screen(name: "sample-focalLengths-xf18-55", size: size, view: AnyView(StatisticsView(model: model, scrolls: false))))
        }
        return screens
    }

    /// The smallest window the app allows (M8-01, M8-02): Focal lengths for
    /// every scanned source, all sources and the sample, and Settings, so a label
    /// clipped at the panel's edge or a section below the fold shows up here.
    static func minimumWindowScreens(library: Library) async -> [Screen] {
        let size = ContentView.minimumSize
        guard let focal = Statistic.standard.first(where: { $0.id == "focalLengths" }) else { return [] }
        var sources: [(slug: String, id: Int64?, name: String, sample: Bool)] = library.realSources.compactMap { state in
            guard let record = state.record else { return nil }
            let slug = state.kind == .folder ? "folder-" + state.name.lowercased().replacingOccurrences(of: " ", with: "-") : state.id.lowercased()
            return (slug, record.id, state.name, false)
        }
        if sources.count >= 2 { sources.append(("all-sources", nil, "All sources", false)) }
        let sampleLibrary = throwawayLibrary("minimum-sample", sample: true)
        var store = library.store
        if sources.isEmpty, let id = sampleLibrary.sample.record?.id {
            store = sampleLibrary.store
            sources.append(("sample", id, sampleLibrary.sample.name, true))
        }
        var screens: [Screen] = []
        let defaults = UserDefaults(suiteName: "render-minimum")!
        defaults.removePersistentDomain(forName: "render-minimum")
        for source in sources {
            let model = StatisticsModel(store: store, sourceId: source.id, sourceName: source.name, isSample: source.sample,
                                        selected: focal, defaults: defaults)
            await model.load()
            screens.append(Screen(name: "minimum-window/focalLengths-\(source.slug)", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false))))
        }
        if !sources.contains(where: \.sample), let id = sampleLibrary.sample.record?.id {
            let model = StatisticsModel(store: sampleLibrary.store, sourceId: id, sourceName: sampleLibrary.sample.name, isSample: true,
                                        selected: focal, defaults: defaults)
            await model.load()
            screens.append(Screen(name: "minimum-window/focalLengths-sample", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false))))
        }
        // Every tile state (M9-03), with invented sources so no personal data shows.
        let tileSets: [(name: String, sample: Bool, cases: [String])] = [
            ("tiles-not-connected", false, []),
            ("tiles-declined", false, ["photos-denied"]),
            ("tiles-scanning", true, ["lightroom-scanning", "photos-reading", "folder-scanning"]),
            ("tiles-needs-icloud-details", true, ["lightroom-scanned", "photos-needs-icloud", "folder-long-name"]),
            ("tiles-scanned", true, ["lightroom-scanned", "photos-scanned", "folder-long-name"]),
        ]
        for set in tileSets {
            let tiles = throwawayLibrary("minimum-\(set.name)", sample: set.sample)
            for name in set.cases { tiles.simulate(name) }
            screens.append(Screen(name: "minimum-window/\(set.name)", size: size,
                                  view: AnyView(SourcesView(library: tiles, scrolls: false))))
        }
        // The iCloud note on the statistics screens (M9-02, M10-03), as this Mac
        // shows it (with the button only if linking the file could still add
        // details), and as an account with no Photos library file linked shows it.
        if library.applePhotos.record != nil, let brands = Statistic.standard.first(where: { $0.id == "cameras" }) {
            var targets: [(slug: String, id: Int64?, name: String)] = [("apple-photos", library.applePhotos.record?.id, "Apple Photos")]
            if library.realSources.count >= 2 { targets.append(("all-sources", nil, "All sources")) }
            let thisMac = library.canAddICloudDetails ? "icloud-not-linked" : "icloud-linked"
            for target in targets {
                let model = StatisticsModel(store: library.store, sourceId: target.id, sourceName: target.name, selected: brands, defaults: defaults)
                await model.load()
                screens.append(Screen(name: "minimum-window/statistics-\(target.slug)-\(thisMac)", size: size,
                                      view: AnyView(StatisticsView(model: model, addICloudDetails: library.canAddICloudDetails ? {} : nil,
                                                                   scrolls: false))))
            }
            // An account with nothing linked: the same numbers, offered the button.
            let model = StatisticsModel(store: library.store, sourceId: library.applePhotos.record?.id, sourceName: "Apple Photos",
                                        selected: brands, defaults: defaults)
            await model.load()
            if (model.headerCoverage?.notLocal ?? 0) > 0, !library.canAddICloudDetails {
                screens.append(Screen(name: "minimum-window/statistics-apple-photos-icloud-not-linked", size: size,
                                      view: AnyView(StatisticsView(model: model, addICloudDetails: {}, scrolls: false))))
            }
        }
        screens += await liveScanScreens(library: library, defaults: defaults)
        screens += iCloudOfferScreens(size: size)
        let appearance = Appearance(defaults: UserDefaults(suiteName: "render-minimum-appearance")!)
        appearance.accentChoice = .default
        screens.append(Screen(name: "minimum-window/settings", size: size,
                              view: AnyView(SettingsView(appearance: appearance, scrolls: false)), accent: appearance.colors))
        // M12-02: the Acknowledgements sheet over Settings, its top as it first shows.
        let acknowledgements = ZStack(alignment: .top) {
            SettingsView(appearance: appearance, scrolls: false)
            Color.black.opacity(0.45)
            AcknowledgementsSheet(done: {}, scrolls: false)
                .overlay(Rectangle().stroke(Theme.rule, lineWidth: Theme.ruleWidth))
                .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
        }
        screens.append(Screen(name: "minimum-window/settings-acknowledgements", size: size,
                              view: AnyView(acknowledgements), accent: appearance.colors))
        return screens
    }

    /// M10-01 at the smallest window: statistics while a scan feeds them, and
    /// the tiles of a first scan that can be opened while it runs.
    static func liveScanScreens(library: Library, defaults: UserDefaults) async -> [Screen] {
        let size = ContentView.minimumSize
        var screens: [Screen] = []
        // A first scan, part way: the sample's first 900 items in a throwaway store.
        if let store = try? MediaStore.inMemory(),
           let result = try? store.importSource(PartialSource(SampleSource(), limit: 900)),
           let cameras = Statistic.standard.first(where: { $0.id == "cameras" }) {
            let model = StatisticsModel(store: store, sourceId: result.sourceId, sourceName: "Sample", isSample: true,
                                        selected: cameras, defaults: defaults)
            await model.load()
            model.isPartial = true
            let total = (try? SampleSource().scan { _ in }) ?? 2_000
            let activity = ScanActivity(id: "sample", name: "Sample", status: ScanActivity.sampleStatus,
                                        fraction: 900 / Double(total), stop: .cancelScan("sample"), isLive: true)
            screens.append(Screen(name: "minimum-window/statistics-first-scan-live", size: size,
                                  view: AnyView(StatisticsView(model: model, activities: [activity], scrolls: false))))
        }
        // A Lightroom rescan with All sources open: the earlier results, with progress, until it ends.
        if library.realSources.count >= 2, let lightroom = library.lightroom.record.map({ _ in library.lightroom }),
           let years = Statistic.standard.first(where: { $0.id == "years" }) {
            let model = StatisticsModel(store: library.store, sourceId: nil, sourceName: "All sources", selected: years, defaults: defaults)
            await model.load()
            let progress = ImportProgress(itemsRead: 21_000, expectedTotal: lightroom.photoCount + lightroom.videoCount)
            let activity = ScanActivity(id: lightroom.id, name: lightroom.name,
                                        status: ScanActivity.scanningStatus(progress, kind: .lightroom),
                                        fraction: progress.fraction, stop: .cancelScan(lightroom.id), isLive: false)
            screens.append(Screen(name: "minimum-window/statistics-all-sources-rescan", size: size,
                                  view: AnyView(StatisticsView(model: model, activities: [activity], scrolls: false))))
        }
        // Apple Photos pass two: cameras fill in, with Pause.
        if let id = library.applePhotos.record?.id, let cameras = Statistic.standard.first(where: { $0.id == "cameras" }) {
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: "Apple Photos", selected: cameras, defaults: defaults)
            await model.load()
            model.isPartial = true
            var coverage = library.headerPass.coverage
            coverage.pending = coverage.photos / 3
            coverage.read = max(0, coverage.read - coverage.pending)
            let activity = ScanActivity(id: "applePhotos", name: "Apple Photos", status: ScanActivity.camerasStatus,
                                        fraction: ScanActivity.camerasFraction(coverage), stop: .pauseCameras, isLive: true)
            screens.append(Screen(name: "minimum-window/statistics-apple-photos-reading-cameras", size: size,
                                  view: AnyView(StatisticsView(model: model, activities: [activity], scrolls: false))))
        }
        let tiles = throwawayLibrary("minimum-tiles-first-scan", sample: true)
        for name in ["lightroom-first-scan", "photos-icloud-reading", "folder-scanning"] { tiles.simulate(name) }
        screens.append(Screen(name: "minimum-window/tiles-first-scan", size: size,
                              view: AnyView(SourcesView(library: tiles, scrolls: false))))
        return screens
    }

    /// M11-02: the sheet offering the Photos library file after a first Apple
    /// Photos scan, over the grid as the window shows it (the system draws the
    /// sheet's own frame, which a rendered view cannot), at this Mac's 92.5%
    /// and at the 20% threshold. Invented sources only.
    static func iCloudOfferScreens(size: CGSize) -> [Screen] {
        let tiles = throwawayLibrary("minimum-icloud-offer", sample: false)
        for name in ["lightroom-scanned", "photos-scanned"] { tiles.simulate(name) }
        let estimates = [("this-mac", ICloudEstimate(local: 15, notLocal: 185)), ("threshold", ICloudEstimate(local: 160, notLocal: 40))]
        return estimates.map { slug, estimate in
            let view = ZStack(alignment: .top) {
                SourcesView(library: tiles, scrolls: false)
                Color.black.opacity(0.45)
                ICloudOfferSheet(offer: Library.ICloudOffer(estimate: estimate), choose: {}, notNow: {})
                    .overlay(Rectangle().stroke(Theme.rule, lineWidth: Theme.ruleWidth))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
                    .fixedSize()
            }
            return Screen(name: "minimum-window/icloud-offer-\(slug)", size: size, view: AnyView(view))
        }
    }

    /// M14: the date range band and the fixed layout at the smallest window, on
    /// the sample library (invented, so nothing personal) and, where scanned, on
    /// All sources or the first source of the app's own store.
    static func dateRangeScreens(library: Library) async -> [Screen] {
        let size = ContentView.minimumSize
        let window = CGSize(width: 1280, height: 820)
        let defaults = UserDefaults(suiteName: "render-m14")!
        defaults.removePersistentDomain(forName: "render-m14")
        let sample = throwawayLibrary("m14-sample", sample: true)
        guard let sampleId = sample.sample.record?.id else { return [] }
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        func month(_ key: String) -> Month { Month(key: key)! }
        func model(_ store: MediaStore, _ id: Int64?, _ name: String, _ statisticId: String, range: DateRange?,
                   isSample: Bool = false) async -> StatisticsModel {
            let model = StatisticsModel(store: store, sourceId: id, sourceName: name, isSample: isSample,
                                        selected: statistic(statisticId), defaults: defaults)
            await model.load()
            await model.applyRange(range)
            return model
        }
        func screen(_ name: String, _ model: StatisticsModel, size: CGSize = size, atEnd: Bool = false) -> Screen {
            Screen(name: name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false, listAtEnd: atEnd)))
        }
        var screens: [Screen] = []
        let range = DateRange(first: month("2019-03"), last: month("2021-08"))
        screens.append(screen("band-all-time", await model(sample.store, sampleId, "Sample", "cameras", range: nil, isSample: true)))
        screens.append(screen("band-range", await model(sample.store, sampleId, "Sample", "cameras", range: range, isSample: true)))
        screens.append(screen("band-all-time-1280", await model(sample.store, sampleId, "Sample", "brands", range: nil, isSample: true),
                              size: window))
        screens.append(screen("years-all-time", await model(sample.store, sampleId, "Sample", "years", range: nil, isSample: true)))
        screens.append(screen("years-24-months", await model(sample.store, sampleId, "Sample", "years",
                                                             range: DateRange(first: month("2022-01"), last: month("2023-12")), isSample: true)))
        screens.append(screen("years-25-months", await model(sample.store, sampleId, "Sample", "years",
                                                             range: DateRange(first: month("2022-01"), last: month("2024-01")), isSample: true)))
        screens.append(screen("years-short-range", await model(sample.store, sampleId, "Sample", "years",
                                                               range: DateRange(first: month("2021-09"), last: month("2022-08")), isSample: true)))
        screens.append(screen("years-range-to-newest", await model(sample.store, sampleId, "Sample", "years",
                                                                   range: DateRange(first: month("2019-03"), last: nil), isSample: true)))
        // A phone-only statistic over months with no phone yet.
        screens.append(screen("empty-phone-cameras", await model(sample.store, sampleId, "Sample", "phoneCameras",
                                                                 range: DateRange(first: month("2016-01"), last: month("2016-12")), isSample: true)))
        // A picked lens with no photos in the range (M14-04).
        let lensModel = await model(sample.store, sampleId, "Sample", "focalLengths",
                                    range: DateRange(first: month("2016-01"), last: month("2016-12")), isSample: true)
        lensModel.lens = "XF18-55mmF2.8-4 R LM OIS"
        await lensModel.loadLensStatistics()
        screens.append(screen("empty-lens-in-range", lensModel))
        // A range with no photos at all: a gap between two trips.
        if let store = try? MediaStore.inMemory() {
            var items: [MediaItem] = []
            for (index, date) in ["2019-05-02T10:00:00", "2019-05-03T10:00:00", "2021-08-10T10:00:00", "2021-08-11T10:00:00"].enumerated() {
                var item = MediaItem(sourceItemId: "\(index)", kind: .photo)
                item.captureDate = date
                item.makeRaw = "FUJIFILM"
                item.modelRaw = "X-T3"
                items.append(item)
            }
            var undated = MediaItem(sourceItemId: "u", kind: .photo)
            undated.makeRaw = "FUJIFILM"
            undated.modelRaw = "X-T3"
            items.append(undated)
            if let id = try? store.importSource(ListedSource(items: items)).sourceId {
                screens.append(screen("empty-range", await model(store, id, "Two trips", "brands",
                                                                 range: DateRange(first: month("2020-01"), last: month("2020-12")))))
            }
        }
        for item in Statistic.standard {
            screens.append(screen(String(format: "sample-%02d-%@-range", item.number, item.id),
                                  await model(sample.store, sampleId, "Sample", item.id, range: range, isSample: true)))
        }
        screens.append(screen("cameras-list-at-end", await model(sample.store, sampleId, "Sample", "cameras", range: nil, isSample: true),
                              atEnd: true))
        // The app's own store: All sources, else the first scanned source.
        let own: (id: Int64?, name: String)? = library.realSources.count >= 2 ? (nil, "All sources")
            : library.realSources.first.flatMap { state in state.record.map { ($0.id, state.name) } }
        if let own {
            let probe = await model(library.store, own.id, own.name, "years", range: nil)
            if let end = probe.histogram.end {
                let twoYears = DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12))
                for item in Statistic.standard {
                    screens.append(screen(String(format: "own-%02d-%@-range", item.number, item.id),
                                          await model(library.store, own.id, own.name, item.id, range: twoYears)))
                }
                screens.append(screen("own-band-all-time", probe))
                screens.append(screen("own-cameras-list-at-end", await model(library.store, own.id, own.name, "cameras", range: nil),
                                      atEnd: true))
                screens.append(screen("own-cameras-list-at-end-1280", await model(library.store, own.id, own.name, "cameras", range: nil),
                                      size: window, atEnd: true))
            }
        }
        return screens
    }

    /// Everything rendered for M15.
    static func m15Screens(library: Library) async -> [Screen] {
        await tileScreens() + (await listFitScreens())
    }

    /// M15-04: the sources grid with photo stacks, from invented photos only: a
    /// folder of them scanned for real (choice, reading and saving as in the
    /// app), and Lightroom and Apple Photos shown scanned with invented stacks.
    static func tileScreens() async -> [Screen] {
        let library = throwawayLibrary("m15-tiles", sample: true)
        library.addInventedFolder(named: "Invented trips")
        await library.waitForScans()
        await library.tilePhotos.waitForPicks()
        for name in ["lightroom-scanned", "photos-scanned"] { library.simulate(name) }
        let more = FileManager.default.temporaryDirectory.appending(path: "invented-render-\(UUID().uuidString)", directoryHint: .isDirectory)
        let pictures = ((try? FileManager.default.contentsOfDirectory(at: InventedPhotos.write(into: more), includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { TileThumbnail.jpeg(contentsOf: $0).flatMap(NSImage.init(data:)) }
        if pictures.count >= 9 {
            library.tilePhotos.show([pictures[3], pictures[7], pictures[11 % pictures.count]], for: -1)
            library.tilePhotos.show([pictures[1], pictures[5], pictures[8]], for: -2)
        }
        let folderId = library.folders.first?.record?.id
        FileHandle.standardError.write(Data("tiles: folder stack \(folderId.flatMap { library.tilePhotos.stack(for: $0) }?.images.count ?? 0) photos, saved \(folderId.map { library.tilePhotos.files.saved(for: $0).count } ?? 0)\n".utf8))
        func grid(_ hovered: Bool = false) -> AnyView {
            AnyView(SourcesView(library: library, scrolls: false).environment(\.tilesHovered, hovered))
        }
        var screens = [
            Screen(name: "tiles-stacks", size: ContentView.minimumSize, view: grid()),
            Screen(name: "tiles-stacks-wide", size: CGSize(width: 1920, height: 1080), view: grid()),
            Screen(name: "tiles-stacks-hover", size: ContentView.minimumSize, view: grid(true)),
        ]
        // Screens render after this returns, so the switch is turned off on a library of its own.
        let off = throwawayLibrary("m15-tiles-off", sample: true)
        off.addInventedFolder(named: "Invented trips")
        await off.waitForScans()
        await off.tilePhotos.waitForPicks()
        let savedBefore = off.tilePhotos.files.sourceIds.count
        off.tilePhotos.setEnabled(false, sources: off.realSources, store: off.store)
        FileHandle.standardError.write(Data("tiles: switch off, sources with saved photos \(savedBefore) before, \(off.tilePhotos.files.sourceIds.count) after, folder empty: \(off.tilePhotos.files.isEmpty)\n".utf8))
        screens.append(Screen(name: "tiles-switch-off", size: ContentView.minimumSize,
                              view: AnyView(SourcesView(library: off, scrolls: false))))
        // M15-05: Settings at the smallest window, the switch on and off.
        let appearance = Appearance(defaults: UserDefaults(suiteName: "render-m15-appearance")!)
        appearance.accentChoice = .default
        for on in [true, false] {
            screens.append(Screen(name: "settings-minimum-window-tiles-\(on ? "on" : "off")", size: ContentView.minimumSize,
                                  view: AnyView(SettingsView(appearance: appearance, scrolls: false, tilePhotosOn: on)),
                                  accent: appearance.colors))
        }
        return screens
    }

    /// M15-00: the statistics screen at the smallest window with the most above
    /// the list (a range, the iCloud note with its button, the undated line),
    /// every statistic, on invented photos; and the list ending on whole rows.
    /// Prints how many whole rows each one shows to standard error.
    static func listFitScreens() async -> [Screen] {
        let size = ContentView.minimumSize
        let defaults = UserDefaults(suiteName: "render-m15-fit")!
        defaults.removePersistentDomain(forName: "render-m15-fit")
        let sample = throwawayLibrary("m15-sample", sample: true)
        guard let sampleId = sample.sample.record?.id else { return [] }
        // The sample with a few undated photos added, so the undated line shows too.
        var screens: [Screen] = []
        // Wide enough that every statistic has more rows than fit.
        let range = DateRange(first: Month(key: "2016-06")!, last: Month(key: "2025-06")!)
        let note = ApplePhotosHeaderPass.Coverage(read: 1_200, notLocal: 750)
        for statistic in Statistic.standard {
            let model = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: "Sample", isSample: true,
                                        selected: statistic, defaults: defaults)
            await model.load()
            await model.applyRange(range)
            model.simulateHeaderCoverage(note)
            model.simulateUndated(127)
            screens.append(Screen(name: String(format: "fit-%02d-%@-range-note", statistic.number, statistic.id), size: size,
                                  view: AnyView(StatisticsView(model: model, addICloudDetails: {}, scrolls: false))))
        }
        for id in ["years", "cameras", "lenses"] {
            let model = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: "Sample", isSample: true,
                                        selected: Statistic.standard.first { $0.id == id }!, defaults: defaults)
            await model.load()
            await model.applyRange(nil)
            screens.append(Screen(name: "fit-\(id)-all-time", size: size, view: AnyView(StatisticsView(model: model, scrolls: false))))
            screens.append(Screen(name: "fit-\(id)-all-time-at-end", size: size,
                                  view: AnyView(StatisticsView(model: model, scrolls: false, listAtEnd: true))))
        }
        return screens
    }

    /// Everything rendered for M16: the share cards, full size, from the sample
    /// library; the sheet; the Share image button; and the M16-01 tile fixes.
    static func m16Screens() async -> [Screen] {
        let size = ContentView.minimumSize
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        guard let make = sampleModels("m16") else { return [] }
        func model(_ id: String, range: DateRange? = nil, style: ChartStyle? = nil) async -> StatisticsModel {
            await make(id, range, style)
        }
        var screens = await cardScreens(model: make)
        // The screen with its Share image button, and greyed with nothing to draw.
        let cameras = await model("cameras")
        screens.append(Screen(name: "statistics-share-button", size: size, view: AnyView(StatisticsView(model: cameras, scrolls: false)), accent: cyan))
        let empty = await model("phoneCameras", range: DateRange(first: Month(key: "2016-01")!, last: Month(key: "2016-12")!))
        screens.append(Screen(name: "statistics-share-button-disabled", size: size,
                              view: AnyView(StatisticsView(model: empty, scrolls: false)), accent: cyan))
        // The sheet over the statistics screen, at the smallest window (the system draws the sheet's own frame).
        if let image = ShareImage.make(model: cameras, accent: cyan) {
            FileHandle.standardError.write(Data("sheet: \(image.png.count / 1024) KB PNG, file \(image.fileURL?.lastPathComponent ?? "none")\n".utf8))
            let sheet = ZStack(alignment: .top) {
                StatisticsView(model: cameras, scrolls: false)
                Color.black.opacity(0.45)
                ShareImageSheet(share: image, done: {})
                    .overlay(Rectangle().stroke(Theme.rule, lineWidth: Theme.ruleWidth))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
                    .fixedSize()
            }
            screens.append(Screen(name: "sheet-minimum-window", size: size, view: AnyView(sheet), accent: cyan))
        }
        screens += await tileFixScreens()
        return screens
    }

    /// Statistics models of the sample library on a throwaway store and
    /// defaults, for a statistic, a range and a chart style.
    static func sampleModels(_ name: String) -> ((String, DateRange?, ChartStyle?) async -> StatisticsModel)? {
        let sample = throwawayLibrary("\(name)-sample", sample: true)
        guard let sampleId = sample.sample.record?.id else { return nil }
        var made = 0
        return { id, range, style in
            // Defaults of its own for each model (M20-04): a split is remembered in them, and
            // a screen is drawn after every model is made, so they must not share one.
            made += 1
            let defaults = freshDefaults("render-\(name)-\(made)")
            let statistic = Statistic.standard.first { $0.id == id }!
            if let style { defaults.set(style.rawValue, forKey: "chartStyle.\(id)") } else { defaults.removeObject(forKey: "chartStyle.\(id)") }
            let model = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: "Sample", isSample: true,
                                        selected: statistic, defaults: defaults)
            await model.load()
            await model.applyRange(range)
            return model
        }
    }

    /// Throwaway defaults, emptied.
    static func freshDefaults(_ suite: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Everything rendered for M17: the share cards again, with layout B of four
    /// (M17-00); the sources grid's hover and keyboard selection (M17-02); the
    /// store screenshots, with a date range and the sources grid (M17-05).
    static func m17Screens() async -> [Screen] {
        guard let make = sampleModels("m17") else { return [] }
        var screens = await cardScreens(variants: true, model: make)
        screens += await gridStateScreens()
        screens += await storeScreens()
        return screens
    }

    /// Everything rendered for M19: every share card in the layout the app gives it
    /// (M19-02: Years and Years by month in the tall panel).
    static func m19Screens() async -> [Screen] {
        guard let make = sampleModels("m19") else { return [] }
        return await cardScreens(model: make) + splitScreens(make)
    }

    /// Everything rendered for M20: the M19 split screens again (now with each bar's own,
    /// shared series that follow the range, the list's strip and "mostly" line), hover,
    /// the nothing-to-split note, and the split share cards beside their plain ones.
    static func m20Screens() async -> [Screen] {
        guard let make = sampleModels("m20") else { return [] }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        var screens = await splitScreens(make)
        // M20-02: a segment hovered, with each rule, and a legend item.
        func hovered(_ name: String, _ statisticId: String, _ splitId: String, row: (StatisticsModel) -> String?,
                     segment: (SplitSummary, String) -> HoveredSegment?) async {
            let model = await make(statisticId, nil, nil)
            await model.applySplit(Split(id: splitId), for: model.selected)
            guard let split = model.splitSummary(for: model.selected) else { return }
            let key = row(model)
            model.hoveredKey = key
            model.hoveredSegment = segment(split, key ?? "")
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        let secondRow: (StatisticsModel) -> String? = { $0.summary(for: $0.selected)?.chartRows.dropFirst().first?.key }
        await hovered("hover-1-years-by-camera-segment", "years", "camera", row: { $0.summary(for: $0.selected)?.chartRows.last?.key }) { split, _ in
            split.series.first.map { HoveredSegment(series: $0.id, row: nil) }
        }
        await hovered("hover-2-cameras-by-lens-segment", "cameras", "lensName", row: secondRow) { split, row in
            HoveredSegment(series: SplitSummary.rankId(0), row: row)
        }
        await hovered("hover-3-cameras-by-lens-legend-second", "cameras", "lensName", row: { _ in nil }) { _, _ in
            HoveredSegment(series: SplitSummary.rankId(1), row: nil)
        }
        await hovered("hover-4-countries-by-camera-legend", "countries", "camera", row: { _ in nil }) { split, _ in
            split.series.dropFirst().first.map { HoveredSegment(series: $0.id, row: nil) }
        }
        // M20-05: nothing to split. Invented photos have no place, so Cameras by Country is all Unknown.
        let nowhere = throwawayLibrary("m20-nowhere", sample: false)
        nowhere.addInventedFolder(named: "Invented trips")
        await nowhere.waitForScans()
        if let id = nowhere.scannedSources.first?.record?.id {
            let cameras = Statistic.standard.first { $0.id == "cameras" }!
            let model = StatisticsModel(store: nowhere.store, sourceId: id, sourceName: "Invented trips", selected: cameras,
                                        defaults: freshDefaults("render-m20-nowhere"))
            await model.load()
            await model.applySplit(Split(id: "country"), for: cameras)
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + "edge-1-nothing-to-split", size: size,
                                      view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        // M20-05: an empty range with a split on.
        let empty = await make("cameras", DateRange(first: Month(key: "1990-01")!, last: Month(key: "1990-12")!), nil)
        await empty.applySplit(Split(id: "lensName"), for: empty.selected)
        for (folder, size) in sizes {
            screens.append(Screen(name: folder + "edge-2-empty-range-split", size: size,
                                  view: AnyView(StatisticsView(model: empty, scrolls: false)), accent: cyan))
        }
        screens += await splitCardScreens(make)
        return screens
    }

    /// Everything rendered for M21, from the sample, invented photos and the invented store:
    /// - M21-00a: the "mostly" line that keeps its value (Cameras by Lens, a phone lens on its
    ///   own camera's row without the camera's name, at both sizes and on the large store at
    ///   the smallest window), hover on a phone lens, and the Cameras by Lens card;
    /// - M21-00c: Lenses by Camera, now each bar's own;
    /// - M21-02: the store screenshots (`store/`), with two split charts;
    /// - M21-03: the sources grid and a share card, for the new mark.
    static func m21Screens() async -> [Screen] {
        guard let make = sampleModels("m21") else { return [] }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        let long = DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!)
        var screens: [Screen] = []
        func add(_ name: String, _ model: StatisticsModel) {
            if let split = model.splitSummary(for: model.selected) {
                let mostly = split.mostly.values.map { "\($0.label) \(Int(($0.share * 100).rounded()))%" }.sorted().joined(separator: ", ")
                FileHandle.standardError.write(Data("\(name): mostly \(mostly)\n".utf8))
            }
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        for (name, statisticId, splitId, range) in [("00a-cameras-by-lens", "cameras", "lensName", nil as DateRange?),
                                                    ("00c-lenses-by-camera", "lenses", "camera", nil),
                                                    ("00c-lenses-by-camera-range", "lenses", "camera", long)] {
            let model = await make(statisticId, range, nil)
            await model.applySplit(Split(id: splitId), for: model.selected)
            add(name, model)
        }
        // A phone lens hovered on its own camera's bar: "MAIN · 70 · 70%".
        let hovered = await make("cameras", nil, nil)
        await hovered.applySplit(Split(id: "lensName"), for: hovered.selected)
        let iPhone = "Apple · iPhone 13"
        hovered.hoveredKey = iPhone
        hovered.hoveredSegment = HoveredSegment(series: SplitSummary.rankId(0), row: iPhone)
        add("00a-hover-phone-lens", hovered)
        // The large invented store, at all time and with a range, with two cameras of long lens names
        // added (renders only): names the "mostly" line must shorten, at the smallest window.
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil,
           (try? store.importSource(LongLensNamesSource())) != nil {
            let range = DateRange(first: Month(key: "2018-01")!, last: Month(key: "2021-12")!)
            for (statisticId, splitId, ranged) in [("cameras", "lensName", false), ("cameras", "lensName", true),
                                                   ("lenses", "camera", false), ("lenses", "camera", true)] {
                let statistic = Statistic.standard.first { $0.id == statisticId }!
                let shown = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic,
                                            defaults: freshDefaults("render-m21-large-\(statisticId)-\(ranged)"))
                await shown.load()
                await shown.applyRange(ranged ? range : nil)
                await shown.applySplit(Split(id: splitId), for: statistic)
                add("large/\(statisticId)-by-\(splitId)\(ranged ? "-range" : "")", shown)
            }
        }
        // The share card of Cameras by Lens: the iPhone's row reads "MOSTLY MAIN".
        let card = await make("cameras", nil, nil)
        await card.applySplit(Split(id: "lensName"), for: card.selected)
        if let view = ShareCardView(model: card, accent: cyan) {
            screens.append(Screen(name: "cards/split-cameras-by-lens", size: ShareCardView.size, view: AnyView(view), accent: cyan,
                                  scale: ShareCardView.scale))
        }
        // M21-03: the new mark on the sources grid and on a share card's footer.
        let grid = throwawayLibrary("m21-grid", sample: true)
        grid.addInventedFolder(named: "Invented trips")
        await grid.waitForScans()
        await grid.tilePhotos.waitForPicks()
        for (folder, size) in sizes {
            screens.append(Screen(name: folder + "03-sources-grid", size: size, view: AnyView(SourcesView(library: grid, scrolls: false)), accent: cyan))
        }
        let brands = await make("brands", nil, nil)
        if let view = ShareCardView(model: brands, accent: cyan) {
            screens.append(Screen(name: "cards/03-brands", size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
        }
        screens += await storeScreens()
        return screens
    }

    /// Everything rendered for M23, at 1440 × 900 points (2880 × 1800 pixels) and at the
    /// smallest window, from the sample: six statistics over time, Lenses over time with a
    /// range of 24 months or fewer, Cameras as Bars, and the switch with three choices; from
    /// the large invented store at the smallest window, Lenses and Cameras over time across
    /// its whole span. Each model has defaults of its own (`sampleModels`).
    static func m23Screens() async -> [Screen] {
        guard let make = sampleModels("m23") else { return [] }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        var screens: [Screen] = []
        func add(_ name: String, _ model: StatisticsModel, sizes: [(String, CGSize)] = sizes) {
            if let grid = model.overTimeSummary(for: model.selected) {
                let most = grid.largest.map { "\($0.count) in \(grid.columns[$0.column].longLabel)" } ?? "none"
                FileHandle.standardError.write(Data(("\(name): \(grid.rows.count) rows × \(grid.columns.count) columns"
                    + " (\(grid.columns.first?.label ?? "") to \(grid.columns.last?.label ?? "")), most \(most), undated \(grid.undated)\n").utf8))
            }
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        for (number, id) in ["lenses", "cameras", "brands", "countries", "focalRanges", "phoneCameras"].enumerated() {
            add("\(number + 1)-\(id)-over-time", await make(id, nil, .overTime))
        }
        let short = DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)
        add("7-lenses-over-time-18-months", await make("lenses", short, .overTime))
        // Cameras as Bars: the 1.2.0 chart, number for number, with the switch's three choices.
        add("8-cameras-bars", await make("cameras", nil, .bar))
        // The switch on a statistic with two kinds (Years has one: Bars).
        add("9-years-switch-one-choice", await make("years", nil, nil))
        // The large invented store, its whole span, at the smallest window.
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil {
            for id in ["lenses", "cameras"] {
                let statistic = Statistic.standard.first { $0.id == id }!
                let defaults = freshDefaults("render-m23-large-\(id)")
                defaults.set(ChartStyle.overTime.rawValue, forKey: "chartStyle.\(id)")
                let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic, defaults: defaults)
                await model.load()
                add("large/\(id)-over-time", model, sizes: [("minimum-window/", ContentView.minimumSize)])
            }
        }
        return screens
    }

    /// Everything rendered for M24: the M23 set again under its file names, so before and
    /// after compare by name; Lenses over time with a range of three years (three columns
    /// filling the panel); Years and Focal lengths with no switch; and from the large invented
    /// store with its long lens names, Lenses over time at the smallest window.
    static func m24Screens() async -> [Screen] {
        var screens = await m23Screens()
        guard let make = sampleModels("m24") else { return screens }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ model: StatisticsModel, sizes: [(String, CGSize)] = sizes) {
            if let grid = model.overTimeSummary(for: model.selected) {
                FileHandle.standardError.write(Data(("\(name): \(grid.rows.count) rows × \(grid.columns.count) columns"
                    + " (\(grid.columns.first?.label ?? "") to \(grid.columns.last?.label ?? "")), \(grid.mostLine ?? "no most line")\n").utf8))
            }
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        let threeYears = DateRange(first: Month(key: "2021-01")!, last: Month(key: "2023-12")!)
        add("10-lenses-over-time-three-years", await make("lenses", threeYears, .overTime))
        add("11-years-no-switch", await make("years", nil, nil))
        // A hovered cell (M24-02): X-T3 in 2022 lights its row and column, and its list row
        // gives the cell's numbers.
        let hovered = await make("cameras", nil, .overTime)
        if let grid = hovered.overTimeSummary(for: hovered.selected), let row = grid.rows.first(where: { $0.row.label == "X-T3" }),
           let column = grid.columns.firstIndex(where: { $0.key == "2022" }) {
            hovered.hoveredKey = row.row.key
            hovered.hoveredColumn = "2022"
            hovered.hoveredCellLine = grid.cellLine(row: row, column: column)
        }
        add("13-cameras-hovered-cell", hovered)
        add("12-focalLengths-no-switch", await make("focalLengths", nil, nil))
        // The long lens names in capitals (M21's renders only) on Lenses over time: no name runs
        // off the panel's left edge.
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil,
           (try? store.importSource(LongLensNamesSource())) != nil {
            let lenses = Statistic.standard.first { $0.id == "lenses" }!
            let defaults = freshDefaults("render-m24-long-names")
            defaults.set(ChartStyle.overTime.rawValue, forKey: "chartStyle.lenses")
            let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: lenses, defaults: defaults)
            await model.load()
            add("large/lenses-over-time-long-names", model, sizes: [("minimum-window/", ContentView.minimumSize), ("", CGSize(width: 1440, height: 900))])
        }
        // M24-04: the Over time cards, one per statistic and one with months.
        let short = DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)
        let cards: [(String, String, DateRange?)] = ["lenses", "cameras", "brands", "countries", "focalRanges", "phoneCameras"].enumerated()
            .map { ("cards/over-time-\($0.offset + 1)-\($0.element)", $0.element, nil) } + [("cards/over-time-7-lenses-18-months", "lenses", short)]
        for (file, id, range) in cards {
            let model = await make(id, range, .overTime)
            guard let view = ShareCardView(model: model, accent: cyan) else { continue }
            FileHandle.standardError.write(Data("card \(file): \(view.card.context) · \(view.card.rows.count) rows · \(view.card.layout)\n".utf8))
            screens.append(Screen(name: file, size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
        }
        return screens
    }

    /// M25: the saved views (the strip with "SAVED · 3", the list open with three views and
    /// one ticked, empty, at twenty; the sheet with a suggested name and with "Replace") and
    /// the split by Focal range.
    static func m25Screens() async -> [Screen] {
        var screens: [Screen] = []
        guard let make = sampleModels("m25") else { return screens }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = sizes) {
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan))
            }
        }
        func month(_ key: String) -> Month { Month(key: key)! }
        // Three views, the screen on the second: Cameras by Lens, 2019 – 2023.
        let three = await make("cameras", nil, .bar)
        let range = DateRange(first: month("2019-01"), last: month("2023-12"))
        let views: [(String, SavedView)] = [
            ("Lenses over time", SavedView(statistic: "lenses", chartKind: .overTime, split: nil, range: nil, lens: nil)),
            ("Cameras by Lens · 2019 – 2023", SavedView(statistic: "cameras", chartKind: .bar, split: "lensName", range: range, lens: nil)),
            ("Brands", SavedView(statistic: "brands", chartKind: .pie, split: nil, range: nil, lens: nil)),
        ]
        for (name, view) in views { three.savedViews.save(view, as: name) }
        three.apply(views[1].1)
        await three.load()
        await three.countSplitIfNeeded()
        FileHandle.standardError.write(Data("saved: \(three.savedViews.views.views.map(\.name)), ticked \(three.savedViews.views.matching(three.savedState)?.name ?? "none")\n".utf8))
        add("1-strip-saved-3", StatisticsView(model: three, scrolls: false))
        add("2-saved-list-three-one-ticked", StatisticsView(model: three, scrolls: false)
            .environment(\.savedListDrawnOpen, true).environment(\.savedListDrawnHover, "Brands"))
        let empty = await make("cameras", nil, .bar)
        add("3-saved-list-empty", StatisticsView(model: empty, scrolls: false).environment(\.savedListDrawnOpen, true))
        let twenty = await make("lenses", nil, .overTime)
        let ids = ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "countries"]
        for index in 0..<SavedViews.limit {
            let id = ids[index % ids.count]
            let state = SavedView(statistic: id, chartKind: .bar, split: nil,
                                  range: DateRange(first: month(String(format: "%04d-01", 2016 + index % 10)), last: month(String(format: "%04d-12", 2016 + index % 10))), lens: nil)
            twenty.savedViews.save(state, as: state.suggestedName(in: twenty.histogram))
        }
        add("4-saved-list-twenty", StatisticsView(model: twenty, scrolls: false).environment(\.savedListDrawnOpen, true))
        // The sheet: a suggested name, and a name that exists.
        let state = three.savedState
        let request = SaveViewRequest(state: state, suggested: state.suggestedName(in: three.histogram), kept: state.keptLine(in: three.histogram))
        // The sheet over the screen, where a sheet comes down from the window's top edge.
        func overScreen(_ sheet: SaveViewSheet) -> some View {
            ZStack(alignment: .top) {
                StatisticsView(model: three, scrolls: false)
                Color.black.opacity(0.25)
                sheet.overlay(Rectangle().stroke(Theme.rule, lineWidth: 1)).shadow(radius: 12)
            }
        }
        add("5-sheet-suggested-name", overScreen(SaveViewSheet(request: request, exists: { _ in false }, save: { _ in }, cancel: {},
                                                               drawnForRender: true)))
        let replacing = SaveViewRequest(state: state, suggested: views[1].0, kept: request.kept)
        add("6-sheet-replace", overScreen(SaveViewSheet(request: replacing, exists: { three.savedViews.views.contains(named: $0) },
                                                        save: { _ in }, cancel: {}, drawnForRender: true)))

        // M25-04: split by Focal range on the six statistics, and Years by month.
        let focal = Split(id: "focalRange")!
        func log(_ name: String, _ model: StatisticsModel) {
            guard let split = model.splitSummary(for: model.selected) else { return }
            let mostly = (model.summary(for: model.selected)?.listRows ?? []).prefix(2).compactMap { split.mostly[$0.key] }
                .map { "MOSTLY \($0.label.uppercased()) · \(Int(($0.share * 100).rounded()))%" }
            FileHandle.standardError.write(Data("\(name): \(split.series.map(\.label)) \(mostly)\n".utf8))
        }
        let short = DateRange(first: month("2022-01"), last: month("2023-06"))
        let pairs: [(String, String, DateRange?)] = [
            ("7-cameras-by-focal-range", "cameras", nil), ("8-lenses-by-focal-range", "lenses", nil),
            ("9-brands-by-focal-range", "brands", nil), ("10-countries-by-focal-range", "countries", nil),
            ("11-phone-cameras-by-focal-range", "phoneCameras", nil), ("12-years-by-focal-range", "years", nil),
            ("13-years-by-focal-range-months", "years", short),
        ]
        for (name, id, range) in pairs {
            let model = await make(id, range, .bar)
            await model.applySplit(focal, for: model.selected)
            log(name, model)
            add(name, StatisticsView(model: model, scrolls: false))
        }
        // The large invented store at the minimum window: Cameras and Lenses by Focal range.
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil {
            for (name, id) in [("large/cameras-by-focal-range", "cameras"), ("large/lenses-by-focal-range", "lenses")] {
                let defaults = freshDefaults("render-m25-\(id)")
                defaults.set(ChartStyle.bar.rawValue, forKey: "chartStyle.\(id)")
                let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources",
                                            selected: Statistic.standard.first { $0.id == id }!, defaults: defaults)
                await model.load()
                await model.applySplit(focal, for: model.selected)
                log(name, model)
                add(name, StatisticsView(model: model, scrolls: false), sizes: [("minimum-window/", ContentView.minimumSize)])
            }
        }
        // Every one of the nine ranges and Unknown, on an invented store: the legend's longest.
        if let store = try? MediaStore.inMemory() {
            if (try? store.importSource(NineFocalRangesSource())) != nil {
                let defaults = freshDefaults("render-m25-nine")
                defaults.set(ChartStyle.bar.rawValue, forKey: "chartStyle.cameras")
                let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources",
                                            selected: Statistic.standard.first { $0.id == "cameras" }!, defaults: defaults)
                await model.load()
                await model.applySplit(focal, for: model.selected)
                log("14-legend-all-nine-ranges", model)
                add("14-legend-all-nine-ranges", StatisticsView(model: model, scrolls: false), sizes: [("minimum-window/", ContentView.minimumSize)])
            }
        }
        // The cards: Cameras and Years by Focal range.
        for (file, id) in [("cards/cameras-by-focal-range", "cameras"), ("cards/years-by-focal-range", "years")] {
            let model = await make(id, nil, .bar)
            await model.applySplit(focal, for: model.selected)
            guard let view = ShareCardView(model: model, accent: cyan) else { continue }
            FileHandle.standardError.write(Data("card \(file): \(view.card.context) · \(view.card.rows.count) rows\n".utf8))
            screens.append(Screen(name: file, size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
        }
        return screens
    }

    /// Everything rendered for M26:
    /// - M26-00a: hover at the minimum window: Cameras with its longest list row hovered (Pie),
    ///   Cameras by Focal range with a segment hovered, Brands with a slice hovered;
    /// - M26-00b, c: every Focal range screen and card of M25 again, under its M25 file name, in
    ///   the new shades, and the card with all nine ranges (its legend's third line);
    /// - M26-00d: the sheet's kept line with a split;
    /// - M26-02: the store screenshots (`store/`), 1.2.0's nine and four of 1.3.0.
    static func m26Screens() async -> [Screen] {
        var screens: [Screen] = []
        guard let make = sampleModels("m26") else { return screens }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let minimum = [("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)]) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func longest(_ model: StatisticsModel) -> String? {
            (model.summary(for: model.selected)?.listRows ?? []).filter { !$0.isOther }.max { $0.label.count < $1.label.count }?.key
        }
        let focal = Split(id: "focalRange")!
        // M26-00a: hover at the minimum window.
        let cameras = await make("cameras", nil, .pie)
        cameras.hoveredKey = longest(cameras)
        add("hover-1-cameras-row-pie", StatisticsView(model: cameras, scrolls: false), sizes: minimum)
        let camerasByFocal = await make("cameras", nil, .bar)
        await camerasByFocal.applySplit(focal, for: camerasByFocal.selected)
        if let split = camerasByFocal.splitSummary(for: camerasByFocal.selected),
           let row = camerasByFocal.summary(for: camerasByFocal.selected)?.chartRows.first {
            camerasByFocal.hoveredKey = row.key
            // The bar's largest range.
            let largest = split.series.filter { $0.kind != .unknown }.max { $0.total < $1.total }
            camerasByFocal.hoveredSegment = largest.map { HoveredSegment(series: $0.id, row: nil) }
        }
        add("hover-2-cameras-by-focal-range-segment", StatisticsView(model: camerasByFocal, scrolls: false), sizes: minimum)
        let brands = await make("brands", nil, .pie)
        brands.hoveredKey = longest(brands)
        add("hover-3-brands-slice", StatisticsView(model: brands, scrolls: false), sizes: minimum)

        // M26-00d: the sheet's kept line with a split on: no chart kind.
        let kept = await make("cameras", nil, .pie)
        await kept.applySplit(focal, for: kept.selected)
        let state = kept.savedState
        let request = SaveViewRequest(state: state, suggested: state.suggestedName(in: kept.histogram), kept: state.keptLine(in: kept.histogram))
        FileHandle.standardError.write(Data("kept line: \(request.kept)\n".utf8))
        add("sheet-kept-line-split", ZStack(alignment: .top) {
            StatisticsView(model: kept, scrolls: false)
            Color.black.opacity(0.25)
            SaveViewSheet(request: request, exists: { _ in false }, save: { _ in }, cancel: {}, drawnForRender: true)
                .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1)).shadow(radius: 12)
        }, sizes: [("", CGSize(width: 1440, height: 900))] + minimum)

        // M26-00b, c: the M25 Focal range screens and cards again, under their M25 names.
        screens += await focalRangeScreens(make, folder: "focal-range/")
        // M26-02: the store screenshots.
        screens += await storeScreens()
        screens += await store130Screens()
        return screens
    }

    /// M25-04's Focal range screens and cards (re-rendered in M26 under the same names, in
    /// `folder`), and the card with all nine ranges (M26-00c).
    static func focalRangeScreens(_ make: (String, DateRange?, ChartStyle?) async -> StatisticsModel, folder: String) async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = sizes) {
            for (sub, size) in sizes { screens.append(Screen(name: folder + sub + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func month(_ key: String) -> Month { Month(key: key)! }
        let focal = Split(id: "focalRange")!
        func log(_ name: String, _ model: StatisticsModel) {
            guard let split = model.splitSummary(for: model.selected) else { return }
            let shades = split.series.map { ChartPalette.splitColor($0.kind, accent: cyan).hexString }
            FileHandle.standardError.write(Data("\(name): \(zip(split.series.map(\.label), shades).map { "\($0) \($1)" })\n".utf8))
        }
        let short = DateRange(first: month("2022-01"), last: month("2023-06"))
        let pairs: [(String, String, DateRange?)] = [
            ("7-cameras-by-focal-range", "cameras", nil), ("8-lenses-by-focal-range", "lenses", nil),
            ("9-brands-by-focal-range", "brands", nil), ("10-countries-by-focal-range", "countries", nil),
            ("11-phone-cameras-by-focal-range", "phoneCameras", nil), ("12-years-by-focal-range", "years", nil),
            ("13-years-by-focal-range-months", "years", short),
        ]
        for (name, id, range) in pairs {
            let model = await make(id, range, .bar)
            await model.applySplit(focal, for: model.selected)
            log(name, model)
            add(name, StatisticsView(model: model, scrolls: false))
        }
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil {
            for (name, id) in [("large/cameras-by-focal-range", "cameras"), ("large/lenses-by-focal-range", "lenses")] {
                let defaults = freshDefaults("render-\(folder)-\(id)")
                defaults.set(ChartStyle.bar.rawValue, forKey: "chartStyle.\(id)")
                let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources",
                                            selected: Statistic.standard.first { $0.id == id }!, defaults: defaults)
                await model.load()
                await model.applySplit(focal, for: model.selected)
                log(name, model)
                add(name, StatisticsView(model: model, scrolls: false), sizes: [("minimum-window/", ContentView.minimumSize)])
            }
        }
        if let store = try? MediaStore.inMemory(), (try? store.importSource(NineFocalRangesSource())) != nil {
            let defaults = freshDefaults("render-\(folder)-nine")
            defaults.set(ChartStyle.bar.rawValue, forKey: "chartStyle.cameras")
            let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources",
                                        selected: Statistic.standard.first { $0.id == "cameras" }!, defaults: defaults)
            await model.load()
            await model.applySplit(focal, for: model.selected)
            log("14-legend-all-nine-ranges", model)
            add("14-legend-all-nine-ranges", StatisticsView(model: model, scrolls: false), sizes: [("minimum-window/", ContentView.minimumSize)])
            // M26-00c: the card with all nine: its legend on three lines, no name cut.
            if let view = ShareCardView(model: model, accent: cyan) {
                screens.append(Screen(name: folder + "cards/all-nine-ranges", size: ShareCardView.size, view: AnyView(view), accent: cyan,
                                      scale: ShareCardView.scale))
            }
        }
        for (file, id) in [("cards/cameras-by-focal-range", "cameras"), ("cards/years-by-focal-range", "years")] {
            let model = await make(id, nil, .bar)
            await model.applySplit(focal, for: model.selected)
            guard let view = ShareCardView(model: model, accent: cyan) else { continue }
            screens.append(Screen(name: folder + file, size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
        }
        return screens
    }

    /// M26-02: the four store screenshots of 1.3.0, after 1.2.0's nine (`storeScreens`), from
    /// the sample in the default Cyan, each with defaults of its own.
    static func store130Screens() async -> [Screen] {
        var screens: [Screen] = []
        guard let make = sampleModels("store130") else { return screens }
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let size = CGSize(width: 1440, height: 900)
        func add(_ name: String, _ view: some View) { screens.append(Screen(name: "store/" + name, size: size, view: AnyView(view), accent: cyan)) }
        add("10-lenses-over-time", StatisticsView(model: await make("lenses", nil, .overTime), scrolls: false))
        add("11-cameras-over-time", StatisticsView(model: await make("cameras", nil, .overTime), scrolls: false))
        let focal = await make("cameras", nil, .bar)
        await focal.applySplit(Split(id: "focalRange"), for: focal.selected)
        add("12-cameras-by-focal-range", StatisticsView(model: focal, scrolls: false))
        // Cameras by Lens with the Saved list open on three views, the second ticked.
        let saved = await make("cameras", nil, .bar)
        let views: [(String, SavedView)] = [
            ("Lenses over time", SavedView(statistic: "lenses", chartKind: .overTime, split: nil, range: nil, lens: nil)),
            ("Cameras by Lens", SavedView(statistic: "cameras", chartKind: .bar, split: "lensName", range: nil, lens: nil)),
            ("Brands", SavedView(statistic: "brands", chartKind: .pie, split: nil, range: nil, lens: nil)),
        ]
        for (name, view) in views { saved.savedViews.save(view, as: name) }
        saved.apply(views[1].1)
        await saved.load()
        await saved.countSplitIfNeeded()
        FileHandle.standardError.write(Data("store saved: ticked \(saved.savedViews.views.matching(saved.savedState)?.name ?? "none")\n".utf8))
        add("13-saved-views", StatisticsView(model: saved, scrolls: false).environment(\.savedListDrawnOpen, true))
        return screens
    }

    /// M20-06: the split share cards, each beside its plain card.
    static func splitCardScreens(_ make: (String, DateRange?, ChartStyle?) async -> StatisticsModel) async -> [Screen] {
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let short = DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)
        let cards: [(name: String, statistic: String, split: String, range: DateRange?)] = [
            ("cameras-by-lens", "cameras", "lensName", nil),
            ("brands-by-camera", "brands", "camera", nil),
            ("years-by-camera", "years", "camera", nil),
            ("month-by-camera", "years", "camera", short),
            ("countries-by-camera", "countries", "camera", nil),
            ("cameras-by-country", "cameras", "country", nil),
        ]
        var screens: [Screen] = []
        for card in cards {
            for split in [nil, card.split] {
                let model = await make(card.statistic, card.range, split == nil ? nil : nil)
                await model.applySplit(split.flatMap(Split.init(id:)), for: model.selected)
                guard let view = ShareCardView(model: model, accent: cyan) else { continue }
                let file = "cards/split-\(card.name)\(split == nil ? "-plain" : "")"
                FileHandle.standardError.write(Data("card \(file): \(view.card.context) · \(view.card.rows.count) rows · chart total \(view.card.total)\n".utf8))
                screens.append(Screen(name: file, size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
            }
        }
        return screens
    }

    /// M19-04/05: split charts of the sample, at 2880 × 1800 and at the smallest window;
    /// the Split by list open; and every allowed pair with a date range at the smallest
    /// window, to see the whole chart and the legend fit there.
    static func splitScreens(_ make: (String, DateRange?, ChartStyle?) async -> StatisticsModel) async -> [Screen] {
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        let short = DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)
        let long = DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!)
        let shots: [(name: String, statistic: String, split: String?, range: DateRange?)] = [
            ("split-1-cameras-by-lens", "cameras", "lensName", nil),
            ("split-2-years-by-camera", "years", "camera", nil),
            ("split-3-month-by-camera", "years", "camera", short),
            ("split-4-countries-by-camera", "countries", "camera", nil),
            ("split-5-focalRanges-by-lens", "focalRanges", "lensName", nil),
            ("split-6-brands-by-country", "brands", "country", nil),
            ("split-7-cameras-by-country", "cameras", "country", nil),
            ("split-8-cameras-no-split", "cameras", nil, nil),
        ]
        var screens: [Screen] = []
        func model(_ statisticId: String, _ splitId: String?, _ range: DateRange?) async -> StatisticsModel {
            let model = await make(statisticId, range, nil)
            let statistic = model.selected
            await model.applySplit(splitId.flatMap(Split.init(id:)), for: statistic)
            if let split = model.splitSummary(for: statistic) {
                let line = split.series.map { "\($0.label) \($0.total)" }.joined(separator: ", ")
                FileHandle.standardError.write(Data("split \(statisticId) by \(splitId ?? "-"): \(line)\n".utf8))
            }
            return model
        }
        for shot in shots {
            let shown = await model(shot.statistic, shot.split, shot.range)
            for (folder, size) in sizes {
                screens.append(Screen(name: folder + shot.name, size: size, view: AnyView(StatisticsView(model: shown, scrolls: false)), accent: cyan))
            }
        }
        let open = await model("cameras", "lensName", nil)
        for (folder, size) in sizes {
            screens.append(Screen(name: folder + "split-9-list-open", size: size,
                                  view: AnyView(StatisticsView(model: open, scrolls: false).environment(\.splitListDrawnOpen, true)), accent: cyan))
        }
        // The fold on a big library: twelve cameras and "Smaller items", fifteen lenses, twelve
        // countries, with the legend and a range, from the invented store of about 88,000 photos.
        if let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil {
            let range = DateRange(first: Month(key: "2018-01")!, last: Month(key: "2021-12")!)
            // M20-00b: Brands by Camera and Cameras by Lens, each bar's own, are the review of that rule.
            for (statisticId, splitId, ranged) in [("cameras", "lensName", true), ("cameras", "country", false), ("lenses", "camera", true),
                                                   ("countries", "camera", true), ("years", "country", false),
                                                   ("brands", "camera", false), ("cameras", "lensName", false)] {
                let statistic = Statistic.standard.first { $0.id == statisticId }!
                let defaults = freshDefaults("render-large-\(statisticId)-\(splitId)-\(ranged)")
                let shown = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic, defaults: defaults)
                await shown.load()
                await shown.applyRange(ranged ? range : nil)
                await shown.applySplit(Split(id: splitId), for: statistic)
                for (folder, size) in sizes {
                    screens.append(Screen(name: folder + "large/\(statisticId)-by-\(splitId)\(ranged ? "-range" : "")", size: size,
                                          view: AnyView(StatisticsView(model: shown, scrolls: false)), accent: cyan))
                }
            }
        }
        // Every allowed pair with a range, at the smallest window.
        for statistic in Statistic.standard {
            for split in statistic.splits {
                let shown = await model(statistic.id, split.id, long)
                screens.append(Screen(name: "minimum-window/range/\(statistic.id)-by-\(split.id)", size: ContentView.minimumSize,
                                      view: AnyView(StatisticsView(model: shown, scrolls: false)), accent: cyan))
            }
        }
        return screens
    }

    /// M17-02 at the smallest window, from the sample and invented photos: every tile
    /// drawn as if the pointer were over it, and the arrow keys' selection on the folder.
    static func gridStateScreens() async -> [Screen] {
        let size = ContentView.minimumSize
        let library = throwawayLibrary("m17-grid", sample: true)
        library.addInventedFolder(named: "Invented trips")
        await library.waitForScans()
        await library.tilePhotos.waitForPicks()
        return [
            Screen(name: "grid-hover", size: size,
                   view: AnyView(SourcesView(library: library, scrolls: false).environment(\.tilesHovered, true))),
            Screen(name: "grid-selected", size: size,
                   view: AnyView(SourcesView(library: library, scrolls: false, selection: .constant(2)))),
        ]
    }

    /// The share cards at full size (M16-04). With `variants`, also M17-00's
    /// layout B (`…-b`, the chart panel the card's full height) of four of
    /// them. `model` makes a statistics model of the sample for a statistic,
    /// a range and a style.
    static func cardScreens(variants: Bool = false,
                            model: (String, DateRange?, ChartStyle?) async -> StatisticsModel) async -> [Screen] {
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        var screens: [Screen] = []
        func card(_ name: String, _ model: StatisticsModel, accent: AccentColors = cyan, b: Bool = false) {
            // M19-02: with no variants each card in the layout the app gives it; with them (M17), both.
            for layout in b && variants ? [ShareCardView.Layout.standard, .tallPanel] : [nil] {
                guard let view = ShareCardView(model: model, accent: accent, layoutOverride: layout) else { continue }
                let card = view.card
                let file = layout == .tallPanel ? "\(name)-b" : name
                FileHandle.standardError.write(Data("card \(file): \(card.context) · \(card.rows.count) rows · chart total \(card.total)\n".utf8))
                screens.append(Screen(name: "cards/\(file)", size: ShareCardView.size, view: AnyView(view), accent: accent, scale: ShareCardView.scale))
            }
        }
        // One card per statistic, in the style each opens with.
        for statistic in Statistic.standard {
            card(String(format: "card-%02d-%@-%@", statistic.number, statistic.id, statistic.defaultChart.rawValue),
                 await model(statistic.id, nil, nil))
        }
        // The same statistic in pie and in bars.
        card("card-brands-pie", await model("brands", nil, .pie), b: true)
        card("card-brands-bar", await model("brands", nil, .bar))
        // With a date range, and Years by month for a short one.
        let range = DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!)
        card("card-cameras-range", await model("cameras", range, nil), b: true)
        card("card-years-short-range", await model("years", DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!), nil), b: true)
        // One lens on Focal lengths.
        let lensModel = await model("focalLengths", nil, nil)
        lensModel.lens = "XF18-55mmF2.8-4 R LM OIS"
        await lensModel.loadLensStatistics()
        card("card-focalLengths-one-lens", lensModel, b: true)
        // Another accent: the card is in the user's.
        card("card-countries-safelight", await model("countries", nil, nil), accent: AccentColors(rgb: AccentPreset.safelight.rgb))
        return screens
    }

    /// M16-01 at the smallest window, from invented photos only.
    static func tileFixScreens() async -> [Screen] {
        let size = ContentView.minimumSize
        let more = FileManager.default.temporaryDirectory.appending(path: "invented-render-\(UUID().uuidString)", directoryHint: .isDirectory)
        let pictures = ((try? FileManager.default.contentsOfDirectory(at: InventedPhotos.write(into: more), includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { TileThumbnail.jpeg(contentsOf: $0).flatMap(NSImage.init(data:)) }
        guard pictures.count >= 9 else { return [] }
        var screens: [Screen] = []
        // Apple Photos scanned, but this copy has no Photos access: the tile says so and
        // offers Allow access. Only Lightroom has photos, so All sources shows a single print.
        for (slug, simulated) in [("no-access", "photos-no-access"), ("access-off", "photos-access-off")] {
            let library = throwawayLibrary("m16-tiles-\(slug)", sample: true)
            for name in ["lightroom-scanned", simulated] { library.simulate(name) }
            library.tilePhotos.show([pictures[3], pictures[7], pictures[11 % pictures.count]], for: -1)
            screens.append(Screen(name: "tiles-apple-photos-\(slug)", size: size, view: AnyView(SourcesView(library: library, scrolls: false))))
        }
        // Tile heights: with the switch on, a row of icons is as tall as a row with stacks.
        let icons = throwawayLibrary("m16-tiles-icons", sample: true)
        for name in ["lightroom-scanned", "photos-scanned"] { icons.simulate(name) }
        screens.append(Screen(name: "tiles-height-icons-before-photos", size: size, view: AnyView(SourcesView(library: icons, scrolls: false))))
        let stacks = throwawayLibrary("m16-tiles-stacks", sample: true)
        for name in ["lightroom-scanned", "photos-scanned"] { stacks.simulate(name) }
        stacks.tilePhotos.show([pictures[3], pictures[7], pictures[11 % pictures.count]], for: -1)
        stacks.tilePhotos.show([pictures[1], pictures[5], pictures[8]], for: -2)
        screens.append(Screen(name: "tiles-height-stacks-arrived", size: size, view: AnyView(SourcesView(library: stacks, scrolls: false))))
        return screens
    }

    /// The screens sent for review, from the store the app itself uses. Each
    /// is the app's own view at the window's design size (1280 × 820).
    static func reviewScreens(library: Library) async -> [Screen] {
        let window = CGSize(width: 1280, height: 820)
        var screens = [
            Screen(name: "design-reference", size: CGSize(width: 1280, height: 1560), view: AnyView(DesignReferenceSheet())),
            Screen(name: "sources", size: window, view: AnyView(SourcesView(library: library, scrolls: false))),
            Screen(name: "sources-minimum-window", size: ContentView.minimumSize,
                   view: AnyView(SourcesView(library: library, scrolls: false))),
        ]
        screens += await storeScreens()
        screens += await minimumWindowScreens(library: library)
        screens += await sampleScreens(size: window)
        screens += firstRunScreens(size: window)
        screens += await resetScreens(size: window)
        // M4-04: each error message, and the three empty chart states.
        for name in Library.simulatedCases {
            let simulated = Library(store: library.store, defaults: .standard)
            simulated.simulate(name)
            screens.append(Screen(name: "error-\(name)", size: window, view: AnyView(SourcesView(library: simulated, scrolls: false))))
        }
        if let empty = try? MediaStore.inMemory() {
            let none = StatisticsModel(store: empty, sourceId: nil, sourceName: "All sources", selected: Statistic.standard[1])
            await none.load()
            screens.append(Screen(name: "empty-no-source", size: window, view: AnyView(StatisticsView(model: none, scrolls: false))))
            let scanning = StatisticsModel(store: library.store, sourceId: -1, sourceName: "Apple Photos", selected: Statistic.standard[3])
            await scanning.load()
            scanning.scanInProgress = true
            screens.append(Screen(name: "empty-still-scanning", size: window, view: AnyView(StatisticsView(model: scanning, scrolls: false))))
        }
        if let folder = library.folders.first(where: { $0.record != nil }), let id = folder.record?.id {
            let noPhones = StatisticsModel(store: library.store, sourceId: id, sourceName: folder.name, selected: Statistic.standard[2])
            await noPhones.load()
            screens.append(Screen(name: "empty-no-field", size: window, view: AnyView(StatisticsView(model: noPhones, scrolls: false))))
        }

        // Every statistic in the style it opens with, for every scanned source and for all sources.
        var sources: [(slug: String, id: Int64?, name: String)] = library.realSources.compactMap { state in
            guard let record = state.record else { return nil }
            let slug = state.kind == .folder ? "folder-" + state.name.lowercased().replacingOccurrences(of: " ", with: "-") : state.id.lowercased()
            return (slug, record.id, state.name)
        }
        if sources.count >= 2 { sources.append(("all-sources", nil, "All sources")) }
        for source in sources {
            for (index, statistic) in Statistic.standard.enumerated() {
                let shown = StatisticsModel(store: library.store, sourceId: source.id, sourceName: source.name, selected: statistic)
                await shown.load()
                let name = String(format: "%@-%02d-%@-%@", source.slug, statistic.number, statistic.id, shown.chartStyle(for: statistic).rawValue)
                screens.append(Screen(name: name, size: window, view: AnyView(StatisticsView(model: shown, scrolls: false))))
            }
        }

        guard let record = library.lightroom.record else { return screens }
        func model(_ index: Int, defaults: UserDefaults = .standard) async -> StatisticsModel {
            let model = StatisticsModel(store: library.store, sourceId: record.id, sourceName: "Lightroom",
                                        selected: Statistic.standard[index], defaults: defaults)
            await model.load()
            return model
        }

        // The other style of every statistic that can switch (choices kept in a throwaway domain).
        let switched = UserDefaults(suiteName: "render-switched")!
        switched.removePersistentDomain(forName: "render-switched")
        for (index, statistic) in Statistic.standard.enumerated() where statistic.canSwitch {
            guard let other = statistic.charts.first(where: { $0 != statistic.defaultChart }) else { continue }
            let shown = await model(index, defaults: switched)
            shown.setChartStyle(other, for: statistic)
            screens.append(Screen(name: String(format: "lightroom-%02d-%@-%@", statistic.number, statistic.id, other.rawValue),
                                  size: window, view: AnyView(StatisticsView(model: shown, scrolls: false))))
        }

        // Linked hover: the pointer over the D500 bar lights its list row and shows its numbers.
        let hovered = await model(1)
        hovered.hoveredKey = "Nikon · D500"
        screens.append(Screen(name: "lightroom-hover-cameras-d500", size: window, view: AnyView(StatisticsView(model: hovered, scrolls: false))))

        // Focal lengths with the Tamron 24-70 picked (M2-05).
        let tamron = await model(5)
        tamron.lens = "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"
        await tamron.loadLensStatistics()
        screens.append(Screen(name: "lightroom-focalLengths-tamron-24-70", size: window, view: AnyView(StatisticsView(model: tamron, scrolls: false))))

        // Appearance (M2-06), then other screens in another accent to show it applies everywhere.
        let stored = Appearance(defaults: UserDefaults(suiteName: "render-appearance")!)
        stored.accentChoice = .default
        screens.append(Screen(name: "settings", size: window, view: AnyView(SettingsView(appearance: stored, scrolls: false)),
                              accent: stored.colors))
        let safelight = Appearance(defaults: UserDefaults(suiteName: "render-appearance-safelight")!)
        safelight.accentChoice = .preset(.safelight)
        screens.append(Screen(name: "appearance-safelight", size: window,
                              view: AnyView(SettingsView(appearance: safelight, scrolls: false)), accent: safelight.colors))
        screens.append(Screen(name: "sources-safelight", size: window,
                              view: AnyView(SourcesView(library: library, scrolls: false)), accent: safelight.colors))
        screens.append(Screen(name: "lightroom-cameras-safelight", size: window,
                              view: AnyView(StatisticsView(model: await model(1))), accent: safelight.colors))
        return screens
    }

    /// Invented items for a rendered screen.
    struct ListedSource: LibrarySource {
        static let kind = "render-list"
        var displayName = "Listed"
        var location = "listed"
        let items: [MediaItem]

        func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
            for item in items { try emit(item) }
            return items.count
        }
    }

    enum RenderError: Error {
        case noImage(String)
    }
}
#endif
