#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M30: the renders after the fixes, and the 1.4.0 store screenshots. `-renderScreens m30`.
/// Today fixed at 7 December 2026, in-memory stores only, each screen with defaults of its own.
extension ScreenRenderer {
    static func m30Screens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let both = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = both) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        let sample = throwawayLibrary("m30-gear", sample: true)
        guard let sampleId = sample.sample.record?.id else { return screens }
        /// My gear on the sample, with `ticks` already made, or `tickedNow` ticked the real way
        /// (`GearModel.toggle`, as a click on the row does) after the tab opened.
        func gearModel(_ name: String, ticks: [GearMark] = [], tickedNow: [GearMark] = []) async -> StatisticsModel {
            let defaults = freshDefaults("render-m30-gear-\(name)")
            var owned = OwnedGear()
            for mark in ticks { owned.set(mark, owned: true) }
            OwnedGearMemory(defaults: defaults).save(owned)
            let model = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: "Sample library", isSample: true,
                                        selected: Statistic.standard[1], defaults: defaults)
            await model.load()
            model.showsGear = true
            model.gear.fixedToday = renderToday
            await model.gear.open(filters: model.filters)
            for mark in tickedNow {
                if let row = model.gear.list?.row(mark) { model.gear.toggle(row) } else { note("gear/\(name): no row for \(mark.name)") }
            }
            let pick = model.gear.pick
            note("gear/\(name): view \(model.gear.view), mine \(model.gear.list?.mine.map(\.name) ?? []), "
                 + "\(model.gear.takeOut.map(Self.describe) ?? "counting"), position \(model.gear.position ?? "none")"
                 + (pick.map { " · showing \($0.name) (\($0.kind == .lens ? "lens, glyph \(Glyph.forLens($0.name, isPhone: false).map { "\($0)" } ?? "-")" : "camera")): "
                     + "\($0.facts(mostly: model.gear.mostly(for: $0))), years \(model.gear.years(for: $0).map { "\($0.first)–\($0.last)" } ?? "none")" } ?? ""))
            return model
        }
        let xt3 = GearMark(kind: .camera, name: "Fujifilm · X-T3"), rx100 = GearMark(kind: .camera, name: "Sony · DSC-RX100M3")
        let iPhone = GearMark(kind: .camera, name: "Apple · iPhone 13")

        // M30-01 / 00b: two ticks, the second ranking first (the RX100 III, last used 2019, after
        // the X-T3): the panel is on the first candidate, "1 OF 2".
        add("gear/1-two-ticks-second-ranks-first", StatisticsView(model: await gearModel("two-ticks", tickedNow: [xt3, rx100]), scrolls: false))

        // M30-01 / 00d: a prime lens pick and a zoom lens pick (the sample's XF23mmF2 and its kit
        // zoom), each the only gear ticked, so each is the pick.
        add("gear/2-prime-lens-pick", StatisticsView(model: await gearModel("prime", ticks: [GearMark(kind: .lens, name: "XF23mmF2 R WR")]), scrolls: false))
        add("gear/3-zoom-lens-pick", StatisticsView(model: await gearModel("zoom", ticks: [GearMark(kind: .lens, name: "XF18-55mmF2.8-4 R LM OIS")]), scrolls: false))

        // M30-01 / 00c: the strip with each of the nine places chosen, at the minimum window.
        guard let make = sampleModels("m30-strip") else { return screens }
        for place in StripPlace.all {
            let model: StatisticsModel
            switch place {
            case .statistic(let statistic): model = await make(statistic.id, nil, nil)
            case .gear: model = await gearModel("strip", ticks: [xt3, rx100, iPhone])
            }
            add("strip/\(place.number)-\(place.id)", StatisticsView(model: model, scrolls: false), sizes: [("minimum-window/", ContentView.minimumSize)])
        }
        note("strip step widths \(StripMetrics.stepWidths.map { String(format: "%.1f", $0) })")

        // M30-03: the store screenshots.
        screens += await store140Screens()
        return screens
    }

    /// M30-03: the store screenshots of 1.4.0 at 2880 × 1800 in the default Cyan, each with defaults
    /// of its own: the thirteen of 1.3.0 as 1.4.0 draws them, then My gear and an opened list.
    static func store140Screens() async -> [Screen] {
        var screens = await storeScreens() + store130Screens()
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let size = CGSize(width: 1440, height: 900)
        func add(_ name: String, _ view: some View) { screens.append(Screen(name: "store/" + name, size: size, view: AnyView(view), accent: cyan)) }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        // 14: Mine with a lens pick, its years and "mostly", from the sample. The XF23 ranks
        // before the X-T3 it is used on (the same last day, fewer photos); the iPhone is never picked.
        let sample = throwawayLibrary("store140-gear", sample: true)
        if let sampleId = sample.sample.record?.id {
            let defaults = freshDefaults("render-store140-gear")
            var owned = OwnedGear()
            for mark in [GearMark(kind: .camera, name: "Fujifilm · X-T3"), GearMark(kind: .lens, name: "XF23mmF2 R WR"),
                         GearMark(kind: .camera, name: "Apple · iPhone 13")] { owned.set(mark, owned: true) }
            OwnedGearMemory(defaults: defaults).save(owned)
            let model = StatisticsModel(store: sample.store, sourceId: sampleId, sourceName: sample.sample.name, isSample: true,
                                        selected: Statistic.standard[1], defaults: defaults)
            await model.load()
            model.showsGear = true
            model.gear.fixedToday = renderToday
            await model.gear.open(filters: model.filters)
            let pick = model.gear.pick
            note("store/14-my-gear: view \(model.gear.view), mine \(model.gear.list?.mine.map(\.name) ?? []), "
                 + "pick \(pick.map { "\($0.name) (\($0.kind)): \($0.facts(mostly: model.gear.mostly(for: $0)))" } ?? "none")")
            add("14-my-gear", StatisticsView(model: model, scrolls: false))
        }

        // 15: Lenses with Smaller items opened the real way, from the large invented library.
        if let large = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: large)) != nil {
            let model = await storeModels("store140-large", large, sourceId: nil, sourceName: "All sources")("lenses", nil, nil)
            model.setSmallerOpen(true, for: model.selected)
            note("store/15-smaller-items-open: smaller items \(model.summary(for: model.selected)?.smallerCount ?? 0)")
            add("15-smaller-items-open", StatisticsView(model: model, scrolls: false))
        }
        return screens
    }
}
#endif
