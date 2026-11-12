import AsterCore
import SwiftUI
import UniformTypeIdentifiers

/// Where the window is: the sources grid, one source's statistics, or appearance.
enum Screen: Hashable {
    case sources
    case statistics(sourceId: Int64?)
    case appearance
}

/// The one window. Shows the current screen and takes dropped libraries.
struct ContentView: View {
    let library: Library
    @Environment(Appearance.self) private var appearance
    @State private var screen = Screen.sources
    @State private var statistics: StatisticsModel?
    /// The scan the open statistics were counted from.
    @State private var statisticsGeneration = -1

    var body: some View {
        Group {
            switch screen {
            case .sources:
                SourcesView(
                    library: library,
                    openStatistics: { id, name in
                        // Keep the open statistic and lens unless a scan has changed the numbers.
                        if statistics?.sourceId != id || statisticsGeneration != library.scanGeneration {
                            statistics = StatisticsModel(store: library.store, sourceId: id, sourceName: name,
                                                         selected: statistics?.selected ?? Statistic.standard[0])
                            statisticsGeneration = library.scanGeneration
                        }
                        statistics?.scanInProgress = library.isScanning || library.headerPass.status == .running
                        screen = .statistics(sourceId: id)
                    },
                    openAppearance: { screen = .appearance }
                )
            case .statistics:
                if let statistics {
                    StatisticsView(model: statistics) { screen = .sources }
                }
            case .appearance:
                AppearanceView(appearance: appearance) { screen = .sources }
            }
        }
        .frame(minWidth: 1120, minHeight: 720)
        // Apple Photos pass two fills charts in as it goes.
        .onChange(of: library.isScanning || library.headerPass.status == .running) { _, running in
            statistics?.scanInProgress = running
        }
        .onChange(of: library.headerGeneration) {
            if let statistics { Task { await statistics.load() } }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in library.open(url) }
            }
            return true
        }
    }
}
