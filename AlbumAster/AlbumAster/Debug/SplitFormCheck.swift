#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M37-07: the forms chosen by arithmetic (`-isolated -checkSplitForms`): for every split of every
/// statistic of the sample, the large invented store and the crowded invented lenses, in memory,
/// the legend's form equals the one laying every form out gives, at widths from narrower than the
/// panel ever is to wider, on the screen and on the card; and the width reckoned for each form of
/// each row's "mostly" line is the width SwiftUI lays it out at. Returns the failures.
@MainActor
enum SplitFormCheck {
    static func run() async -> [String] {
        var failures: [String] = []
        func check(_ wrong: [String], of count: Int, _ what: String) {
            FileHandle.standardError.write(Data("  \(wrong.isEmpty && count > 0 ? "ok  " : "FAIL") \(what) (\(count)) \(wrong.prefix(5))\n".utf8))
            if !wrong.isEmpty || count == 0 { failures.append(what) }
        }
        guard let sample = try? MediaStore.inMemory(), let id = try? sample.importSource(SampleSource()).sourceId,
              let large = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: large)) != nil,
              let crowded = try? MediaStore.inMemory(), (try? crowded.importSource(CrowdedLenses())) != nil else { return ["the invented stores"] }
        for (shelf, store, source) in [("sample", sample, id as Int64?), ("large", large, nil), ("crowded", crowded, nil)] {
            let make = ScreenRenderer.storeModels("check-forms-\(shelf)", store, sourceId: source, sourceName: shelf, isSample: source != nil)
            var legends = 0, wrongLegends: [String] = [], used: Set<SplitLegend.Variant> = []
            var lines: Set<String> = [], wrongLines: [String] = []
            for statistic in Statistic.standard {
                let splits = statistic.splits
                guard !splits.isEmpty else { continue }
                let model = await make(statistic.id, nil, .bar)
                for split in splits {
                    await model.applySplit(split, for: model.selected)
                    guard let made = model.splitSummary(for: model.selected), let summary = model.summary(for: model.selected) else { continue }
                    for onCard in [false, true] {
                        let legend = SplitLegend(split: made, colors: [:], onCard: onCard)
                        for width in stride(from: 380.0, through: 1100, by: 48.25) {
                            let space = CGSize(width: width, height: legend.mostHeight), form = legend.form(in: space), measured = legend.measuredForm(in: space)
                            legends += 1
                            used.insert(form)
                            if form != measured { wrongLegends.append("\(statistic.id) by \(split.id) at \(width): \(form), laid out \(measured)") }
                        }
                    }
                    for row in summary.listRows + summary.smallerRows.prefix(20) {
                        guard let text = ListRow.SplitLine(row: row, split: made, colors: [:]).text,
                              lines.insert("\(text.lead ?? "")|\(text.name)|\(text.numbers)").inserted else { continue }
                        let reckoned = ListRow.MostlyLine.widths(text)
                        let laidOut = (text.lead.map { ["\($0) \(text.name)"] } ?? []) + [text.name]
                        let sizes = laidOut.map { words in
                            NSHostingController(rootView: HStack(spacing: 4) {
                                Text(words).lineLimit(1).fixedSize()
                                if !text.numbers.isEmpty { Text(text.numbers).lineLimit(1).fixedSize() }
                            }.labelText(11, weight: .regular, tracking: 0.08)).sizeThatFits(in: CGSize(width: 9_999, height: 999))
                        }
                        if sizes.map(\.width) != reckoned || sizes.contains(where: { $0.height != ListRow.MostlyLine.type.height }) {
                            wrongLines.append("\(text): \(reckoned), laid out \(sizes)")
                        }
                    }
                }
            }
            check(wrongLegends, of: legends, "\(shelf): the legend's form by arithmetic is the one laying them out gives, \(used.count) forms in use")
            check(wrongLines, of: lines.count, "\(shelf): each \"mostly\" line is as wide and as tall as reckoned")
        }
        return failures
    }
}
#endif
