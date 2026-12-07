#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M28-02: what one tick of a range handle costs with "Smaller items" open, on the large invented
/// store (about 88,000 invented photos), at the minimum window. One tick is the screen's own:
/// `setRange(final: false)`, the re-count it starts, then the window laid out and drawn with the
/// list as the screen draws it (a lazy list, open). `-timeSmallerOpen`, isolated runs only.
@MainActor
enum SmallerItemsTiming {
    static func run(store: MediaStore) async -> String {
        guard (try? LargeInventedSource.addAll(to: store)) != nil else { return "no invented store" }
        var lines: [String] = []
        for id in ["lenses", "cameras"] {
            for wide in [false, true] {
                for run in 1...3 {
                    for open in [true, false] {
                        let line = "\(id) \(open ? "open  " : "closed") \(wide ? "nearly all time" : "two years      ") run \(run): "
                            + (await time(id, open: open, wide: wide, store: store))
                        FileHandle.standardError.write(Data("  \(line)\n".utf8))
                        lines.append(line)
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Twenty ticks moving the first handle one month at a time: over two years ending a year
    /// before the newest photo, or (`wide`) from the first month on, to the newest.
    private static func time(_ id: String, open: Bool, wide: Bool, store: MediaStore) async -> String {
        let suite = "time-smaller-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let statistic = Statistic.standard.first { $0.id == id }!
        let model = StatisticsModel(store: store, sourceId: nil, sourceName: "All sources", selected: statistic, defaults: defaults)
        await model.load()
        model.setSmallerOpen(open, for: statistic)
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
        draw()
        guard let end = model.histogram.end, let first = model.histogram.start else { return "no dated photos" }
        let last = wide ? end : end.advanced(by: -12)
        var times: [Duration] = [], recounts: [Duration] = [], draws: [Duration] = []
        var rows = 0
        for step in 0..<20 {
            let range = DateRange(first: wide ? first.advanced(by: step + 1) : last.advanced(by: -(35 - step)), last: last)
            // Past the throttle's 100 ms, so each tick counts at once.
            try? await Task.sleep(for: .milliseconds(120))
            let start = ContinuousClock.now
            model.setRange(range, final: false)
            // The range as the model keeps it (an end at the track's end is open).
            let kept = model.dateRange
            let limit = ContinuousClock.now + .seconds(5)
            while model.countedRange != kept, ContinuousClock.now < limit { await Task.yield() }
            guard model.countedRange == kept else { return "a tick was not counted in 5 s" }
            let counted = ContinuousClock.now
            draw()
            times.append(ContinuousClock.now - start)
            recounts.append(model.lastRecount ?? .zero)
            draws.append(ContinuousClock.now - counted)
            rows = (model.summary(for: statistic)?.listRows.count ?? 0) + (open ? model.summary(for: statistic)?.smallerRows.count ?? 0 : 0)
        }
        model.setRange(nil, final: true)
        func median(_ list: [Duration]) -> String { ms(list.sorted()[list.count / 2]) }
        return "tick median \(median(times)) (re-count \(median(recounts)), drawn \(median(draws))), slowest \(ms(times.max()!)), \(rows) rows"
    }

    private static func ms(_ duration: Duration) -> String {
        String(format: "%.1f ms", Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000)
    }
}
#endif
