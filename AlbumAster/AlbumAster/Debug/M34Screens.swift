#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M34: the 1.5.0 store screenshots and the review fixes. `-renderScreens m34`. In-memory stores
/// only (the sample, invented photos), each screen with defaults of its own.
extension ScreenRenderer {
    static func m34Screens() async -> [Screen] {
        var screens = await store150Screens()
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let both = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = both) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + "fixes/" + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        // M34-00a: one rescan note on All sources, with three sources read before 1.5.0.
        if let store = try? MediaStore.inMemory() {
            for name in RescanNoteFitChecks.names { _ = try? store.importSource(Before15FolderSource(location: "/invented/\(name)", name: name)) }
            _ = try? store.importSource(InventedLenses())
            let model = await storeModels("m34-rescan", store, sourceId: nil, sourceName: "All sources")("stopsDown", nil, nil)
            note("fixes/1-rescan-note: to rescan \(model.sourcesToRescan.map(\.name)), list \(model.summary(for: model.selected)?.listRows.count ?? 0) rows")
            add("1-rescan-note-all-sources", StatisticsView(model: model, rescanSource: { _ in {} }, rescanSources: { _ in {} }, scrolls: false))
        }
        // M34-00b: Stops down at 1280 × 820 and at the minimum window, "Wide open" whole.
        let sample = throwawayLibrary("m34-sample", sample: true)
        if let id = sample.sample.record?.id {
            let make = storeModels("m34-sample", sample.store, sourceId: id, sourceName: "Sample library", isSample: true)
            let stops = await make("stopsDown", nil, nil)
            note("fixes/2-stops-down: on the table \(stops.stopsOnTheTable.map(String.init) ?? "-")")
            add("2-stops-down-axis", StatisticsView(model: stops, scrolls: false),
                sizes: both + [("1280x820/", ContentView.defaultSize)])
            add("3-apertures-axis", StatisticsView(model: await make("apertures", nil, nil), scrolls: false),
                sizes: both + [("1280x820/", ContentView.defaultSize)])
            // M34-00d: Lenses split by Stops down: the phone's rows read "Phone".
            let lenses = await make("lenses", nil, nil)
            await lenses.applySplit(Split(id: "stopsDownSplit"), for: lenses.selected)
            add("4-lenses-by-stops-down", StatisticsView(model: lenses, scrolls: false))
        }
        return screens
    }

    /// M34-02: the store screenshots of 1.5.0 at 2880 × 1800 in the default Cyan, each with defaults
    /// of its own: the fifteen of 1.4.0 as 1.5.0 draws them (the strip has seven names), then the
    /// Lenses tab's new views, from the sample.
    static func store150Screens() async -> [Screen] {
        var screens = await store140Screens()
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let size = CGSize(width: 1440, height: 900)
        func add(_ name: String, _ view: some View) { screens.append(Screen(name: "store/" + name, size: size, view: AnyView(view), accent: cyan)) }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        let sample = throwawayLibrary("store150", sample: true)
        guard let id = sample.sample.record?.id else { return screens }
        let make = storeModels("store150", sample.store, sourceId: id, sourceName: sample.sample.name, isSample: true)

        add("16-apertures", StatisticsView(model: await make("apertures", nil, nil), scrolls: false))
        let stops = await make("stopsDown", nil, nil)
        note("store/17-stops-down: on the table \(stops.stopsOnTheTable.map(String.init) ?? "-"), total \(stops.summary(for: stops.selected)?.total ?? 0)")
        add("17-stops-down", StatisticsView(model: stops, scrolls: false))
        let zoom = await make("stopsDown", nil, nil)
        zoom.lens = "XF18-55mmF2.8-4 R LM OIS"
        await zoom.loadLensStatistics()
        note("store/18-stops-down-zoom: on the table \(zoom.stopsOnTheTable.map(String.init) ?? "-"), \(zoom.maximumLine(for: "XF18-55mmF2.8-4 R LM OIS") ?? "-")")
        add("18-stops-down-zoom", StatisticsView(model: zoom, scrolls: false))
        let lenses = await make("lenses", nil, nil)
        await lenses.applySplit(Split(id: "stopsDownSplit"), for: lenses.selected)
        add("19-lenses-by-stops-down", StatisticsView(model: lenses, scrolls: false))
        let overTime = await make("stopsDown", nil, .overTime)
        await overTime.countOverTimeIfNeeded()
        add("20-stops-down-over-time", StatisticsView(model: overTime, scrolls: false))
        return screens
    }
}
#endif
