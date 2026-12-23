#if DEBUG
// Debug builds only.
import AsterCore
import Foundation

/// M21-00b: counting a statistic's splits ahead, without the window (`-isolated -checkCountAhead`).
/// M24-03: and its Over time, where it has one.
/// Returns the failures.
@MainActor
enum CountAheadCheck {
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
        let suite = "check-count-ahead"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func waitUntil(_ seconds: Double = 30, _ done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                if ContinuousClock.now > end { return false }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return true
        }
        let ranges: [DateRange?] = [nil, DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!),
                                    DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)]
        var pairs = 0, grids = 0
        // The sample, and All sources (the sample is left out of All sources, so: the folder).
        for (sourceId, name) in [(sampleId as Int64?, "sample"), (nil, "all sources")] {
            for range in ranges {
                for statistic in Statistic.standard where !statistic.splits.isEmpty || statistic.hasOverTime {
                    defaults.removePersistentDomain(forName: suite)
                    let model = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, selected: statistic, defaults: defaults)
                    model.isOnScreen = true
                    await model.load()
                    await model.applyRange(range)
                    let what = "\(name) \(statistic.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                    guard await waitUntil(30, { model.aheadFinished }) else {
                        check(false, "\(what): counted ahead")
                        continue
                    }
                    let statistics = Statistics(store: library.store)
                    // M24-03: Over time, counted ahead exactly as on demand, drawn at once when chosen.
                    if statistic.hasOverTime {
                        grids += 1
                        let onDemand = StatisticsModel.countOverTime(statistic, filters: model.filters, histogram: model.histogram,
                                                                     statistics: statistics)
                        check(model.aheadOverTimeCount() == onDemand, "\(what) over time: counted ahead = on demand")
                        let before = model.summary(for: statistic).map { ($0.total, $0.unknown) }
                        model.setChartStyle(.overTime, for: statistic)
                        await model.countOverTimeIfNeeded()
                        let drawn = model.overTimeSummary(for: statistic)
                        check(drawn != nil, "\(what) over time: drawn at once")
                        let after = model.summary(for: statistic).map { ($0.total, $0.unknown) }
                        check(before?.0 == after?.0 && before?.1 == after?.1, "\(what) over time: the same counts in the list")
                        // A model that counts it on demand draws the same grid.
                        let other = UserDefaults(suiteName: suite + "-on-demand")!
                        other.removePersistentDomain(forName: suite + "-on-demand")
                        other.set(ChartStyle.overTime.rawValue, forKey: "chartStyle.\(statistic.id)")
                        let fresh = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, selected: statistic, defaults: other)
                        await fresh.load()
                        await fresh.applyRange(range)
                        await fresh.countOverTimeIfNeeded()
                        check(drawn != nil && drawn == fresh.overTimeSummary(for: statistic), "\(what) over time: the same grid as on demand")
                        other.removePersistentDomain(forName: suite + "-on-demand")
                        model.setChartStyle(statistic.defaultChart, for: statistic)
                    }
                    for split in statistic.splits {
                        pairs += 1
                        // Exactly what counting on demand gives.
                        let onDemand = StatisticsModel.countSplit(statistic, split: split, filters: model.filters, histogram: model.histogram,
                                                                  statistics: statistics)
                        check(model.aheadCount(of: split) == onDemand, "\(what) by \(split.id): counted ahead = on demand")
                        // Choosing it draws at once, from what was counted ahead.
                        model.setSplit(split, for: statistic)
                        let drawn = model.splitSummary(for: statistic)
                        check(drawn != nil, "\(what) by \(split.id): drawn at once")
                        await model.applySplit(split, for: statistic)
                        check(drawn == model.splitSummary(for: statistic), "\(what) by \(split.id): the same summary as on demand")
                        model.setSplit(nil, for: statistic)
                    }
                    model.isOnScreen = false
                }
            }
        }
        // 2 sources × 3 ranges × 31 pairs (M25-04: six by Focal range; M33-04: Lenses and Years
        // by Stops down; M36-02: Cameras too); × 8 statistics with Over time (M32-05: Apertures; M33-03: Stops down).
        check(pairs == 186, "every pair checked (\(pairs))")
        check(grids == 2 * 3 * Statistic.standard.filter(\.hasOverTime).count, "every Over time checked (\(grids))")

        // What discards it, and what never starts it.
        defaults.removePersistentDomain(forName: suite)
        let cameras = Statistic.standard[1], lens = Split(id: "lensName")!
        let model = StatisticsModel(store: library.store, sourceId: sampleId, sourceName: "sample", selected: cameras, defaults: defaults)
        await model.load()
        check(!model.aheadFinished && model.aheadCount(of: lens) == nil, "a model not on screen counts nothing ahead")
        model.isOnScreen = true
        check(await waitUntil { model.aheadFinished }, "on screen: counted ahead")
        // Lenses is never split by Lens: nothing of Cameras' count ahead is left for it.
        check(model.aheadOverTimeCount() != nil, "on screen: Over time counted ahead")
        model.selected = Statistic.standard[3]
        check(model.aheadCount(of: lens) == nil, "another statistic: what was counted is gone")
        model.selected = Statistic.standard[0]
        check(model.aheadOverTimeCount() == nil, "another statistic: its Over time is not Cameras'")
        model.selected = cameras
        check(await waitUntil { model.aheadFinished }, "back: counted ahead again")
        guard let end = model.histogram.end else {
            check(false, "the sample has dated photos")
            return failures
        }
        model.setRange(DateRange(first: end.advanced(by: -30), last: end.advanced(by: -6)), final: false)
        check(model.aheadCount(of: lens) == nil && !model.aheadFinished, "dragging: discarded")
        check(model.aheadOverTimeCount() == nil, "dragging: Over time discarded")
        model.countAhead()
        check(!model.aheadFinished, "dragging: never counted ahead")
        try? await Task.sleep(for: .milliseconds(300))
        check(model.aheadCount(of: lens) == nil && model.aheadOverTimeCount() == nil, "dragging: still nothing counted ahead")
        model.setRange(DateRange(first: end.advanced(by: -30), last: end.advanced(by: -6)), final: true)
        check(await waitUntil { model.aheadFinished }, "let go: counted ahead for the new range")
        model.dataChanged()
        check(model.aheadCount(of: lens) == nil && model.aheadOverTimeCount() == nil, "a scan's live refresh: discarded")
        model.isPartial = true
        model.countAhead()
        try? await Task.sleep(for: .milliseconds(300))
        check(model.aheadCount(of: lens) == nil && model.aheadOverTimeCount() == nil, "while results grow: nothing counted ahead")
        model.isPartial = false
        check(await waitUntil { model.aheadFinished }, "results done: counted ahead")
        model.isOnScreen = false
        check(model.aheadCount(of: lens) == nil && model.aheadOverTimeCount() == nil, "off screen: discarded")

        // M29-03: My gear, counted ahead with the screen's other counts, exactly as on demand, so
        // opening the tab counts nothing; refreshed during a scan with no row moving.
        for (sourceId, name) in [(sampleId as Int64?, "sample"), (nil, "all sources")] {
            defaults.removePersistentDomain(forName: suite)
            let model = StatisticsModel(store: library.store, sourceId: sourceId, sourceName: name, selected: cameras, defaults: defaults)
            await model.load()
            check(model.gear.countsStarted == 0, "\(name) gear: a model not on screen counts nothing ahead")
            model.isOnScreen = true
            check(await waitUntil { model.gear.countedAhead }, "\(name) gear: counted ahead")
            var plain = model.filters
            plain.dateRange = nil
            plain.lens = nil
            let statistics = Statistics(store: library.store)
            check(model.gear.uses == (try? statistics.gearUse(filters: plain, today: model.gear.today)), "\(name) gear: counted ahead = on demand")
            check(model.gear.panelCounts == (try? statistics.gearPanelCounts(filters: plain)), "\(name) gear: years and mostly counted ahead = on demand")
            // A range changes nothing My gear counts: nothing is counted again.
            if let end = model.histogram.end {
                let range = DateRange(first: end.advanced(by: -20), last: end)
                model.setRange(range, final: true)
                let counted = await waitUntil { model.countedRange?.first == range.first && model.aheadFinished }
                check(counted, "\(name) gear: a range let go is counted (\(String(describing: model.countedRange)) for \(range), ahead \(model.aheadFinished))")
            }
            let started = model.gear.countsStarted
            model.showsGear = true
            await model.gear.open(filters: model.filters)
            check(model.gear.countsStarted == started && started == 1, "\(name) gear: opening the tab counts nothing (\(model.gear.countsStarted) counts)")
            check(!model.gear.sections.isEmpty && model.gear.takeOut != nil, "\(name) gear: drawn at once")
            model.isOnScreen = false
        }
        await checkGearRefresh(check: check, defaults: defaults, suite: suite)

        // M21-00c: a stored split.lenses of "brand" is ignored, like any split a statistic no longer allows.
        defaults.removePersistentDomain(forName: suite)
        defaults.set("brand", forKey: "split.lenses")
        defaults.set("pie", forKey: "chartStyle.lenses")
        let lenses = Statistic.standard.first { $0.id == "lenses" }!
        let stored = StatisticsModel(store: library.store, sourceId: sampleId, sourceName: "sample", selected: lenses, defaults: defaults)
        await stored.load()
        check(stored.split(for: lenses) == nil && stored.splitSummary(for: lenses) == nil, "Lenses by Brand, stored: no split")
        check(stored.shownStyle(for: lenses) == .pie, "Lenses by Brand, stored: the remembered pie")
        check(stored.shareCard().map { !$0.context.contains("SPLIT BY") } == true, "Lenses by Brand, stored: a plain card")
        return failures
    }

    /// M29-03: a scan adds photos while My gear shows: the numbers and last use are new, ticks are
    /// kept, no row moves and new gear comes at the end; opening the tab again puts it in order.
    /// On a throwaway in-memory store, ticks in the check's own settings.
    private static func checkGearRefresh(check: (Bool, String) -> Void, defaults: UserDefaults, suite: String) async {
        defaults.removePersistentDomain(forName: suite)
        func waitUntil(_ seconds: Double, _ done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                if ContinuousClock.now > end { return false }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return true
        }
        func photos(_ prefix: String, _ count: Int, model: String, date: String) -> [MediaItem] {
            (0..<count).map { index in
                var item = MediaItem(sourceItemId: "\(prefix)-\(index)", kind: .photo)
                item.captureDate = date
                item.makeRaw = "FUJIFILM"
                item.modelRaw = model
                return item
            }
        }
        guard let store = try? MediaStore.inMemory(),
              (try? store.importSource(ScreenRenderer.ListedSource(location: "gear-one",
                  items: photos("a", 30, model: "X-T3", date: "2019-05-01T10:00:00") + photos("b", 20, model: "X-E1", date: "2015-05-01T10:00:00")
                         + photos("c", 10, model: "X100V", date: "2021-05-01T10:00:00")))) != nil else {
            return check(false, "gear refresh: a store")
        }
        let model = StatisticsModel(store: store, sourceId: nil, sourceName: "listed", selected: Statistic.standard[1], defaults: defaults)
        model.isOnScreen = true
        await model.load()
        guard await waitUntil(30, { model.gear.countedAhead }) else { return check(false, "gear refresh: counted ahead") }
        model.showsGear = true
        await model.gear.open(filters: model.filters)
        let xe1 = GearMark(kind: .camera, name: "Fujifilm · X-E1")
        if let row = model.gear.list?.row(xe1) { model.gear.toggle(row) }
        model.gear.show(.cameras)
        let before = model.gear.sections.first?.ids ?? []
        check(before.count == 3, "gear refresh: three cameras (\(before.count))")
        // A scan: the X-E1 used again, more than any other, and a camera new to the source.
        _ = try? store.importSource(ScreenRenderer.ListedSource(location: "gear-two",
            items: photos("d", 40, model: "X-E1", date: "2024-05-01T10:00:00") + photos("e", 50, model: "X-H2", date: "2023-05-01T10:00:00")))
        await model.refreshLive()
        let during = model.gear.sections.first?.ids ?? []
        let xe1Row = model.gear.list?.row(xe1)
        check(Array(during.prefix(before.count)) == before, "gear refresh during a scan: no row moves")
        check(during.count == 4 && model.gear.row(id: during[3])?.name == "Fujifilm · X-H2", "gear refresh during a scan: the new camera at the end")
        check(xe1Row?.photos == 60 && xe1Row?.last == Day(key: "2024-05-01") && xe1Row?.ticked == true,
              "gear refresh during a scan: new numbers and last use, the tick kept")
        // The scan ends: the full reload counts again, still with no row moving.
        await model.load()
        check(await waitUntil(30, { model.gear.countedAhead }), "gear refresh at the scan's end: counted again")
        check(model.gear.sections.first?.ids == during, "gear refresh at the scan's end: no row moves")
        // Opening the tab again, or changing the switch, puts the order right: most photos first.
        await model.gear.open(filters: model.filters)
        model.gear.show(.cameras)
        check(model.gear.sections.first.map { $0.ids.compactMap { model.gear.row(id: $0)?.label } } == ["X-E1", "X-H2", "X-T3", "X100V"],
              "gear refresh: in order again on opening")
        check(OwnedGearMemory(defaults: defaults).load().contains(xe1), "gear refresh: the tick is kept in the settings")
        model.isOnScreen = false
        defaults.removePersistentDomain(forName: suite)
    }
}
#endif
