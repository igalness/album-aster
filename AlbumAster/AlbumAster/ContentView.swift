import AsterCore
import SwiftUI
import UniformTypeIdentifiers

/// Where the window is: the sources grid, one source's statistics, or settings.
enum Screen: Hashable {
    case sources
    case statistics(sourceId: Int64?)
    case settings
}

/// The one window. Shows the current screen and takes dropped libraries.
struct ContentView: View {
    /// Five tiles side by side at their 220-point minimum (All sources, Lightroom,
    /// Apple Photos, a folder, Add folder) with the screen's 36-point margins.
    static let minimumSize = CGSize(width: 5 * 220 + 4 * 16 + 2 * 36 + 4, height: 720)
    /// The window's first size, the design boards' 1280 × 820.
    static let defaultSize = CGSize(width: 1280, height: 820)

    let library: Library
    @Environment(Appearance.self) private var appearance
    @State private var screen = Screen.sources
    /// The open source's statistics.
    @State private var statistics: StatisticsModel?
    /// Statistics per source (`nil` is all sources), kept until a scan changes the numbers (M5-02, M10-01).
    @State private var cache = StatisticsCache<StatisticsModel>()
    /// The tile the arrow keys selected on the sources grid (M17-02), still there on coming back.
    @State private var tileSelection: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch screen {
            case .sources:
                SourcesView(
                    library: library,
                    openStatistics: openStatistics,
                    openSettings: { screen = .settings },
                    selection: $tileSelection
                )
                .transition(.opacity)
            case .statistics:
                if let statistics {
                    StatisticsView(model: statistics, back: { screen = .sources },
                                   addICloudDetails: library.canAddICloudDetails ? { library.choosePhotosLibraryFile() } : nil,
                                   activities: library.activities(for: statistics.sourceId),
                                   stop: { library.stop($0) },
                                   rescan: rescan(statistics.sourceId),
                                   rescanSource: { rescan($0) },
                                   rescanSources: { rescanInTurn($0) })
                        .animation(.easeInOut(duration: 0.25), value: library.activities(for: statistics.sourceId).first?.id)
                        .transition(.opacity)
                }
            case .settings:
                SettingsView(appearance: appearance, back: { screen = .sources }, reset: resetEverything,
                             tilePhotosOn: library.tilePhotos.isEnabled,
                             setTilePhotos: { library.tilePhotos.setEnabled($0, sources: library.realSources, store: library.store) })
                .transition(.opacity)
            }
        }
        // M17-03: a short cross-fade between the grid, statistics and settings; none under Reduce Motion.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: screen)
        // M21-00b: away from the statistics (the grid, Settings), nothing is counted ahead.
        .onChange(of: screen) { _, screen in
            if case .statistics = screen { statistics?.isOnScreen = true } else { statistics?.isOnScreen = false }
        }
        .frame(minWidth: ContentView.minimumSize.width, minHeight: ContentView.minimumSize.height)
        #if DEBUG
        // M30-00a: an isolated run starts from a known window, and leaves no frame behind.
        .isolatedWindowFrame()
        #endif
        // M11-02: after a first Apple Photos scan with many originals in iCloud, offer the Photos library file.
        .sheet(item: Binding(get: { library.iCloudOffer }, set: { if $0 == nil { library.answerICloudOffer(.notNow) } }),
               onDismiss: { library.iCloudOfferClosed() }) { offer in
            ICloudOfferSheet(offer: offer, choose: { library.answerICloudOffer(.choose) }, notNow: { library.answerICloudOffer(.notNow) })
        }
        // Apple Photos pass two fills charts in as it goes.
        .onChange(of: library.isScanning || library.headerPass.status == .running) { _, running in
            statistics?.scanInProgress = running
        }
        // M10-01: results that grow as a scan runs (a first scan, Apple Photos
        // pass two) re-count the open statistic on a throttle. A rescan
        // replaces the old results in one go, so there is nothing to re-count.
        .onChange(of: library.liveGeneration) {
            if openIsLive { statistics?.dataChanged() }
        }
        .onChange(of: openIsLive) { _, live in statistics?.isPartial = live }
        // A scan ended: the open statistics count everything once more, in place;
        // everything else in the cache was counted before and is dropped.
        .onChange(of: library.scanGeneration) { _, generation in scanEnded(generation) }
        // M11-01: a first scan completed; its statistics open unless something else needs the user.
        .onChange(of: library.completedFirstScan) { _, completed in
            if let completed { firstScanCompleted(completed.id) }
        }
        // M23-02: a rescan started from a tile completed, with no statistics opened meanwhile;
        // its statistics open by the first scan's other conditions.
        .onChange(of: library.completedTileRescan) { _, completed in
            if let completed { firstScanCompleted(completed.id) }
        }
        // M16-01: Photos access may have been turned on in System Settings while away.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            library.photosAccessMayHaveChanged()
        }
        // Count every source's statistics in the background, so opening one is instant.
        .task(id: library.scanGeneration) { await warmCache() }
        #if DEBUG
        // Open a source's statistics at launch, e.g. -openStatistics lightroom (for timing a rescan with them open).
        .task {
            let arguments = CommandLine.arguments
            guard let index = arguments.firstIndex(of: "-openStatistics"), index + 1 < arguments.count,
                  let state = library.state(arguments[index + 1]), let record = state.record else { return }
            openStatistics(record.id, state.name)
        }
        #endif
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in library.open(url) }
            }
            return true
        }
    }

    private func openStatistics(_ id: Int64?, _ name: String) {
        let model = model(for: id, name: name)
        // The statistic that was showing stays selected from source to source.
        if let selected = statistics?.selected { model.selected = selected }
        // M28-04: and My gear the same way.
        if let showsGear = statistics?.showsGear { model.showsGear = showsGear }
        model.scanInProgress = library.isScanning || library.headerPass.status == .running
        model.isPartial = library.activities(for: id).contains(where: \.isLive)
        // M21-00b: only the model on screen counts its splits ahead.
        if statistics !== model { statistics?.isOnScreen = false }
        statistics = model
        screen = .statistics(sourceId: id)
        model.isOnScreen = true
        // M23-02: a rescan from a tile running now no longer opens its statistics by itself.
        library.statisticsOpened()
    }

    /// Command-R on the statistics screen (M17-03): one real source, while nothing scans.
    /// The sample is made from code and is never rescanned; All sources has no one source.
    private func rescan(_ id: Int64?) -> (() -> Void)? {
        guard let id, !library.isScanning, library.headerPass.status != .running,
              let state = library.scannedSources.first(where: { $0.record?.id == id }) else { return nil }
        switch state.kind {
        case .sample: return nil
        case .applePhotos: return { library.scanApplePhotos() }
        case .lightroom, .folder: return { library.scan(state.id) }
        }
    }

    /// M34-00a: Stops down's note on All sources: one Rescan for every source it names, one
    /// after another. `nil` while any scan runs, or when none of them can be rescanned.
    private func rescanInTurn(_ ids: [Int64]) -> (() -> Void)? {
        guard !library.isScanning, library.headerPass.status != .running else { return nil }
        let states = ids.compactMap { id in library.scannedSources.first { $0.record?.id == id && $0.kind != .sample } }
        guard !states.isEmpty else { return nil }
        return { library.rescanInTurn(states.map(\.id)) }
    }

    private func firstScanCompleted(_ id: String) {
        guard FirstScanCompletion.opensStatistics(onSourcesScreen: screen == .sources,
                                                  dialogShowing: Self.dialogShowing || library.iCloudOffer != nil,
                                                  otherScanRunning: library.otherScanRunning(than: id)),
              let state = library.state(id), let record = state.record else { return }
        openStatistics(record.id, state.name)
    }

    /// An open or save dialog, an alert, or a sheet is up.
    private static var dialogShowing: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil && $0.isVisible }
    }

    /// The open statistics' results are still growing.
    private var openIsLive: Bool {
        guard let statistics else { return false }
        return library.activities(for: statistics.sourceId).contains(where: \.isLive)
    }

    private func scanEnded(_ generation: Int) {
        // `nil` is All sources; no open screen is `.none`.
        let open: Int64?? = if let statistics { Optional.some(statistics.sourceId) } else { Optional.none }
        cache.scanEnded(generation: generation, keeping: open)
        guard let statistics else { return }
        if let id = statistics.sourceId, !library.scannedSources.contains(where: { $0.record?.id == id }) {
            // Its first scan was cancelled or failed: there is nothing left to show.
            self.statistics?.isOnScreen = false
            self.statistics = nil
            cache.removeAll()
            if case .statistics = screen { screen = .sources }
            return
        }
        Task { await statistics.scanEnded() }
    }

    /// Settings › Reset: forget everything, then show the empty first run.
    private func resetEverything() async {
        await library.reset()
        appearance.reload()
        statistics?.isOnScreen = false
        statistics = nil
        cache.removeAll()
        screen = .sources
    }

    /// The cached statistics of a source, or new ones with the photo count the tile already shows.
    private func model(for id: Int64?, name: String) -> StatisticsModel {
        let live = library.activities(for: id).contains(where: \.isLive)
        if let cached = cache.cached(id, generation: library.scanGeneration, live: live) { return cached }
        let sources = (id == nil ? library.realSources : library.scannedSources.filter { $0.record?.id == id })
        // The app's settings: the throwaway suite in an isolated run, so a test's
        // chart styles and date ranges never land in the real ones.
        let model = StatisticsModel(store: library.store, sourceId: id, sourceName: name,
                                    isSample: id != nil && id == library.sample.record?.id,
                                    photoCount: sources.reduce(0) { $0 + $1.photoCount },
                                    defaults: LaunchEnvironment.defaults)
        cache.store(model, for: id, generation: library.scanGeneration)
        return model
    }

    private func warmCache() async {
        guard !library.isScanning else { return }
        var sources: [(Int64?, String)] = library.scannedSources.compactMap { state in state.record.map { ($0.id, state.name) } }
        if library.realSources.count > 1 { sources.insert((nil, "All sources"), at: 0) }
        for (id, name) in sources {
            guard !Task.isCancelled else { return }
            await model(for: id, name: name).loadIfNeeded()
        }
    }
}
