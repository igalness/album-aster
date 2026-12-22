#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M33: Stops down, its split, the rescan note, and Apertures on the new sample.
/// `-renderScreens m33`. In-memory stores only (the sample library and invented photos), each
/// screen with defaults of its own, at 2880 × 1800 and at the minimum window (minimum-window/).
extension ScreenRenderer {
    static func m33Screens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let both = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = both) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func card(_ name: String, _ model: StatisticsModel) {
            if let view = ShareCardView(model: model, accent: cyan) {
                screens.append(Screen(name: "cards/" + name, size: ShareCardView.size, view: AnyView(view), accent: cyan, scale: ShareCardView.scale))
            }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        let sample = throwawayLibrary("m33-sample", sample: true)
        guard let sampleId = sample.sample.record?.id else { return screens }
        typealias Source = (slug: String, store: MediaStore, id: Int64?, name: String, isSample: Bool)
        let sampleSource: Source = ("sample", sample.store, sampleId, "Sample library", true)
        // Invented lenses read under 1.5.0 (one per origin, a zoom, high ISO), and the invented
        // apertures of M32 as a folder scanned before 1.5.0: no maximum aperture rows.
        guard let invented = try? MediaStore.inMemory(),
              let lensesId = try? invented.importSource(InventedLenses()).sourceId,
              (try? invented.importSource(InventedApertures())) != nil else { return screens }
        let inventedSource: Source = ("invented", invented, lensesId, "Invented lenses", false)
        let allInvented: Source = ("invented-all", invented, nil, "All sources", false)

        var made = 0
        func model(_ source: Source, _ id: String, kind: ChartStyle? = nil, lens: String? = nil, split: String? = nil) async -> StatisticsModel {
            made += 1
            let defaults = freshDefaults("render-m33-\(made)")
            if let kind { defaults.set(kind.rawValue, forKey: "chartStyle.\(id)") }
            if let split { defaults.set(split, forKey: "split.\(id)") }
            let statistic = Statistic.standard.first { $0.id == id }!
            let model = StatisticsModel(store: source.store, sourceId: source.id, sourceName: source.name, isSample: source.isSample,
                                        selected: statistic, defaults: defaults)
            await model.load()
            if let lens {
                model.lens = lens
                await model.loadLensStatistics()
            }
            await model.countOverTimeIfNeeded()
            await model.countSplitIfNeeded()
            if let summary = model.summary(for: statistic) {
                note("\(source.slug) \(id) \(kind?.rawValue ?? "default") lens \(lens ?? "all") split \(split ?? "none"): total \(summary.total), "
                     + "unknown \(summary.unknown), left out \(summary.leftOut), on the table \(model.stopsOnTheTable.map(String.init) ?? "-"), "
                     + "\(summary.chartRows.count) bars; maximum \(lens.flatMap(model.maximumLine) ?? "-"); to rescan \(model.sourcesToRescan.map(\.name))")
            }
            return model
        }

        // Tab 04 with its five views.
        for (index, id) in StripTab.lensViewIds.enumerated() {
            add("lenses-tab/\(index + 1)-\(id)", StatisticsView(model: await model(sampleSource, id), scrolls: false))
        }

        // Stops down as Bars and Over time: all lenses, a prime, a zoom, a phone's lens; on the sample.
        for kind in [ChartStyle.bar, .overTime] {
            for (name, lens) in [("1-all-lenses", nil), ("2-prime", "XF23mmF2 R WR"), ("3-zoom", "XF18-55mmF2.8-4 R LM OIS"),
                                 ("4-phone-lens", "iPhone 13 · main")] as [(String, String?)] {
                add("stops-down/sample-\(kind.rawValue)-\(name)", StatisticsView(model: await model(sampleSource, "stopsDown", kind: kind, lens: lens), scrolls: false))
            }
        }
        // The three origins, one lens each, and the line, on the invented lenses.
        for (name, lens) in [("file", "AO Prime 35"), ("name", "AO 50mm F1.8"), ("widest-shot", "AO Mystery"), ("zoom-specification", "AO Zoom")] {
            add("stops-down/origin-\(name)", StatisticsView(model: await model(inventedSource, "stopsDown", lens: lens), scrolls: false))
        }
        add("stops-down/invented-all-lenses-the-line", StatisticsView(model: await model(inventedSource, "stopsDown"), scrolls: false))
        // The rescan note: All sources with a folder last scanned before 1.5.0.
        // As in the app, where each note's Rescan button rescans its source (here it does nothing).
        add("stops-down/rescan-note", StatisticsView(model: await model(allInvented, "stopsDown"), rescanSource: { _ in {} }, rescanSources: { _ in {} }, scrolls: false))

        // Lenses and Years split by Stops down.
        add("split/sample-lenses-by-stops-down", StatisticsView(model: await model(sampleSource, "lenses", split: "stopsDownSplit"), scrolls: false))
        add("split/sample-years-by-stops-down", StatisticsView(model: await model(sampleSource, "years", split: "stopsDownSplit"), scrolls: false))
        add("split/invented-lenses-by-stops-down", StatisticsView(model: await model(inventedSource, "lenses", split: "stopsDownSplit"), scrolls: false))

        // Cards.
        card("stops-down-sample", await model(sampleSource, "stopsDown"))
        card("stops-down-sample-over-time", await model(sampleSource, "stopsDown", kind: .overTime))
        card("stops-down-invented", await model(inventedSource, "stopsDown"))
        card("lenses-by-stops-down-sample", await model(sampleSource, "lenses", split: "stopsDownSplit"))

        // Apertures on the new sample, and its card.
        add("apertures/sample-bars", StatisticsView(model: await model(sampleSource, "apertures"), scrolls: false))
        add("apertures/sample-over-time", StatisticsView(model: await model(sampleSource, "apertures", kind: .overTime), scrolls: false))
        card("apertures-sample", await model(sampleSource, "apertures"))
        card("apertures-sample-zoom", await model(sampleSource, "apertures", lens: "XF18-55mmF2.8-4 R LM OIS"))
        return screens
    }
}

/// M33-06: invented lenses read under 1.5.0, for the renders: one whose maximum only the files
/// give, one only its name, one only its widest shot, a zoom with only its specification, a
/// compact standing in for its lens, a phone, and photos at high ISO. Nobody's photos.
struct InventedLenses: LibrarySource {
    static let kind = "folder"
    var displayName: String { "Invented lenses" }
    var location: String { "/invented/lenses" }

    func scan(_ emit: (MediaItem) throws -> Void) throws {
        var index = 0
        func photo(_ lens: String?, make: String = "FUJIFILM", model: String = "X-T3", focal: Double = 35, aperture: Double,
                   maximum: Double? = nil, specification: [Double]? = nil, iso: Int = 400, count: Int) throws {
            for copy in 0..<count {
                var item = MediaItem(sourceItemId: "lens-\(index)", kind: .photo)
                item.makeRaw = make
                item.modelRaw = model
                item.lens = lens
                item.focalLength = focal
                item.aperture = aperture
                item.iso = copy % 5 == 0 ? iso * 8 : iso
                item.captureDate = String(format: "%04d-%02d-12T10:00:00", 2018 + (index + copy) % 7, 1 + index % 12)
                item.attributes = MaximumAperture.attributes(maximum: maximum, specification: specification.flatMap(MaximumAperture.Specification.init))
                try emit(item)
                index += 1
            }
        }
        // Only the files: f/1.4.
        for (aperture, count) in [(1.4, 60), (1.6, 20), (2.0, 30), (2.8, 25), (4.0, 15), (5.6, 10)] {
            try photo("AO Prime 35", aperture: aperture, maximum: 1.4, count: count)
        }
        // Only the name: f/1.8.
        for (aperture, count) in [(1.8, 40), (2.2, 15), (2.8, 30), (4.0, 20), (8.0, 8)] {
            try photo("AO 50mm F1.8", focal: 50, aperture: aperture, count: count)
        }
        // Only the widest shot: nothing in the files or the name.
        for (aperture, count) in [(2.8, 12), (4.0, 30), (5.6, 30), (8.0, 25), (11.0, 10)] {
            try photo("AO Mystery", focal: 90, aperture: aperture, count: count)
        }
        // A zoom with only its specification, f/2.8 at 24 mm to f/4 at 70 mm.
        for (focal, aperture, count) in [(24.0, 2.8, 30), (24.0, 5.6, 20), (50.0, 3.5, 20), (70.0, 4.0, 25), (70.0, 8.0, 15)] {
            try photo("AO Zoom", focal: focal, aperture: aperture, specification: [24, 70, 2.8, 4], count: count)
        }
        // A compact standing in for its lens, and a phone.
        for (aperture, count) in [(1.8, 25), (2.8, 15), (4.0, 10)] {
            try photo(nil, make: "SONY", model: "DSC-RX100M3", focal: 8.8, aperture: aperture, maximum: 1.8, count: count)
        }
        try photo("iPhone 13 back dual wide camera 5.1mm f/1.6", make: "Apple", model: "iPhone 13", focal: 5.1, aperture: 1.6, maximum: 1.6, count: 80)
    }
}
#endif
