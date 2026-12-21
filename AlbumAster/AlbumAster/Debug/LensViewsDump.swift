#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M32-02: the proof that moving Lenses, Focal ranges and Focal lengths under one place on the
/// strip changed none of their numbers. `-isolated -dumpLensViews` writes, for the sample library
/// and the test fixture (in-memory stores only), for each of the three statistics and every chart
/// kind it has, every split it allows and none, four date ranges and, on Focal lengths, all lenses
/// and three picked lenses: every number the screen and the share card show (the counts, the
/// list's rows, the opened Smaller items, the split's segments and "mostly" lines, the Over time
/// grid, the card's text) and the share card's PNG. The same file, built at `v1.4.0-build12`
/// (with its own name for reloading the picked lens), writes the same names; the two outputs are
/// compared byte for byte. Each file goes to standard output as "ASTER-DUMP <name> <base64>".
@MainActor
enum LensViewsDump {
    /// The statistics dumped: `-dumpStatistics a,b,c` (M33-00c), else the three of M32.
    static var statistics: [String] {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "-dumpStatistics"), index + 1 < arguments.count {
            return arguments[index + 1].split(separator: ",").map(String.init)
        }
        return ["lenses", "focalRanges", "focalLengths"]
    }
    /// `-dumpSampleOnly`: the sample library alone.
    static let sampleOnly = CommandLine.arguments.contains("-dumpSampleOnly")
    /// `-dumpFixtureOnly`: the test fixture alone (M33-01: a rescan changes no number).
    static let fixtureOnly = CommandLine.arguments.contains("-dumpFixtureOnly")

    static func run() async {
        let accent = AccentColors(rgb: AccentChoice.default.rgb)
        var sources: [(name: String, store: MediaStore, id: Int64)] = []
        if !fixtureOnly, let store = try? MediaStore.inMemory(), let id = try? store.importSource(SampleSource()).sourceId {
            sources.append(("sample", store, id))
        }
        let temp = FileManager.default.temporaryDirectory.appending(path: "lens-views-dump-\(UUID().uuidString)", directoryHint: .isDirectory)
        if !sampleOnly, let library = try? FixtureLightroom.write(into: temp), let store = try? MediaStore.inMemory(),
           let id = try? store.importSource(LightroomSource(library: library, workingDirectory: temp)).sourceId {
            sources.append(("fixture", store, id))
        }
        try? FileManager.default.removeItem(at: temp)
        var made = 0
        func fresh() -> UserDefaults {
            made += 1
            let suite = "lens-views-dump-\(made)"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            return defaults
        }
        var cases = 0
        for source in sources {
            let probe = StatisticsModel(store: source.store, sourceId: source.id, sourceName: "Dump", defaults: fresh())
            await probe.load()
            guard let start = probe.histogram.counts.keys.min(), let end = probe.histogram.end else { continue }
            // All time; two and a half years ending a year before the newest photo; an open start;
            // a year and a half (by month on Years, and on Over time's columns).
            let ranges: [(String, DateRange?)] = [
                ("all-time", nil),
                ("long", DateRange(first: end.advanced(by: -41), last: end.advanced(by: -12))),
                ("open-start", DateRange(first: nil, last: end.advanced(by: -24))),
                ("short", DateRange(first: max(start, end.advanced(by: -17)), last: end)),
            ]
            let lenses: [String?] = [nil] + probe.lenses.prefix(3).map(\.key)
            for id in statistics {
                let statistic = Statistic.standard.first { $0.id == id }!
                for kind in statistic.charts {
                    for split in [nil] + statistic.splits {
                        for (rangeName, range) in ranges {
                            for (lensIndex, lens) in (id == "focalLengths" ? lenses : [nil]).enumerated() {
                                let defaults = fresh()
                                defaults.set(kind.rawValue, forKey: "chartStyle.\(id)")
                                if let split { defaults.set(split.id, forKey: "split.\(id)") }
                                let model = StatisticsModel(store: source.store, sourceId: source.id, sourceName: "Dump",
                                                            isSample: source.name == "sample", selected: statistic, defaults: defaults)
                                await model.load()
                                await model.applyRange(range)
                                if let lens {
                                    model.lens = lens
                                    await model.loadLensStatistics()
                                }
                                await model.countSplitIfNeeded()
                                await model.countOverTimeIfNeeded()
                                let name = "\(source.name)/\(id)-\(kind.rawValue)-\(split?.id ?? "none")-\(rangeName)-lens\(lensIndex)"
                                emit(name + ".txt", Data(describe(model).utf8))
                                if let png = ShareCardView(model: model, accent: accent)?.png(accent: accent) { emit(name + ".png", png) }
                                cases += 1
                            }
                        }
                    }
                }
            }
        }
        FileHandle.standardError.write(Data("dumpLensViews: \(cases) cases from \(sources.map(\.name))\n".utf8))
    }

    private static func emit(_ name: String, _ data: Data) {
        FileHandle.standardOutput.write(Data("ASTER-DUMP \(name) \(data.base64EncodedString())\n".utf8))
    }

    /// Every number the screen and the card show, in words that are the same in both builds:
    /// no type is described whole that carries a `Statistic` or a `Dimension`.
    private static func describe(_ model: StatisticsModel) -> String {
        let statistic = model.selected
        var lines = ["statistic \(statistic.id), headline \(model.shown(statistic).headline)",
                     "chosen \(model.chartStyle(for: statistic)), shown \(model.shownStyle(for: statistic)), drawn \(model.drawnStyle(for: statistic))",
                     "split \(model.split(for: statistic)?.id ?? "none"), lens \(model.lens ?? "all lenses")",
                     "photos \(model.photoCount), in range \(model.rangeCount), range \(String(describing: model.countedRange))"]
        guard let summary = model.summary(for: statistic) else { return (lines + ["no summary"]).joined(separator: "\n") }
        lines += ["total \(summary.total), unknown \(summary.unknown)",
                  "chart rows \(summary.chartRows)",
                  "list rows \(summary.listRows)",
                  "card list rows \(summary.cardListRows)",
                  "smaller rows \(summary.smallerRows), count \(summary.smallerCount), beyond \(String(describing: summary.smallerBeyond))"]
        if let split = model.splitSummary(for: statistic) {
            lines.append("split rule \(split.rule), series \(split.series)")
            for key in split.segments.keys.sorted() { lines.append("segments \(key): \(split.segments[key]!)") }
            for key in split.mostly.keys.sorted() { lines.append("mostly \(key): \(split.mostly[key]!)") }
        }
        if let grid = model.overTimeSummary(for: statistic) {
            lines += ["over time columns \(grid.columns)", "over time by month \(grid.byMonth), largest \(String(describing: grid.largest)), "
                      + "smallest \(String(describing: grid.smallest)), undated \(grid.undated)"]
            for row in grid.rows { lines.append("over time row \(row)") }
        }
        lines.append("card \(String(describing: model.shareCard()))")
        return lines.joined(separator: "\n")
    }
}
#endif
