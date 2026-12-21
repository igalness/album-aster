#if DEBUG
// Debug builds only.
import AsterCore
import Foundation

/// M25-02: opening a saved view does exactly what making its choices by hand would do
/// (`-isolated -checkSavedViews`). For views of every chart kind, with and without a split,
/// a range and a lens, on the sample and on All sources: a model that opens the view from
/// another state, and a fresh model on which the same choices are made with the controls'
/// own setters, end with the same choices, the same numbers, the same stored settings and the
/// same share image, byte for byte. Views with a part that does not fit open with the rest.
/// Returns the failures.
@MainActor
enum SavedViewsCheck {
    static func run(library: Library) async -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            if !ok { FileHandle.standardError.write(Data("  FAIL \(what)\n".utf8)) }
            if !ok { failures.append(what) }
        }
        library.addSample()
        library.addInventedFolder(named: "Invented trips")
        await library.waitForScans()
        guard let sampleId = library.sample.record?.id else {
            check(false, "the sample is scanned")
            return failures
        }
        let accent = AccentColors(rgb: AccentChoice.default.rgb)
        func month(_ key: String) -> Month { Month(key: key)! }
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        func fresh(_ suite: String) -> UserDefaults {
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            return defaults
        }
        /// Lets the setters' own counting land, then counts what the screen shows, the same way for both models.
        func settle(_ model: StatisticsModel) async {
            try? await Task.sleep(for: .milliseconds(300))
            await model.load()
            await model.countSplitIfNeeded()
            await model.countOverTimeIfNeeded()
            if model.selected.hasLensPicker { await model.loadLensStatistics() }
            try? await Task.sleep(for: .milliseconds(100))
        }

        let long = DateRange(first: month("2019-03"), last: month("2021-08"))
        let short = DateRange(first: month("2022-01"), last: month("2023-06"))
        var opened = 0, images = 0
        for (sourceId, name) in [(sampleId as Int64?, "sample"), (nil, "all sources")] {
            // A lens this source has, for Focal lengths.
            let probe = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, defaults: fresh("check-saved-probe"))
            await probe.load()
            let lens = probe.lenses.first?.key
            // The invented folder of All sources has no lens names; the sample has.
            check(lens != nil || sourceId == nil, "\(name): a lens to pick")

            let views: [SavedView] = [
                SavedView(statistic: "cameras", chartKind: .bar, split: "lensName", range: long, lens: nil),
                SavedView(statistic: "cameras", chartKind: .overTime, split: "lensName", range: nil, lens: nil),
                SavedView(statistic: "lenses", chartKind: .overTime, split: nil, range: short, lens: nil),
                SavedView(statistic: "brands", chartKind: .pie, split: nil, range: nil, lens: nil),
                SavedView(statistic: "countries", chartKind: .bar, split: "camera", range: DateRange(first: month("2019-01"), last: nil), lens: nil),
                SavedView(statistic: "years", chartKind: .bar, split: "country", range: short, lens: nil),
                SavedView(statistic: "years", chartKind: .bar, split: nil, range: DateRange(first: nil, last: month("2020-12")), lens: nil),
                SavedView(statistic: "focalLengths", chartKind: .bar, split: nil, range: long, lens: lens),
                SavedView(statistic: "focalRanges", chartKind: .pie, split: "brand", range: nil, lens: nil),
                SavedView(statistic: "phoneCameras", chartKind: .overTime, split: nil, range: long, lens: nil),
                // M32-03: Apertures holds a lens too; M32-05: and has Over time.
                SavedView(statistic: "apertures", chartKind: .bar, split: nil, range: long, lens: lens),
                SavedView(statistic: "apertures", chartKind: .overTime, split: nil, range: nil, lens: nil),
                // M33-03: Stops down holds a lens and has Over time; M33-04: Lenses by Stops down.
                SavedView(statistic: "stopsDown", chartKind: .bar, split: nil, range: long, lens: lens),
                SavedView(statistic: "stopsDown", chartKind: .overTime, split: nil, range: short, lens: nil),
                SavedView(statistic: "lenses", chartKind: .bar, split: "stopsDownSplit", range: nil, lens: nil),
            ]
            for (index, view) in views.enumerated() {
                let what = "\(name) view \(index) \(view.statistic) \(view.chartKind?.rawValue ?? "-") \(view.split ?? "-") \(view.range.map { "\($0.first?.key ?? "…")…\($0.last?.key ?? "…")" } ?? "all time") \(view.lens ?? "")"
                // Opened from another state: another statistic showing, the view's own statistic
                // remembered with another kind and split, another range and lens.
                let openedDefaults = fresh("check-saved-opened")
                let model = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, defaults: openedDefaults)
                await model.load()
                let own = statistic(view.statistic)
                if let other = own.charts.first(where: { $0 != view.chartKind }) { model.setChartStyle(other, for: own) }
                if let other = own.splits.first(where: { $0.id != view.split }) { model.setSplit(other, for: own) }
                model.selected = statistic("focalLengths")
                model.lens = probe.lenses.last?.key
                model.setRange(DateRange(first: month("2016-01"), last: month("2017-12")), final: true)
                await settle(model)
                model.selected = statistic(view.statistic == "countries" ? "brands" : "countries")
                await settle(model)
                model.apply(view)
                await settle(model)

                // The same choices by hand on a fresh model, with the setters the controls use.
                let handDefaults = fresh("check-saved-by-hand")
                let hand = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, defaults: handDefaults)
                await hand.load()
                hand.selected = own
                if own.hasLensPicker { hand.lens = view.lens }
                if view.range != nil { hand.setRange(view.range, final: true) }
                if let split = view.split.flatMap(Split.init(id:)) { hand.setSplit(split, for: own) }
                if let kind = view.chartKind, hand.chartStyle(for: own) != kind { hand.setChartStyle(kind, for: own) }
                await settle(hand)
                opened += 1

                check(model.savedState == hand.savedState, "\(what): the same choices (\(model.savedState) against \(hand.savedState))")
                check(model.savedState.matches(SavedView(statistic: view.statistic, chartKind: view.chartKind, split: view.split,
                                                         range: view.range.flatMap { $0.clamped(to: model.histogram) }, lens: view.lens)),
                      "\(what): the screen matches the view")
                check(model.summary(for: own) == hand.summary(for: own), "\(what): the same numbers")
                check(model.splitSummary(for: own) == hand.splitSummary(for: own), "\(what): the same split")
                check(model.overTimeSummary(for: own) == hand.overTimeSummary(for: own), "\(what): the same grid")
                check(model.drawnStyle(for: own) == hand.drawnStyle(for: own), "\(what): the same kind drawn")
                check(model.countedRange == hand.countedRange && model.rangeCount == hand.rangeCount, "\(what): the same range and count")
                // The remembered kind, stored or the statistic's default: the same choice either way.
                check(model.chartStyle(for: own) == hand.chartStyle(for: own), "\(what): the same remembered kind")
                check(DateRangeMemory(defaults: openedDefaults).range(for: sourceId) == DateRangeMemory(defaults: handDefaults).range(for: sourceId),
                      "\(what): the same remembered range")
                for key in ["split.\(own.id)"] {
                    let a = openedDefaults.object(forKey: key), b = handDefaults.object(forKey: key)
                    check(String(describing: a) == String(describing: b), "\(what): the same setting \(key) (\(String(describing: a)) against \(String(describing: b)))")
                }
                // The share image of a screen opened from a view is the one made by hand, byte for byte.
                let sheet = ShareImage.make(model: model, accent: accent)?.png
                let byHand = ShareImage.make(model: hand, accent: accent)?.png
                // Both empty where the view's range has nothing to draw on this source.
                check(sheet == byHand && (sheet != nil) == model.canShare, "\(what): the same share image")
                if sheet != nil { images += 1 }
                // A view's name is never on its card.
                if let card = model.shareCard() { check(!card.texts.contains { $0.contains("Saved") }, "\(what): no view name on the card") }
            }

            // Parts that do not fit: a split the statistic does not allow, a kind it does not have,
            // a lens this source does not have, a range off its track. The rest is applied.
            let model = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, defaults: fresh("check-saved-misfit"))
            await model.load()
            model.apply(SavedView(statistic: "lenses", chartKind: .pie, split: "brand", range: long, lens: nil))
            await settle(model)
            check(model.selected.id == "lenses" && model.split(for: model.selected) == nil && model.chartStyle(for: model.selected) == .pie
                  && model.dateRange == long.clamped(to: model.histogram), "\(name): a split Lenses does not allow is skipped")
            model.apply(SavedView(statistic: "years", chartKind: .pie, split: "country", range: nil, lens: nil))
            await settle(model)
            check(model.selected.id == "years" && model.chartStyle(for: model.selected) == .bar && model.split(for: model.selected)?.id == "country"
                  && model.dateRange == nil, "\(name): a kind Years does not have is skipped")
            model.apply(SavedView(statistic: "focalLengths", chartKind: .bar, split: nil, range: nil, lens: "No Such Lens 1:1"))
            await settle(model)
            check(model.selected.id == "focalLengths" && model.lens == nil, "\(name): a lens this source does not have opens all lenses")
            model.apply(SavedView(statistic: "brands", chartKind: .bar, split: nil, range: DateRange(first: month("1990-01"), last: month("1995-06")), lens: nil))
            await settle(model)
            check(model.dateRange == DateRange(first: month("1990-01"), last: month("1995-06")).clamped(to: model.histogram),
                  "\(name): a range off the track is clamped as a remembered range is")

            // M32-03: one picked lens, shared by Focal lengths and Apertures; any other view or tab clears it.
            if let lens {
                let shared = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, defaults: fresh("check-saved-misfit"))
                await shared.load()
                shared.place = .statistic(statistic("focalLengths"))
                shared.lens = lens
                await settle(shared)
                shared.place = .statistic(statistic("apertures"))
                await settle(shared)
                check(shared.lens == lens && shared.savedState.lens == lens, "\(name): the lens picked on Focal lengths is still picked on Apertures")
                check(shared.summary(for: statistic("apertures"))?.leftOut == 0, "\(name): with a lens picked nothing is left out")
                // M33-03: and on Stops down.
                shared.place = .statistic(statistic("stopsDown"))
                await settle(shared)
                check(shared.lens == lens && shared.savedState.lens == lens, "\(name): the lens picked on Focal lengths is still picked on Stops down")
                shared.place = .statistic(statistic("lenses"))
                check(shared.lens == nil, "\(name): moving to Lenses clears the lens")
                shared.place = .statistic(statistic("focalLengths"))
                shared.lens = lens
                shared.place = .gear
                check(shared.lens == nil, "\(name): moving to My gear clears the lens")
                // M32-02: tab 04 opens on the view used last.
                shared.place = .statistic(statistic("apertures"))
                shared.open(StripTab.all[0])
                shared.open(StripTab.lenses)
                check(shared.place.id == "apertures", "\(name): 04 Lenses opens on the view used last (\(shared.place.id))")
            }
        }
        check(opened == 30, "every view opened (\(opened))")
        check(images >= 12, "share images compared (\(images))")
        FileHandle.standardError.write(Data("  \(opened) views opened, \(images) share images compared byte for byte\n".utf8))
        for suite in ["check-saved-probe", "check-saved-opened", "check-saved-by-hand", "check-saved-misfit"] {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return failures
    }
}
#endif
