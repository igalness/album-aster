#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M30b-00: the Take out today panel with long names. `-renderScreens m30b`. Today fixed at
/// 7 December 2026, in-memory stores only, each screen with defaults of its own.
extension ScreenRenderer {
    static func m30bScreens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let wide = ("", CGSize(width: 1440, height: 900)), minimum = ("minimum-window/", ContentView.minimumSize)
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = [wide, minimum]) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

        let sample = throwawayLibrary("m30b-gear", sample: true)
        guard let sampleId = sample.sample.record?.id,
              let names = try? MediaStore.inMemory(),
              let namesId = try? names.importSource(ListedSource(items: GearNames.items())).sourceId else { return screens }
        /// My gear with `ticks`, on the sample or on the invented gear names.
        func gear(_ name: String, ticks: [GearMark], today: Day = renderToday, invented: Bool = false,
                  store: MediaStore? = nil, sourceId: Int64? = nil, sizes: [(String, CGSize)]? = nil) async {
            let defaults = freshDefaults("render-m30b-\(name)")
            var owned = OwnedGear()
            for mark in ticks { owned.set(mark, owned: true) }
            OwnedGearMemory(defaults: defaults).save(owned)
            let id = sourceId ?? (invented ? namesId : sampleId)
            let model = StatisticsModel(store: store ?? (invented ? names : sample.store), sourceId: id,
                                        sourceName: invented ? "Invented gear names" : store == nil ? "Sample library" : "Listed",
                                        isSample: !invented && store == nil, selected: Statistic.standard[1], defaults: defaults)
            await model.load()
            model.showsGear = true
            model.gear.fixedToday = today
            await model.gear.open(filters: model.filters)
            let pick = model.gear.pick
            note("\(name): \(model.gear.takeOut.map(Self.describe) ?? "counting")"
                 + (pick.map { " · showing \"\($0.label)\" (\($0.label.count) characters): \($0.facts(mostly: model.gear.mostly(for: $0)))" } ?? ""))
            add(name, StatisticsView(model: model, scrolls: false), sizes: sizes ?? [wide, minimum])
        }
        let gearNames = (try? Statistics(store: names).gearUse(filters: FilterSet(sourceIds: [namesId]), today: renderToday)) ?? []
        func camera(_ model: String) -> GearMark? {
            gearNames.first { $0.kind == .camera && $0.name.hasSuffix(model) }.map { GearMark(kind: .camera, name: $0.name) }
        }

        // The pick of the M30 review, the sample's kit zoom.
        await gear("gear/1-zoom-lens-pick", ticks: [GearMark(kind: .lens, name: "XF18-55mmF2.8-4 R LM OIS")])
        // An invented lens with a 45-character name, used on a camera with a long name: "mostly" on its own line.
        await gear("gear/2-45-character-pick", ticks: [GearNames.lensMarks[2]], invented: true)
        // The rest of the check's picks: the 10, 25 and 70-character lenses and the long camera.
        for (index, length) in [(0, 10), (1, 25), (3, 70)] {
            await gear("long-names/lens-\(length)-characters", ticks: [GearNames.lensMarks[index]], invented: true)
        }
        if let long = camera(GearNames.longCamera) { await gear("long-names/camera-long-name", ticks: [long], invented: true) }
        if let short = camera(GearNames.shortCamera) { await gear("long-names/camera-short-name", ticks: [short], invented: true) }

        // A name too long for two lines even at the smallest step: cut in the middle of its second line.
        let endless = "AO 12-24mm F2.8 DG DN Art with 1.4x Teleconverter, Macro Extension Tube 16, Variable ND Filter Kit, Lens Hood and Weather Cover"
        if let cut = try? MediaStore.inMemory(),
           let cutId = try? cut.importSource(ListedSource(items: (0..<60).map { index in
               var item = MediaItem(sourceItemId: "cut-\(index)", kind: .photo)
               item.captureDate = String(format: "2020-%02d-10T10:00:00", 1 + index % 12)
               item.makeRaw = GearNames.make
               item.modelRaw = GearNames.shortCamera
               item.lens = endless
               return item
           })).sourceId {
            await gear("long-names/lens-\(endless.count)-characters-cut", ticks: [GearMark(kind: .lens, name: endless)], store: cut, sourceId: cutId)
        }

        // Each "no pick" line at the minimum window.
        let xt3 = GearMark(kind: .camera, name: "Fujifilm · X-T3"), iPhone = GearMark(kind: .camera, name: "Apple · iPhone 13")
        await gear("no-pick/1-nothing-ticked", ticks: [], sizes: [minimum])
        let uses = (try? Statistics(store: sample.store).gearUse(filters: FilterSet(sourceIds: [sampleId]), today: renderToday)) ?? []
        if let last = uses.first(where: { $0.kind == .camera && $0.name == xt3.name })?.last {
            await gear("no-pick/2-all-used-recently", ticks: [xt3], today: Self.day(last, plus: 7), sizes: [minimum])
        }
        await gear("no-pick/3-only-phones", ticks: [iPhone], sizes: [minimum])
        await gear("no-pick/4-none-found", ticks: [GearMark(kind: .camera, name: "Nikon · D610")], sizes: [minimum])
        if let bare = try? MediaStore.inMemory(),
           let bareId = try? bare.importSource(ListedSource(items: (0..<20).map { index in
               var item = MediaItem(sourceItemId: "bare-\(index)", kind: .photo)
               item.captureDate = "2020-05-0\(index % 9 + 1)T10:00:00"
               return item
           })).sourceId {
            await gear("no-pick/5-no-camera-details", ticks: [xt3], store: bare, sourceId: bareId, sizes: [minimum])
        }
        return screens
    }
}
#endif
