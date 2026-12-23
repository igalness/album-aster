#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M34-01: where the time goes from an input to its new frame, on the large invented store (about
/// 87,000 invented photos, All sources) at 1280 × 820, in an optimized build (`-isolated
/// -timeInteractions`, built with `-O`). The screen is the app's own statistics view in an
/// offscreen window. Each action is timed in four parts:
/// - **model**: the call itself (the click's handler, on the main thread);
/// - **count**: from then until what it asked for is counted and in the model;
/// - **layout**: SwiftUI's update and layout of the window;
/// - **draw**: drawing the window.
/// Before each run the screen is left for a second, so counting ahead has finished, as when a
/// person looks before clicking (three before a split: Cameras' splits are counted ahead one by
/// one). Median of 9 runs, alternating between two states. Animations
/// and cross-fades run after the first new frame; their lengths are listed apart.
@MainActor
enum InteractionTiming {
    struct Parts { var model: Duration; var count: Duration; var layout: Duration; var draw: Duration
        var total: Duration { model + count + layout + draw } }

    static func run(store: MediaStore) async -> String {
        guard (try? LargeInventedSource.addAll(to: store)) != nil else { return "no invented store" }
        let suite = "time-interactions-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic("lenses"), defaults: defaults)
        await model.load()
        // As ContentView does for the screen showing: counting ahead runs.
        model.isOnScreen = true
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: ContentView.defaultSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StatisticsView(model: model)
            .environment(\.accentColors, AccentColors(rgb: AccentChoice.default.rgb)).environment(\.colorScheme, .dark))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        host.display()

        func waitUntil(_ done: () -> Bool) async -> Bool {
            let limit = ContinuousClock.now + .seconds(10)
            while !done(), ContinuousClock.now < limit { await Task.yield() }
            return done()
        }
        /// One timed action: `act` on the main thread, then waiting for `settled`, then layout and draw.
        func time(_ act: () -> Void, wait: Duration = .seconds(1), settled: () -> Bool) async -> Parts? {
            try? await Task.sleep(for: wait)
            host.layoutSubtreeIfNeeded()
            host.display()
            let start = ContinuousClock.now
            act()
            let acted = ContinuousClock.now
            guard await waitUntil(settled) else { return nil }
            let counted = ContinuousClock.now
            host.layoutSubtreeIfNeeded()
            let laidOut = ContinuousClock.now
            host.display()
            let drawn = ContinuousClock.now
            return Parts(model: acted - start, count: counted - acted, layout: laidOut - counted, draw: drawn - laidOut)
        }
        var lines: [String] = []
        /// The probes over one more run's layout: how often each part ran and its time.
        func probed(_ name: String, _ act: () -> Void, settled: () -> Bool) async {
            try? await Task.sleep(for: .seconds(1))
            host.layoutSubtreeIfNeeded()
            act()
            _ = await waitUntil(settled)
            TickProbe.reset()
            TickProbe.on = true
            host.layoutSubtreeIfNeeded()
            TickProbe.on = false
            let parts = Set(TickProbe.times.keys).union(TickProbe.counts.keys).sorted().map { key in
                "\(key) ×\(TickProbe.counts[key] ?? 0)" + (TickProbe.times[key].map { " \(ms($0))" } ?? "")
            }
            let line = "  in the layout of \(name): " + parts.joined(separator: "; ")
            FileHandle.standardError.write(Data("\(line)\n".utf8))
            probes.append(line)
        }
        var probes: [String] = []
        func report(_ name: String, _ runs: [Parts?]) {
            let parts = runs.compactMap { $0 }
            guard parts.count == runs.count, !parts.isEmpty else { return lines.append("\(name): did not settle in 10 s") }
            func median(_ pick: (Parts) -> Duration) -> String { ms(parts.map(pick).sorted()[parts.count / 2]) }
            let line = "| \(name) | \(median(\.total)) | \(median(\.model)) | \(median(\.count)) | \(median(\.layout)) | \(median(\.draw)) |"
            FileHandle.standardError.write(Data("\(line)\n".utf8))
            lines.append(line)
        }
        let runs = 9
        // `-profileLoop split|view|tab|kind`: repeats one action for a profiler, then stops.
        if let index = CommandLine.arguments.firstIndex(of: "-profileLoop"), index + 1 < CommandLine.arguments.count {
            let what = CommandLine.arguments[index + 1]
            model.place = .statistic(statistic("cameras"))
            _ = await waitUntil { model.summary(for: model.selected) != nil }
            FileHandle.standardError.write(Data("profile loop \(what) begins\n".utf8))
            for run in 0..<60 {
                switch what {
                case "split":
                    model.setSplit(run.isMultiple(of: 2) ? Split(id: "lensName")! : nil, for: model.selected)
                    _ = await waitUntil { run.isMultiple(of: 2) == (model.splitSummary(for: model.selected) != nil) }
                case "view":
                    model.place = .statistic(statistic(run.isMultiple(of: 2) ? "focalLengths" : "lenses"))
                    _ = await waitUntil { model.summary(for: model.selected) != nil }
                case "tab":
                    model.open(StripTab.all[run.isMultiple(of: 2) ? 0 : 1])
                    _ = await waitUntil { model.summary(for: model.selected) != nil }
                default:
                    model.setChartStyle(run.isMultiple(of: 2) ? .pie : .bar, for: model.selected)
                }
                host.layoutSubtreeIfNeeded()
                host.display()
                await Task.yield()
            }
            return "profile loop done"
        }

        func result() -> String {
            (["| Action | Whole | Model | Count | Layout | Draw |", "|---|---|---|---|---|---|"] + lines + probes).joined(separator: "\n")
        }
        // A range drag's tick, two years wide, moving by a month; and the release of the drag.
        model.place = .statistic(statistic("lenses"))
        _ = await waitUntil { model.summary(for: model.selected) != nil }
        guard let end = model.histogram.end else { return "no dated photos" }
        // M36-04: a lens's page: opened from a row of the list, back, and a drag's tick on it. The
        // most used lens, and the most used with a camera (a zoom, or a prime).
        func timeLensPages() async {
            model.place = .statistic(statistic("lenses"))
            _ = await waitUntil(shown("lenses"))
            let rows = model.summary(for: model.selected)?.listRows.filter { !$0.isOther }.map(\.key) ?? []
            // M37-05: the most used lens of each kind.
            var kinds: [(name: String, lens: String)] = []
            for (kind, name) in [(LensKind.zoom, "a zoom"), (.prime, "a prime"), (.phone, "a phone's lens")] {
                for lens in rows {
                    await model.openLensAndWait(lens)
                    let found = model.lensPage?.kind == kind
                    model.closeLensPage()
                    if found { kinds.append((name, lens)); break }
                }
            }
            for (name, lens) in kinds {
                var opens: [Parts?] = [], backs: [Parts?] = [], pageTicks: [Parts?] = []
                for _ in 0..<runs {
                    opens.append(await time({ model.openLens(lens) }, settled: { model.lensPage?.lens == lens }))
                    backs.append(await time({ model.closeLensPage() }, settled: { model.lensPage == nil }))
                }
                await model.openLensAndWait(lens)
                for step in 0..<runs {
                    let range = DateRange(first: end.advanced(by: -(35 - step)), last: end.advanced(by: -12))
                    pageTicks.append(await time({ model.setRange(range, final: false) }, settled: { model.lensPage?.range == model.dateRange }))
                }
                model.setRange(nil, final: true)
                _ = await waitUntil { !model.timingLoadRunning && model.lensPage?.range == nil }
                report("a lens's page, opened (\(name))", opens)
                report("a lens's page, Back (\(name))", backs)
                report("a lens's page, one tick of a range drag (\(name))", pageTicks)
                model.closeLensPage()
            }
            guard let lens = rows.first(where: { !CleanUp.isDeviceLens($0) }) else { return }
            await probed("a lens's page, opened", { model.openLens(lens) }, settled: { model.lensPage != nil })
            let range = DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12))
            await probed("a tick on a lens's page", { model.setRange(range, final: false) }, settled: { model.lensPage?.range == model.dateRange })
            await probed("a lens's page, Back", { model.closeLensPage() }, settled: { model.lensPage == nil })
            model.setRange(nil, final: true)
            _ = await waitUntil { !model.timingLoadRunning }
        }
        // `-timeOnly page`: a lens's page alone.
        if UserDefaults.standard.string(forKey: "timeOnly") == "page" {
            await timeLensPages()
            return result()
        }
        var ticks: [Parts?] = [], releases: [Parts?] = []
        for step in 0..<runs {
            let range = DateRange(first: end.advanced(by: -(35 - step)), last: end.advanced(by: -12))
            ticks.append(await time({ model.setRange(range, final: false) }, settled: { model.countedRange == model.dateRange }))
            releases.append(await time({ model.setRange(range, final: true) }, settled: { !model.timingLoadRunning && model.countedRange == model.dateRange }))
        }
        report("range drag, one tick (Lenses, two years)", ticks)
        report("range drag, the release", releases)
        model.setRange(nil, final: true)
        _ = await waitUntil { !model.timingLoadRunning }

        // Between two views of tab 04, and between two tabs.
        func place(_ id: String) -> () -> Void { { model.place = .statistic(statistic(id)) } }
        func shown(_ id: String) -> () -> Bool { { model.selected.id == id && model.summary(for: model.selected) != nil } }
        var views: [Parts?] = []
        for run in 0..<runs {
            let id = run.isMultiple(of: 2) ? "focalLengths" : "lenses"
            views.append(await time(place(id), settled: shown(id)))
        }
        report("view of tab 04 (Lenses ↔ Focal lengths)", views)
        await probed("a view of tab 04", place("focalLengths"), settled: shown("focalLengths"))
        await probed("a view of tab 04", place("lenses"), settled: shown("lenses"))
        var tabs: [Parts?] = []
        for run in 0..<runs {
            let tab = run.isMultiple(of: 2) ? StripTab.all[1] : StripTab.all[0]
            tabs.append(await time({ model.open(tab) }, settled: shown(tab.places[0].id)))
        }
        report("tab (Brands ↔ Cameras)", tabs)

        // The chart kind, on Cameras: Bars and Pie.
        var kinds: [Parts?] = []
        for run in 0..<runs {
            let style: ChartStyle = run.isMultiple(of: 2) ? .pie : .bar
            kinds.append(await time({ model.setChartStyle(style, for: model.selected) }, settled: { true }))
        }
        report("chart kind (Cameras, Bars ↔ Pie)", kinds)
        model.setChartStyle(.bar, for: model.selected)

        // Choosing a split: Cameras by Lens, from none.
        let split = Split(id: "lensName")!
        var splits: [Parts?] = []
        for _ in 0..<runs {
            // Long enough for counting ahead to have counted Cameras' Over time and five splits.
            splits.append(await time({ model.setSplit(split, for: model.selected) }, wait: .seconds(3), settled: { model.splitSummary(for: model.selected) != nil }))
            model.setSplit(nil, for: model.selected)
        }
        report("split (Cameras by Lens)", splits)
        await probed("a split", { model.setSplit(split, for: model.selected) }, settled: { model.splitSummary(for: model.selected) != nil })
        model.setSplit(nil, for: model.selected)

        await timeLensPages()

        // Opening My gear, from Cameras.
        var gear: [Parts?] = []
        for _ in 0..<runs {
            gear.append(await time({ model.place = .gear }, settled: { model.gear.list != nil && !model.gear.timingCounting }))
            model.place = .statistic(statistic("cameras"))
            _ = await waitUntil(shown("cameras"))
        }
        report("My gear, opened", gear)
        return result()
    }

    nonisolated static func ms(_ duration: Duration) -> String {
        String(format: "%.0f ms", Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000)
    }
}
#endif
