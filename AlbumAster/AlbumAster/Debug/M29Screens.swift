#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M29: Smaller items opened the real way, and the rest of My gear. `-renderScreens m29`.
/// Every screen at 2880 x 1800 and at the minimum window, today fixed at 7 December 2026, on
/// in-memory stores of invented photos with defaults of their own.
extension ScreenRenderer {
    static func m29Screens() async -> [Screen] {
        var screens: [Screen] = []
        guard let large = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: large)) != nil else { return screens }
        let make = storeModels("m29", large, sourceId: nil, sourceName: "All sources")
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        // Smaller items opened the real way: setSmallerOpen, as a click or the View menu does,
        // drawn where the list then scrolls to (the row first in view, the opened rows under it).
        for (name, id, split) in [("1-cameras-open", "cameras", String?.none), ("2-lenses-open", "lenses", nil),
                                  ("3-cameras-by-lens-open", "cameras", "lensName")] {
            let model = await make(id, nil, split == nil ? nil : .pie)
            if let split, let chosen = Split(id: split) { await model.applySplit(chosen, for: model.selected) }
            model.setSmallerOpen(true, for: model.selected)
            note("smaller/\(name): smaller items \(model.summary(for: model.selected)?.smallerCount ?? 0), scroll \(String(describing: model.smallerScroll?.place))")
            add("smaller/\(name)", StatisticsView(model: model, scrolls: false))
        }

        // My gear on the sample library.
        let sample = throwawayLibrary("m29-gear", sample: true)
        guard let sampleId = sample.sample.record?.id else { return screens }
        func gear(_ name: String, ticks: [GearMark], today: Day = renderToday, view: GearModel.ListView? = nil, steps: Int = 0,
                  store: MediaStore? = nil, sourceId: Int64?? = nil, sourceName: String = "Sample library") async {
            let defaults = freshDefaults("render-m29-gear-\(name)")
            var owned = OwnedGear()
            for mark in ticks { owned.set(mark, owned: true) }
            OwnedGearMemory(defaults: defaults).save(owned)
            let id = sourceId ?? sampleId
            let model = StatisticsModel(store: store ?? sample.store, sourceId: id, sourceName: sourceName, isSample: store == nil && id == sampleId,
                                        selected: Statistic.standard[1], defaults: defaults)
            await model.load()
            model.showsGear = true
            model.gear.fixedToday = today
            await model.gear.open(filters: model.filters)
            if let view { model.gear.show(view) }
            for _ in 0..<steps { model.gear.another() }
            let pick = model.gear.pick
            note("gear/\(name): view \(model.gear.view), \(model.gear.list?.cameras.count ?? 0) cameras, \(model.gear.list?.lenses.count ?? 0) lenses, "
                 + "\(model.gear.list?.mine.count ?? 0) mine, \(model.gear.takeOut.map(Self.describe) ?? "counting")"
                 + (pick.map { " · showing \($0.name): \($0.facts(mostly: model.gear.mostly(for: $0))), years \(model.gear.years(for: $0).map { "\($0.first)–\($0.last)" } ?? "none")" } ?? ""))
            add("gear/\(name)", StatisticsView(model: model, scrolls: false))
        }
        let xt3 = GearMark(kind: .camera, name: "Fujifilm · X-T3"), rx100 = GearMark(kind: .camera, name: "Sony · DSC-RX100M3")
        let xf23 = GearMark(kind: .lens, name: "XF23mmF2 R WR"), iPhone = GearMark(kind: .camera, name: "Apple · iPhone 13")
        await gear("1-cameras-nothing-ticked", ticks: [])
        await gear("2-lenses", ticks: [xt3, rx100, xf23, iPhone], view: .lenses)
        await gear("3-mine-with-a-pick", ticks: [xt3, rx100, xf23, iPhone])
        await gear("4-cameras-ticked", ticks: [xt3, rx100, xf23, iPhone], view: .cameras)
        // A camera pick and a lens pick, each with its years and "mostly".
        await gear("5-camera-pick", ticks: [xt3])
        await gear("6-lens-pick", ticks: [xf23])
        // Another moves the pick, and its mark in the list.
        await gear("7-mine-another", ticks: [xt3, rx100, xf23, iPhone], steps: 1)
        // Facts that need two lines at the minimum window: a long lens name, on an invented source.
        if let long = try? MediaStore.inMemory(), let longId = try? long.importSource(ListedSource(items: Self.longLensItems())).sourceId {
            await gear("8-facts-on-two-lines", ticks: [GearMark(kind: .camera, name: "Canon · EOS-1D X Mark III")], store: long,
                       sourceId: longId, sourceName: "Listed")
        }
        // Each state with no pick.
        let uses = (try? Statistics(store: sample.store).gearUse(filters: FilterSet(sourceIds: [sampleId]), today: renderToday)) ?? []
        if let last = uses.first(where: { $0.kind == .camera && $0.name == xt3.name })?.last {
            await gear("9-no-pick-all-used-recently", ticks: [xt3], today: Self.day(last, plus: 7))
        }
        await gear("10-no-pick-only-phones", ticks: [iPhone])
        await gear("11-no-pick-none-found", ticks: [GearMark(kind: .camera, name: "Nikon · D610")])
        if let bare = try? MediaStore.inMemory(),
           let bareId = try? bare.importSource(ListedSource(items: (0..<20).map { index in
               var item = MediaItem(sourceItemId: "bare-\(index)", kind: .photo)
               item.captureDate = "2020-05-0\(index % 9 + 1)T10:00:00"
               return item
           })).sourceId {
            await gear("12-no-pick-no-camera-details", ticks: [xt3], store: bare, sourceId: bareId, sourceName: "Listed")
        }
        // The nothing-ticked state is 1. From the large invented store: My gear on Lenses.
        await gear("13-large-lenses", ticks: [], view: .lenses, store: large, sourceId: .some(nil), sourceName: "All sources")
        return screens
    }

    /// An invented camera whose lens has a long name, used mostly with it, years ago.
    static func longLensItems() -> [MediaItem] {
        (0..<240).map { index in
            var item = MediaItem(sourceItemId: "long-\(index)", kind: .photo)
            item.captureDate = String(format: "20%02d-%02d-%02dT10:00:00", 12 + index % 11, 1 + index % 12, 1 + index % 27)
            item.makeRaw = "Canon"
            item.modelRaw = "Canon EOS-1D X Mark III"
            item.lens = index % 5 == 0 ? "EF24-70mm f/2.8L II USM" : "EF100-400mm f/4.5-5.6L IS II USM + Extender EF1.4x III"
            return item
        }
    }
}
#endif
