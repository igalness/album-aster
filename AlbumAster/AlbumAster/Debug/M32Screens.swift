#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M32: the Lenses tab and Apertures. `-renderScreens m32`. In-memory stores only (the sample
/// library and the test fixture), each screen with defaults of its own, at 2880 × 1800 and at the
/// minimum window (minimum-window/).
extension ScreenRenderer {
    static func m32Screens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let both = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = both) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        let sample = throwawayLibrary("m32-sample", sample: true)
        guard let sampleId = sample.sample.record?.id else { return screens }
        var sources: [(slug: String, store: MediaStore, id: Int64, name: String, isSample: Bool)] = [
            ("sample", sample.store, sampleId, "Sample library", true),
        ]
        let temp = FileManager.default.temporaryDirectory.appending(path: "m32-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
        if let library = try? FixtureLightroom.write(into: temp), let store = try? MediaStore.inMemory(),
           let id = try? store.importSource(LightroomSource(library: library, workingDirectory: temp)).sourceId {
            sources.append(("fixture", store, id, "Fixture", false))
        }
        try? FileManager.default.removeItem(at: temp)
        // Invented apertures across the whole scale, f/0.95 and f/45 among them, so the bars run
        // from end to end and the list is long enough to scroll; and a phone. Nobody's photos.
        if let store = try? MediaStore.inMemory(), let id = try? store.importSource(InventedApertures()).sourceId {
            sources.append(("invented", store, id, "Invented apertures", false))
        }

        var made = 0
        /// A model on `source` showing `id`, with `kind` remembered, `lens` picked and `range` set.
        func model(_ source: (slug: String, store: MediaStore, id: Int64, name: String, isSample: Bool), _ id: String,
                   kind: ChartStyle? = nil, lens: String? = nil, range: DateRange? = nil) async -> StatisticsModel {
            made += 1
            let defaults = freshDefaults("render-m32-\(made)")
            if let kind { defaults.set(kind.rawValue, forKey: "chartStyle.\(id)") }
            let statistic = Statistic.standard.first { $0.id == id }!
            let model = StatisticsModel(store: source.store, sourceId: source.id, sourceName: source.name, isSample: source.isSample,
                                        selected: statistic, defaults: defaults)
            await model.load()
            if range != nil { await model.applyRange(range) }
            if let lens {
                model.lens = lens
                await model.loadLensStatistics()
            }
            await model.countOverTimeIfNeeded()
            if let summary = model.summary(for: statistic) {
                note("\(source.slug) \(id) \(kind?.rawValue ?? "default") lens \(lens ?? "all"): total \(summary.total), unknown \(summary.unknown), "
                     + "left out \(summary.leftOut), \(summary.chartRows.count) bars, \(summary.listRows.count) list rows")
            }
            return model
        }

        // 1. The strip's seven names, and tab 04 on each of its views with the row under the strip.
        for (index, id) in StripTab.lensViewIds.enumerated() {
            add("lenses-tab/\(index + 1)-\(id)", StatisticsView(model: await model(sources[0], id), scrolls: false))
        }
        add("lenses-tab/5-brands-no-row", StatisticsView(model: await model(sources[0], "brands"), scrolls: false))

        // 2. Apertures as Bars and as Over time: with all lenses, one lens, and a phone's lens.
        for source in sources {
            let lens = source.isSample ? "XF18-55mmF2.8-4 R LM OIS" : await model(source, "apertures").lenses.first { !CleanUp.isDeviceLens($0.key) }?.key
            let phone = source.isSample ? "iPhone 13 · main" : await model(source, "apertures").lenses.first { CleanUp.isDeviceLens($0.key) }?.key
            for kind in [ChartStyle.bar, .overTime] {
                add("apertures/\(source.slug)-\(kind.rawValue)-1-all-lenses", StatisticsView(model: await model(source, "apertures", kind: kind), scrolls: false))
                if let lens {
                    add("apertures/\(source.slug)-\(kind.rawValue)-2-one-lens", StatisticsView(model: await model(source, "apertures", kind: kind, lens: lens), scrolls: false))
                }
                if let phone {
                    add("apertures/\(source.slug)-\(kind.rawValue)-3-phone-lens", StatisticsView(model: await model(source, "apertures", kind: kind, lens: phone), scrolls: false))
                }
            }
        }

        // 3. Apertures' list scrolled to its end, and its share card, from each source.
        for source in sources {
            let shown = await model(source, "apertures")
            add("apertures/\(source.slug)-list-scrolled", StatisticsView(model: shown, scrolls: false, listAtEnd: true))
            for (name, card) in [("bars", shown), ("over-time", await model(source, "apertures", kind: .overTime)),
                                 ("one-lens", await model(source, "apertures", lens: source.isSample ? "XF23mmF2 R WR" : shown.lenses.first?.key))] {
                if let view = ShareCardView(model: card, accent: cyan) {
                    screens.append(Screen(name: "cards/apertures-\(source.slug)-\(name)", size: ShareCardView.size, view: AnyView(view),
                                          accent: cyan, scale: ShareCardView.scale))
                }
            }
        }

        // 4. A saved view of Focal ranges as 1.4.0's code stored it, opened from Cameras.
        let stored = #"[{"chartKind":"pie","first":"2019-01","last":"2022-12","name":"Focal ranges · 2019 – 2022","statistic":"focalRanges"}]"#
        let defaults = freshDefaults("render-m32-saved")
        defaults.set(Data(stored.utf8), forKey: SavedViewMemory.key)
        let opened = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: "Sample library", isSample: true,
                                     selected: Statistic.standard[1], defaults: defaults)
        await opened.load()
        if let view = SavedViewMemory(defaults: defaults).load().views.first {
            opened.apply(view)
            try? await Task.sleep(for: .milliseconds(300))
            await opened.load()
            note("saved view \(view.name): opens \(opened.place.id), \(opened.chartStyle(for: opened.selected)), range \(String(describing: opened.dateRange)), "
                 + "tab \(opened.tab.id), the view ticked: \(opened.savedViews.views.matching(opened.savedState)?.name ?? "none")")
        }
        add("saved/focal-ranges-view-of-1.4.0-opened", StatisticsView(model: opened, scrolls: false))
        note("strip step widths \(StripMetrics.stepWidths.map { String(format: "%.1f", $0) }); "
             + "row of views: four \(String(format: "%.1f", LensViewsRow.width(StripTab.lenses.places.map(\.title)))), "
             + "five \(String(format: "%.1f", LensViewsRow.width(StripTab.lensViewTitlesWithStopsDown)))")
        return screens
    }
}

/// M32-06: invented photos at every third of a stop and beyond both ends, for the renders.
struct InventedApertures: LibrarySource {
    static let kind = "folder"
    var displayName: String { "Invented apertures" }
    var location: String { "/invented/apertures" }

    func scan(_ emit: (MediaItem) throws -> Void) throws {
        let apertures: [Double] = [0.95, 1, 1.2, 1.4, 1.6, 1.8, 2, 2.2, 2.5, 2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11, 13, 14, 16, 18, 22, 45]
        var index = 0
        for (step, aperture) in apertures.enumerated() {
            // Most photos wide open and around f/4 to f/8, a few at the ends.
            let count = max(2, 60 - abs(step - 13) * 4)
            for photo in 0..<count {
                var item = MediaItem(sourceItemId: "aperture-\(index)", kind: .photo)
                item.makeRaw = "ASTER OPTICAL"
                item.modelRaw = step % 3 == 0 ? "AO-1" : "AO-7"
                item.lens = step % 2 == 0 ? "AO 24-70mm F2.8" : "AO 35mm F1.4"
                item.aperture = aperture
                item.captureDate = String(format: "%04d-%02d-10T10:00:00", 2017 + (photo + step) % 8, 1 + photo % 12)
                try emit(item)
                index += 1
            }
        }
        for photo in 0..<150 {
            var item = MediaItem(sourceItemId: "phone-\(photo)", kind: .photo)
            item.makeRaw = "Apple"
            item.modelRaw = "iPhone 13"
            item.lens = "iPhone 13 back dual wide camera 5.1mm f/1.6"
            item.aperture = 1.6
            item.captureDate = String(format: "%04d-%02d-10T10:00:00", 2021 + photo % 4, 1 + photo % 12)
            try emit(item)
        }
    }
}
#endif
