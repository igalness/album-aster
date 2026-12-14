#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M29-05: My gear's speed on the large invented store (about 88,000 invented photos), All
/// sources, at the minimum window, the screen in a real window: opening the tab once counted
/// ahead, a tick, a change of view and Another, each from the change to the window laid out and
/// drawn. Three runs. Ticks go only to each run's own settings. `-timeGear`, isolated runs only.
@MainActor
enum GearTiming {
    static func run(store: MediaStore) async -> String {
        guard (try? LargeInventedSource.addAll(to: store)) != nil else { return "no invented store" }
        var lines: [String] = []
        for run in 1...3 {
            let line = "run \(run): " + (await time(store: store))
            FileHandle.standardError.write(Data("  \(line)\n".utf8))
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static func time(store: MediaStore) async -> String {
        let suite = "time-gear-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: Statistic.standard[1], defaults: defaults)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: ContentView.minimumSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StatisticsView(model: model)
            .environment(\.accentColors, AccentColors(rgb: AccentChoice.default.rgb)).environment(\.colorScheme, .dark))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func draw() {
            host.layoutSubtreeIfNeeded()
            host.display()
        }
        func until(_ done: () -> Bool) async -> Bool {
            let limit = ContinuousClock.now + .seconds(30)
            while !done() {
                if ContinuousClock.now > limit { return false }
                await Task.yield()
            }
            return true
        }
        let loadStart = ContinuousClock.now
        model.isOnScreen = true
        // As the screen loads: once, the screen's own load and the tab's waiting for the same one.
        await model.loadIfNeeded()
        draw()
        let loaded = ContinuousClock.now
        guard await until({ model.gear.countedAhead }) else { return "not counted ahead in 30 s" }
        let ahead = ContinuousClock.now - loaded
        try? await Task.sleep(for: .milliseconds(300))

        // Opening the tab: to the list and panel drawn.
        var start = ContinuousClock.now
        TickProbe.reset()
        TickProbe.on = true
        model.showsGear = true
        draw()
        let firstDraw = ContinuousClock.now - start
        let probesFirst = TickProbe.counts
        TickProbe.reset()
        guard await until({ !model.gear.sections.isEmpty }) else { return "My gear did not open" }
        let arranged = ContinuousClock.now - start
        draw()
        TickProbe.on = false
        let open = ContinuousClock.now - start
        FileHandle.standardError.write(Data("    open: first draw \(ms(firstDraw)) \(probesFirst.sorted { $0.key < $1.key }), arranged at \(ms(arranged)), drawn at \(ms(open)) \(TickProbe.counts.sorted { $0.key < $1.key })\n".utf8))
        let counts = model.gear.countsStarted

        // Ticks: the first rows of Cameras, one at a time, then untick them.
        var ticks: [Duration] = []
        let ids = model.gear.sections.first?.ids.prefix(6) ?? []
        for pass in 0..<2 {
            for id in ids {
                guard let row = model.gear.row(id: id) else { continue }
                start = ContinuousClock.now
                model.gear.toggle(row)
                draw()
                ticks.append(ContinuousClock.now - start)
                if pass == 0 { try? await Task.sleep(for: .milliseconds(20)) }
            }
            if pass == 0 {
                // Another, with six ticked: ten steps.
                var anothers: [Duration] = []
                for _ in 0..<10 {
                    start = ContinuousClock.now
                    model.gear.another()
                    draw()
                    anothers.append(ContinuousClock.now - start)
                }
                // Changes of view: Mine, Lenses, Cameras, round twice.
                var views: [Duration] = []
                for view in [GearModel.ListView.mine, .lenses, .cameras, .mine, .lenses, .cameras] {
                    start = ContinuousClock.now
                    model.gear.show(view)
                    draw()
                    views.append(ContinuousClock.now - start)
                }
                results = (anothers, views)
            }
        }
        model.isOnScreen = false
        func median(_ list: [Duration]) -> String { list.isEmpty ? "-" : ms(list.sorted()[list.count / 2]) }
        func slowest(_ list: [Duration]) -> String { list.max().map(ms) ?? "-" }
        return "load \(ms(loaded - loadStart)), gear counted ahead \(ms(ahead)) after it; open \(ms(open)) (gear counts \(counts)); "
            + "tick median \(median(ticks)) (slowest \(slowest(ticks)), \(ticks.count)); "
            + "view median \(median(results.views)) (slowest \(slowest(results.views))); "
            + "Another median \(median(results.anothers)) (slowest \(slowest(results.anothers)))"
    }

    private static var results: (anothers: [Duration], views: [Duration]) = ([], [])

    private static func ms(_ duration: Duration) -> String {
        String(format: "%.1f ms", Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000)
    }
}
#endif
