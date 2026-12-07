#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M28: Smaller items open, and My gear. `-renderScreens m28`.
extension ScreenRenderer {
    /// Models on one throwaway store, each with defaults of its own. The sample folds no list
    /// (4 cameras, 6 lenses, 13 countries), nor does the fixture, so the Smaller items screens
    /// are drawn on the large invented library (about 88,000 invented photos), All sources.
    static func storeModels(_ name: String, _ store: MediaStore, sourceId: Int64?, sourceName: String, isSample: Bool = false)
        -> (String, DateRange?, ChartStyle?) async -> StatisticsModel {
        var made = 0
        return { id, range, style in
            made += 1
            let defaults = freshDefaults("render-\(name)-\(made)")
            let statistic = Statistic.standard.first { $0.id == id }!
            if let style { defaults.set(style.rawValue, forKey: "chartStyle.\(id)") }
            let model = StatisticsModel(store: store, sourceId: sourceId, sourceName: sourceName, isSample: isSample,
                                        selected: statistic, defaults: defaults)
            await model.load()
            await model.applyRange(range)
            return model
        }
    }

    static func m28Screens() async -> [Screen] {
        var screens: [Screen] = []
        guard let store = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: store)) != nil else { return screens }
        let make = storeModels("m28", store, sourceId: nil, sourceName: "All sources")
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let sizes = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ view: some View, sizes: [(String, CGSize)] = sizes) {
            for (folder, size) in sizes { screens.append(Screen(name: folder + name, size: size, view: AnyView(view), accent: cyan)) }
        }
        func log(_ name: String, _ model: StatisticsModel) {
            guard let summary = model.summary(for: model.selected) else { return }
            FileHandle.standardError.write(Data(("\(name): \(summary.listRows.count) list rows, smaller items \(summary.smallerCount)"
                + " (\(summary.smallerRows.count) opened\(summary.smallerBeyond.map { ", \($0.items) beyond" } ?? ""))\n").utf8))
        }

        // Smaller items closed and open, in the chart each opens with.
        for (index, (id, style)) in [("cameras", ChartStyle?.none), ("lenses", nil), ("countries", nil)].enumerated() {
            for open in [false, true] {
                let model = await make(id, nil, style)
                model.setSmallerOpen(open, for: model.selected)
                let name = "smaller/\(index + 1)-\(id)-\(open ? "open" : "closed")"
                log(name, model)
                add(name, StatisticsView(model: model, scrolls: false, listAtEnd: !open, listAtSmaller: open))
            }
        }
        let camerasByLens = await make("cameras", nil, .pie)
        await camerasByLens.applySplit(Split(id: "lensName")!, for: camerasByLens.selected)
        camerasByLens.setSmallerOpen(true, for: camerasByLens.selected)
        log("smaller/4-cameras-by-lens-open", camerasByLens)
        add("smaller/4-cameras-by-lens-open", StatisticsView(model: camerasByLens, scrolls: false, listAtSmaller: true))
        let lensesOverTime = await make("lenses", nil, .overTime)
        lensesOverTime.setSmallerOpen(true, for: lensesOverTime.selected)
        log("smaller/5-lenses-over-time-open", lensesOverTime)
        add("smaller/5-lenses-over-time-open", StatisticsView(model: lensesOverTime, scrolls: false, listAtSmaller: true))
        // Hover: a row the chart folds lights the chart's "Smaller items".
        let hovered = await make("lenses", nil, .pie)
        hovered.setSmallerOpen(true, for: hovered.selected)
        hovered.hoveredKey = hovered.summary(for: hovered.selected)?.smallerRows.first?.key
        add("smaller/6-lenses-opened-row-hovered", StatisticsView(model: hovered, scrolls: false, listAtSmaller: true))

        // My gear, on the sample with today fixed at 7 December 2026: the strip with nine names,
        // All found with nothing ticked, Mine with a pick, and each case with no pick.
        let sample = throwawayLibrary("m28-gear", sample: true)
        if let id = sample.sample.record?.id {
            func gear(_ name: String, ticks: [GearMark], today: Day = renderToday, view: GearModel.ListView? = nil,
                      store: MediaStore = sample.store, sourceId: Int64? = id, sourceName: String = "Sample library",
                      sizes: [(String, CGSize)] = sizes) async {
                let suite = "render-m28-gear-\(name)"
                let defaults = freshDefaults(suite)
                var owned = OwnedGear()
                for mark in ticks { owned.set(mark, owned: true) }
                OwnedGearMemory(defaults: defaults).save(owned)
                let model = StatisticsModel(store: store, sourceId: sourceId, sourceName: sourceName, isSample: sourceId == id,
                                            selected: Statistic.standard[1], defaults: defaults)
                await model.load()
                model.showsGear = true
                model.gear.fixedToday = today
                await model.gear.open(filters: model.filters)
                if let view { model.gear.show(view) }
                FileHandle.standardError.write(Data("gear/\(name): \(model.gear.list?.cameras.count ?? 0) cameras, \(model.gear.list?.lenses.count ?? 0) lenses, \(model.gear.list?.mine.count ?? 0) mine, \(String(describing: model.gear.takeOut.map(Self.describe)))\n".utf8))
                add("gear/\(name)", StatisticsView(model: model, scrolls: false), sizes: sizes)
            }
            let xt3 = GearMark(kind: .camera, name: "Fujifilm · X-T3"), rx100 = GearMark(kind: .camera, name: "Sony · DSC-RX100M3")
            let xf23 = GearMark(kind: .lens, name: "XF23mmF2 R WR"), iPhone = GearMark(kind: .camera, name: "Apple · iPhone 13")
            await gear("1-all-found-nothing-ticked", ticks: [])
            await gear("2-mine-with-a-pick", ticks: [xt3, rx100, xf23, iPhone])
            await gear("3-all-found-ticked", ticks: [xt3, rx100, xf23, iPhone], view: .all)
            // Everything ticked used in the last 30 days: today a week after the X-T3's last photo.
            let uses = (try? Statistics(store: sample.store).gearUse(filters: FilterSet(sourceIds: [id]), today: renderToday)) ?? []
            if let last = uses.first(where: { $0.kind == .camera && $0.name == xt3.name })?.last {
                await gear("4-no-pick-all-used-recently", ticks: [xt3], today: Self.day(last, plus: 7))
            }
            await gear("5-no-pick-only-phones", ticks: [iPhone])
            await gear("6-no-pick-none-found", ticks: [GearMark(kind: .camera, name: "Nikon · D610")])
            // A source with no camera details at all: the screen's usual empty state.
            if let bare = try? MediaStore.inMemory(),
               let bareId = try? bare.importSource(ListedSource(items: (0..<20).map { index in
                   var item = MediaItem(sourceItemId: "bare-\(index)", kind: .photo)
                   item.captureDate = "2020-05-0\(index % 9 + 1)T10:00:00"
                   return item
               })).sourceId {
                await gear("7-no-camera-details", ticks: [xt3], store: bare, sourceId: bareId, sourceName: "Listed")
            }
            // The large invented library at the minimum window.
            await gear("8-large-all-found", ticks: [], store: store, sourceId: nil, sourceName: "All sources",
                       sizes: [("minimum-window/", ContentView.minimumSize)])
        }
        FileHandle.standardError.write(Data("strip step: \(StripFit.drawnStep)\n".utf8))
        return screens
    }

    /// "Today" for every My gear render.
    static let renderToday = Day(year: 2026, month: 12, day: 7)

    static func day(_ day: Day, plus days: Int) -> Day {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
        return Day.today(calendar.date(byAdding: .day, value: days, to: date)!, calendar: calendar)
    }

    static func describe(_ takeOut: TakeOut) -> String {
        if case .pick(let pick) = takeOut { return "pick \(pick.today.name) of \(pick.candidates.count)" }
        return "\(takeOut)"
    }
}
#endif
