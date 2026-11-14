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
    /// Statistics per source (`nil` is all sources), kept until a scan changes the numbers.
    @State private var cache: [Int64?: StatisticsModel] = [:]
    /// The scan the cached statistics were counted from.
    @State private var cacheGeneration = -1

    var body: some View {
        Group {
            switch screen {
            case .sources:
                SourcesView(
                    library: library,
                    openStatistics: { id, name in
                        let model = model(for: id, name: name)
                        // The statistic that was showing stays selected from source to source.
                        if let selected = statistics?.selected { model.selected = selected }
                        model.scanInProgress = library.isScanning || library.headerPass.status == .running
                        statistics = model
                        screen = .statistics(sourceId: id)
                    },
                    openSettings: { screen = .settings }
                )
            case .statistics:
                if let statistics {
                    StatisticsView(model: statistics, back: { screen = .sources },
                                   addICloudDetails: library.canAddICloudDetails ? { library.choosePhotosLibraryFile() } : nil)
                }
            case .settings:
                SettingsView(appearance: appearance, back: { screen = .sources }, reset: resetEverything)
            }
        }
        .frame(minWidth: ContentView.minimumSize.width, minHeight: ContentView.minimumSize.height)
        // Apple Photos pass two fills charts in as it goes.
        .onChange(of: library.isScanning || library.headerPass.status == .running) { _, running in
            statistics?.scanInProgress = running
        }
        .onChange(of: library.headerGeneration) {
            // Apple Photos details changed: reload what is open, forget the rest.
            cache = statistics.map { [$0.sourceId: $0] } ?? [:]
            if let statistics { Task { await statistics.load() } }
        }
        // Count every source's statistics in the background, so opening one is instant.
        .task(id: library.scanGeneration) { await warmCache() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in library.open(url) }
            }
            return true
        }
    }

    /// Settings › Reset: forget everything, then show the empty first run.
    private func resetEverything() async {
        await library.reset()
        appearance.reload()
        statistics = nil
        cache = [:]
        cacheGeneration = -1
        screen = .sources
    }

    /// The cached statistics of a source, or new ones with the photo count the tile already shows.
    private func model(for id: Int64?, name: String) -> StatisticsModel {
        if cacheGeneration != library.scanGeneration {
            cache = [:]
            cacheGeneration = library.scanGeneration
        }
        if let cached = cache[id] { return cached }
        let sources = (id == nil ? library.realSources : library.scannedSources.filter { $0.record?.id == id })
        let model = StatisticsModel(store: library.store, sourceId: id, sourceName: name,
                                    isSample: id != nil && id == library.sample.record?.id,
                                    photoCount: sources.reduce(0) { $0 + $1.photoCount })
        cache[id] = model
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
