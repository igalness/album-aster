import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M19-03: split by a second dimension. The split is counted in the core from
/// the same `FilterSet`, and lines up with the bars the chart already draws.
private func month(_ key: String) -> Month { Month(key: key)! }

/// What the statistics screen draws for `statistic` with `filters`, counted as it
/// counts it (Years by month for a short range), in bars, with the split summary.
private struct Drawn {
    let shown: Statistic
    let dimension: AsterCore.Dimension
    let summary: StatisticSummary
    let split: SplitSummary
}

private func drawn(_ statistic: Statistic, by split: Split, store: MediaStore, filters: FilterSet) throws -> Drawn {
    let statistics = Statistics(store: store)
    let histogram = try statistics.monthHistogram(filters: filters)
    let byMonth = statistic.fillsYearGaps && (filters.dateRange?.showsMonths(in: histogram) ?? false)
    let dimension = byMonth ? Dimension.month : statistic.dimension(lens: nil)
    let shown = byMonth ? statistic.byMonth() : statistic
    var timeAxis: TimeAxis?
    if statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start {
        timeAxis = TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }
    let counted = byMonth ? shown : shown.withDimension(dimension)
    let groups = try statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters)
    let summary = StatisticSummary(groups: groups, statistic: counted, chart: .bar, timeAxis: timeAxis)
    let counts = try statistics.splitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
    let order = try statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: filters)
    return Drawn(shown: shown, dimension: dimension, summary: summary,
                 split: SplitSummary(statistic: counted, summary: summary, counts: counts, order: order, split: split))
}

/// Photos with a value for `statistic` (and inside its inclusion) and the split value `value`
/// (`nil`: none), counted with SQL written here, not with the split query.
private func directCount(_ statistic: Statistic, split: Split, value: String?, store: MediaStore, filters: FilterSet) throws -> Int {
    var conditions = ["m.media_kind = 'photo'", "(\(statistic.dimension.keyExpression)) IS NOT NULL"]
    var arguments: [any DatabaseValueConvertible] = []
    if let ids = filters.sourceIds {
        conditions.append("m.source_id IN (\(ids.map { _ in "?" }.joined(separator: ",")))")
        arguments += ids.sorted().map { $0 as any DatabaseValueConvertible }
    }
    if let inclusion = statistic.dimension.inclusion { conditions.append("(\(inclusion))") }
    if let range = filters.dateRange {
        conditions.append("m.capture_month >= ? AND m.capture_month <= ?")
        arguments += [range.first?.key ?? "1975-01", range.last?.key ?? "9999-12"]
    }
    if let value {
        conditions.append("(\(split.dimension.keyExpression)) = ?")
        arguments.append(value)
    } else {
        conditions.append("(\(split.dimension.keyExpression)) IS NULL")
    }
    let sql = "SELECT COUNT(*) FROM media_item m WHERE " + conditions.joined(separator: " AND ")
    return try store.writer.read { db in try Int.fetchOne(db, sql: sql, arguments: StatementArguments(arguments)) ?? 0 }
}

/// SQLite's text order: by bytes.
private func byteOrder(_ a: String, _ b: String) -> Bool { Array(a.utf8).lexicographicallyPrecedes(b.utf8) }

/// Photos per (statistic value, split value) with SQL written here, not with the split
/// query: photos with a value for the statistic, inside its inclusion, under `filters`.
private func directCounts(_ statistic: Statistic, split: Split, store: MediaStore,
                          filters: FilterSet) throws -> [Cell: Int] {
    var conditions = ["m.media_kind = 'photo'", "(\(statistic.dimension.keyExpression)) IS NOT NULL"]
    var arguments: [any DatabaseValueConvertible] = []
    if let ids = filters.sourceIds {
        conditions.append("m.source_id IN (\(ids.map { _ in "?" }.joined(separator: ",")))")
        arguments += ids.sorted().map { $0 as any DatabaseValueConvertible }
    }
    if let inclusion = statistic.dimension.inclusion { conditions.append("(\(inclusion))") }
    if let range = filters.dateRange {
        conditions.append("m.capture_month >= ? AND m.capture_month <= ?")
        arguments += [range.first?.key ?? "1975-01", range.last?.key ?? "9999-12"]
    }
    let sql = """
        SELECT \(statistic.dimension.keyExpression) AS bar, \(split.dimension.keyExpression) AS value, COUNT(*) AS n
        FROM media_item m WHERE \(conditions.joined(separator: " AND ")) GROUP BY 1, 2
        """
    return try store.writer.read { db in
        var cells: [Cell: Int] = [:]
        for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
            cells[Cell(bar: row["bar"], split: row["value"]), default: 0] += row["n"] as Int
        }
        return cells
    }
}

private struct Cell: Hashable {
    let bar: String
    let split: String?
}

@Suite struct SplitTableTests {
    @Test func theTableIsTheSpecs() {
        let table = Dictionary(uniqueKeysWithValues: Statistic.standard.map { ($0.id, $0.splits.map(\.name)) })
        // M25-04: Focal range last on six statistics; not on Focal ranges nor Focal lengths.
        #expect(table == [
            "brands": ["Camera", "Lens", "Country", "Focal range"],
            // M36-02: Stops down on Cameras too.
            "cameras": ["Lens", "Country", "Focal range", "Stops down"],
            "phoneCameras": ["Brand", "Camera", "Lens", "Country", "Focal range"],
            "lenses": ["Camera", "Country", "Focal range", "Stops down"],
            "focalRanges": ["Brand", "Camera", "Lens", "Country"],
            "focalLengths": [],
            "apertures": [],
            "stopsDown": [],
            "years": ["Brand", "Camera", "Lens", "Country", "Focal range", "Stops down"],
            "countries": ["Brand", "Camera", "Lens", "Focal range"],
        ])
    }

    /// M20-00b: the pair decides which values get a colour, as data beside the table.
    @Test func theRuleOfEachPairIsTheSpecs() {
        var eachBarsOwn: [String] = []
        for statistic in Statistic.standard {
            for split in statistic.splits where statistic.splitRule(split) == .eachBarsOwn {
                eachBarsOwn.append("\(statistic.id) by \(split.name)")
            }
        }
        // M21-00c: Lenses by Camera takes each bar's own too.
        #expect(eachBarsOwn == ["brands by Camera", "brands by Lens", "cameras by Lens", "phoneCameras by Lens", "lenses by Camera"])
        // M25-04: the third rule, ordered, is Focal range's on every statistic it splits.
        var ordered: [String] = []
        for statistic in Statistic.standard + Statistic.standard.filter(\.fillsYearGaps).map({ $0.byMonth() }) {
            for split in statistic.splits where statistic.splitRule(split) == .ordered { ordered.append("\(statistic.id) by \(split.name)") }
            // M33-04: and Stops down's, on Lenses and Years; M36-02: and Cameras.
            #expect(statistic.splits.allSatisfy { Split.ordered.contains($0.id) == (statistic.splitRule($0) == .ordered) }, "\(statistic.id)")
        }
        #expect(ordered.filter { $0.hasSuffix(" by Focal range") }.count == 7, "\(ordered)")
        #expect(ordered.filter { $0.hasSuffix(" by Stops down") } == ["cameras by Stops down", "lenses by Stops down", "years by Stops down", "years by Stops down"], "\(ordered)")
        let years = Statistic.standard.first { $0.id == "years" }!
        #expect(years.splits.filter { !Split.ordered.contains($0.id) }.allSatisfy { years.byMonth().splitRule($0) == .sharedSeries })
    }

    /// M20-05: the note when no photo in the chart has a value for the split, in its words.
    @Test func eachSplitSaysWhenNothingHasIt() {
        #expect(Split.all.map(\.noneHave) == ["None of these photos has a camera brand", "None of these photos has a camera model",
                                               "None of these photos has a lens name", "None of these photos has a country",
                                               "None of these photos has a focal length",
                                               "None of these photos has an aperture and a known maximum for its lens"])
    }

    @Test func noStatisticIsSplitByItsOwnDimension() {
        for statistic in Statistic.standard {
            #expect(!statistic.splits.contains { $0.dimension.id == statistic.dimension.id }, "\(statistic.id)")
        }
        // Years by month shares Years' splits.
        let years = Statistic.standard.first { $0.id == "years" }!
        #expect(years.byMonth().splits == years.splits)
    }

    @Test func theFourSplitDimensionsAreData() {
        #expect(Split.all.map(\.dimension.id) == ["brand", "camera", "lensName", "country", "focalRange", "stopsDownSplit"])
        let focal = Split.all[4]
        #expect(focal.name == "Focal range" && focal.unknownLabel == "Unknown focal range")
        #expect(focal.label(for: "24-34") == "24–34 mm" && focal.label(for: "<18") == "Under 18 mm" && focal.label(for: "400+") == "400 mm and over")
        let lens = Split.all[2]
        #expect(lens.name == "Lens" && lens.otherLabel == "Other lenses" && lens.unknownLabel == "Unknown lens")
        #expect(Split.all[3].otherLabel == "Other countries" && Split.all[3].unknownLabel == "Unknown country")
        #expect(Split.all[1].label(for: "Fujifilm · X-T3") == "X-T3")
        #expect(Split.all[2].label(for: "iPhone 13 · main") == "iPhone 13 · main")
        #expect(Split(id: "lensName") == lens && Split(id: "focalLength") == nil)
    }

    /// M21-00a: a phone lens on its own camera's row drops the camera's name, so the
    /// word that matters is the one that shows: "MOSTLY MAIN · 55%". Anywhere the row is
    /// not that camera, the full name stays.
    @Test func aPhoneLensOnItsOwnCamerasRowDropsTheCamerasName() {
        let lens = Split(id: "lensName")!
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        #expect(lens.label(for: "iPhone 13 · main", onRow: "Apple · iPhone 13", of: cameras) == "Main")
        #expect(lens.label(for: "iPhone 13 · ultra wide", onRow: "Apple · iPhone 13", of: cameras) == "Ultra wide")
        #expect(lens.label(for: "iPhone 13 · front", onRow: "Apple · iPhone 13", of: cameras) == "Front")
        #expect(lens.label(for: "iPhone 15 Pro · telephoto", onRow: "Apple · iPhone 15 Pro", of: cameras) == "Telephoto")
        #expect(lens.label(for: "iPad Pro (11-inch) · main", onRow: "Apple · iPad Pro (11-inch)", of: cameras) == "Main")
        // Another camera's lens, a lens on a row that is not a camera, a camera lens: the full name.
        #expect(lens.label(for: "iPhone 13 Pro · main", onRow: "Apple · iPhone 13", of: cameras) == "iPhone 13 Pro · main")
        #expect(lens.label(for: "iPhone 13 · main", onRow: SummaryRow.otherKey, of: cameras) == "iPhone 13 · main")
        #expect(lens.label(for: "XF23mmF2 R WR", onRow: "Fujifilm · X-T3", of: cameras) == "XF23mmF2 R WR")
        for id in ["years", "countries", "brands", "phoneCameras", "focalRanges"] {
            let statistic = Statistic.standard.first { $0.id == id }!
            #expect(lens.label(for: "iPhone 13 · main", onRow: "Apple · iPhone 13", of: statistic) == "iPhone 13 · main", "\(id)")
        }
        // Lenses by Camera: the segment is a camera, never shortened.
        let lenses = Statistic.standard.first { $0.id == "lenses" }!
        #expect(Split(id: "camera")!.label(for: "Apple · iPhone 13", onRow: "iPhone 13 · main", of: lenses) == "iPhone 13")
        // A name that only looks like a phone lens.
        #expect(lens.label(for: "iPhone 13 · macro adapter", onRow: "Apple · iPhone 13", of: cameras) == "iPhone 13 · macro adapter")
    }

    /// M21-00c: Lenses is not split by Brand (a lens has one brand, as a camera does), and a
    /// remembered "brand" for it is not a split it allows.
    @Test func lensesIsNotSplitByBrand() {
        let lenses = Statistic.standard.first { $0.id == "lenses" }!
        #expect(!lenses.splits.contains { $0.id == "brand" })
        #expect(lenses.splits.first { $0.id == "brand" } == nil)
    }
}

@Suite struct SplitSummaryTests {
    let store: MediaStore
    let sources: [(name: String, id: Int64)]

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        sources = [("fixture", fixture), ("sample", sample)]
    }

    /// All time, a long range, and one short enough for Years by month.
    static let ranges: [DateRange?] = [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                                       DateRange(first: month("2022-01"), last: month("2023-06"))]

    /// Every allowed pair on both sources, with each range.
    private func everyPair(_ body: (String, Statistic, Split, FilterSet, Drawn) throws -> Void) throws {
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for statistic in Statistic.standard {
                    for split in statistic.splits {
                        let what = "\(source.name) \(statistic.id) by \(split.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                        try body(what, statistic, split, filters, try drawn(statistic, by: split, store: store, filters: filters))
                    }
                }
            }
        }
    }

    @Test func segmentsAddUpToTheBar() throws {
        var pairs = 0
        try everyPair { what, _, _, _, drawn in
            pairs += 1
            for row in drawn.summary.chartRows {
                let segments = drawn.split.segments(for: row)
                #expect(segments.reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                // Every bar has every series, in the legend's order.
                #expect(segments.map(\.series) == drawn.split.series.map(\.id), "\(what): \(row.label)")
            }
        }
        // 2 sources × 3 ranges × the table's 28 allowed pairs (M21-00c: Lenses by Brand is gone;
        // M25-04: six by Focal range).
        // M33-04: two more, Lenses and Years by Stops down; M36-02: Cameras too.
        #expect(pairs == 186)
    }

    @Test func namedSeriesEqualADirectCount() throws {
        try everyPair { what, statistic, split, filters, drawn in
            for series in drawn.split.series {
                let inChart = drawn.summary.chartRows.reduce(0) { total, row in
                    total + (drawn.split.segments(for: row).first { $0.series == series.id }?.value ?? 0)
                }
                #expect(inChart == series.total, "\(what): \(series.label)")
                switch series.kind {
                case .named where statistic.splitRule(split) == .sharedSeries, .ordered:
                    let direct = try directCount(statistic, split: split, value: series.id, store: store, filters: filters)
                    #expect(series.total == direct, "\(what): \(series.label) \(series.total) against \(direct)")
                case .unknown:
                    let direct = try directCount(statistic, split: split, value: nil, store: store, filters: filters)
                    #expect(series.total == direct, "\(what): unknown \(series.total) against \(direct)")
                case .named, .other:
                    break
                }
            }
        }
    }

    @Test func everyPhotoIsCountedOnce() throws {
        try everyPair { what, _, _, _, drawn in
            let all = drawn.split.series.reduce(0) { $0 + $1.total }
            #expect(all == drawn.summary.total, "\(what): \(all) in the series, \(drawn.summary.total) in the chart")
            let segments = drawn.summary.chartRows.flatMap { drawn.split.segments(for: $0) }.reduce(0) { $0 + $1.value }
            #expect(segments == drawn.summary.total, "\(what)")
        }
    }

    /// M20-00c: shared series follow the committed range. With a range, the named
    /// four are the four largest values in that range, by a direct count.
    @Test func sharedSeriesAreTheLargestInTheRange() throws {
        try everyPair { what, statistic, split, filters, drawn in
            guard statistic.splitRule(split) == .sharedSeries else { return }
            let direct = try directCounts(statistic, split: split, store: store, filters: filters)
            var byValue: [String: Int] = [:]
            for (cell, value) in direct { if let key = cell.split { byValue[key, default: 0] += value } }
            let largest = byValue.sorted { $0.value != $1.value ? $0.value > $1.value : byteOrder($0.key, $1.key) }
                .prefix(SplitSummary.namedLimit).map(\.key)
            let named = drawn.split.series.filter { if case .named = $0.kind { true } else { false } }.map(\.id)
            #expect(named == largest, "\(what): \(named) against \(largest)")
            // After a commit the legend never lists a value with no photos.
            #expect(drawn.split.series.allSatisfy { $0.total > 0 }, "\(what)")
        }
    }

    /// M20-07: since the series order honours the range it counts the same photos as the
    /// split query, so it can be added up from the split counts: one query, not two.
    @Test func theSeriesOrderCanBeHadFromTheSplitCounts() throws {
        try everyPair { what, statistic, split, filters, drawn in
            let statistics = Statistics(store: store)
            let counts = try statistics.splitCounts(drawn.dimension, by: split.dimension, measure: statistic.measure, filters: filters)
            let order = try statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: filters)
            #expect(SeriesOrder(counts: counts) == order, "\(what)")
        }
    }

    /// M20-00c: between the ticks of a drag the order is kept. Recounting a newer range
    /// with the order of an older one never changes the named set, and lists a named
    /// value with no photos left (dimmed) rather than dropping it.
    @Test func aKeptOrderNeverChangesTheNamedSet() throws {
        let statistics = Statistics(store: store)
        for source in sources {
            for statistic in Statistic.standard {
                for split in statistic.splits where statistic.splitRule(split) == .sharedSeries {
                    for (from, to) in [(Self.ranges[0], Self.ranges[1]), (Self.ranges[1], Self.ranges[2]), (Self.ranges[2], Self.ranges[0])] {
                        let what = "\(source.name) \(statistic.id) by \(split.id)"
                        let old = FilterSet(sourceIds: [source.id], dateRange: from)
                        let now = FilterSet(sourceIds: [source.id], dateRange: to)
                        let order = try statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: old)
                        let fresh = try drawn(statistic, by: split, store: store, filters: now)
                        let counts = try statistics.splitCounts(fresh.dimension, by: split.dimension, measure: statistic.measure, filters: now)
                        let kept = SplitSummary(statistic: fresh.shown.dimension.id == Dimension.month.id ? fresh.shown : fresh.shown.withDimension(fresh.dimension),
                                                summary: fresh.summary, counts: counts, order: order, split: split)
                        let named = kept.series.filter { if case .named = $0.kind { true } else { false } }.map(\.id)
                        #expect(named == Array(order.values.prefix(SplitSummary.namedLimit).map(\.key)), "\(what)")
                        // The segments still add up to the bars, whatever order they are named in.
                        for row in fresh.summary.chartRows {
                            #expect(kept.segments(for: row).reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                        }
                    }
                }
            }
        }
    }

    @Test func atMostFourNamedThenOtherThenUnknown() throws {
        try everyPair { what, statistic, split, _, drawn in
            // The ordered rule names every range (below).
            guard statistic.splitRule(split) != .ordered else { return }
            let kinds = drawn.split.series.map(\.kind)
            let named = kinds.filter { if case .named = $0 { true } else { false } }.count
            #expect(named <= SplitSummary.namedLimit, "\(what)")
            #expect(Array(kinds.prefix(named)) == (0..<named).map { SplitSummary.Series.Kind.named(rank: $0) }, "\(what)")
            let rest = Array(kinds.dropFirst(named))
            #expect([[], [.other], [.unknown], [.other, .unknown]].contains(rest), "\(what): \(rest)")
            // "Other" only when there are more known values than named series.
            if rest.contains(.other) { #expect(named == SplitSummary.namedLimit, "\(what)") }
        }
    }

    /// The fixture has three countries: three named series and no "Other".
    @Test func fewerThanFourHasNoOther() throws {
        let fixture = sources[0].id
        let countries = Split(id: "country")!
        let brands = Statistic.standard[0]
        let split = try drawn(brands, by: countries, store: store, filters: FilterSet(sourceIds: [fixture])).split
        let known = try Statistics(store: store).groupedCounts(.country, filters: FilterSet(sourceIds: [fixture])).filter { !$0.isUnknown }
        #expect(known.count < 4)
        let largestFirst = known.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        #expect(split.series.filter { $0.kind != .unknown }.map(\.id) == largestFirst)
        #expect(!split.series.contains { $0.kind == .other })
    }

    @Test func theMostlyLineNamesTheRowsLargestKnownValue() throws {
        try everyPair { what, statistic, split, filters, drawn in
            let statistics = Statistics(store: store)
            let counts = try statistics.splitCounts(drawn.dimension, by: split.dimension, filters: filters)
            for row in drawn.summary.listRows where row.value > 0 {
                // M28-01: the screen's list never folds one item; that item's line is its own.
                guard let mostly = drawn.split.mostlyLine(for: row) else {
                    Issue.record("\(what): no mostly line for \(row.label)")
                    continue
                }
                // The keys of the bars folded into this row, as the chart folds them.
                let keys = drawn.summary.cardListRows.contains(row) ? Set(counts.filter { !$0.isUnknown }.map(\.key)).filter { drawn.split.listRow(for: $0) == row.key }
                    : [row.key]
                var byValue: [String: Int] = [:]
                for count in counts where keys.contains(count.key) && !count.isUnknown {
                    if let value = count.splitKey { byValue[value, default: 0] += count.value }
                }
                if let largest = byValue.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) {
                    #expect(mostly.key == largest.key && mostly.value == largest.value, "\(what): \(row.label)")
                    #expect(abs(mostly.share - Double(largest.value) / Double(row.value)) < 1e-9, "\(what): \(row.label)")
                    #expect(mostly.label == split.label(for: largest.key, onRow: row.key, of: drawn.shown), "\(what): \(row.label)")
                } else {
                    #expect(mostly.key == nil && mostly.label == split.unknownLabel && mostly.share == 1, "\(what): \(row.label)")
                }
            }
        }
    }

    /// With no split, the split query agrees with the plain one: per bar, the
    /// split counts add up to the 1.1.0 counts.
    @Test func theSplitQueryAgreesWithThePlainOne() throws {
        try everyPair { what, statistic, split, filters, drawn in
            let statistics = Statistics(store: store)
            let plain = try statistics.groupedCounts(drawn.dimension, filters: filters).filter { !$0.isUnknown }
            let counts = try statistics.splitCounts(drawn.dimension, by: split.dimension, filters: filters)
            var summed: [String: Int] = [:]
            for count in counts where !count.isUnknown { summed[count.key, default: 0] += count.value }
            #expect(summed == Dictionary(uniqueKeysWithValues: plain.map { ($0.key, Int($0.value)) }), "\(what)")
        }
    }

    /// M19-04: while a handle moves, the bars come from the split counts: exactly
    /// `groupedCounts`, in its order, with its unknown group.
    @Test func theBarsCanBeHadFromTheSplitCounts() throws {
        try everyPair { what, statistic, split, filters, drawn in
            let statistics = Statistics(store: store)
            let plain = try statistics.groupedCounts(drawn.dimension, measure: statistic.measure, filters: filters)
            let counts = try statistics.splitCounts(drawn.dimension, by: split.dimension, measure: statistic.measure, filters: filters)
            #expect(Statistics.groups(from: counts, dimension: drawn.dimension) == plain, "\(what)")
        }
    }

    /// Folded bars are split like any other: "Earlier" on Years, "Smaller items" on a ranking.
    @Test func foldedBarsAreSplit() throws {
        let sample = sources[1].id
        let cameras = Statistic.standard.first { $0.id == "lenses" }!
        let byCountry = try drawn(cameras, by: Split(id: "country")!, store: store, filters: FilterSet(sourceIds: [sample]))
        // The sample has few lenses: no fold. Brands by camera on the fixture, Years on a store with strays, below.
        #expect(byCountry.summary.chartRows.allSatisfy { byCountry.split.segments(for: $0).reduce(0) { $0 + $1.value } == $0.value })

        // A stray old photo folds into "Earlier"; its segment is there.
        let store = try MediaStore.inMemory()
        var items: [MediaItem] = []
        for index in 0..<400 {
            var item = MediaItem(sourceItemId: "y\(index)", kind: .photo)
            item.captureDate = String(format: "%04d-05-01T10:00:00", 2016 + index % 8)
            item.makeRaw = ["Apple", "FUJIFILM", "Canon", "NIKON", "SONY", "Panasonic", "OLYMPUS", "LEICA"][index % 8]
            item.modelRaw = ["iPhone 13", "X-T3", "Canon EOS R6", "NIKON Z 6", "ILCE-7M3", "DC-GX9", "E-M10", "LEICA Q2"][index % 8]
            item.countryName = index % 5 == 0 ? nil : ["Portugal", "Spain"][index % 2]
            items.append(item)
        }
        var stray = MediaItem(sourceItemId: "stray", kind: .photo)
        stray.captureDate = "2003-01-01T10:00:00"
        stray.makeRaw = "Canon"
        stray.modelRaw = "Canon EOS 10D"
        items.append(stray)
        let id = try store.importSource(ListSource(location: "strays", items: items)).sourceId
        let years = Statistic.standard.first { $0.id == "years" }!
        let byCamera = try drawn(years, by: Split(id: "camera")!, store: store, filters: FilterSet(sourceIds: [id]))
        let earlier = try #require(byCamera.summary.chartRows.first { $0.key == SummaryRow.earlierKey })
        #expect(earlier.value == 1)
        #expect(byCamera.split.segments(for: earlier).reduce(0) { $0 + $1.value } == 1)
        // Nine cameras: four named, the 10D and the rest "Other".
        #expect(byCamera.split.series.map(\.kind) == [.named(rank: 0), .named(rank: 1), .named(rank: 2), .named(rank: 3), .other])
        #expect(byCamera.split.segments(for: earlier).first { $0.series == SplitSummary.otherId }?.value == 1)
        // Brands by country, eight brands: "Smaller items" is split too.
        let brands = Statistic.standard[0]
        let byCountry2 = try drawn(brands, by: Split(id: "country")!, store: store, filters: FilterSet(sourceIds: [id]))
        #expect(byCountry2.summary.chartRows.last?.isOther == true)
        #expect(byCountry2.summary.chartRows.allSatisfy { byCountry2.split.segments(for: $0).reduce(0) { $0 + $1.value } == $0.value })
        let unknown = byCountry2.split.series.first { $0.kind == .unknown }
        // Every fifth photo and the stray have no country.
        #expect(unknown?.label == "Unknown country" && unknown?.total == 81)
    }

    /// M20-00b: each bar's own. A bar's named segments are its own four largest values,
    /// largest first from the axis, by a direct count; a folded bar ranks the sum of
    /// what it folds. Then Other, then Unknown. Each segment says which value it is.
    @Test func eachBarsOwnNamesTheBarsFourLargest() throws {
        var pairs = 0
        try everyPair { what, statistic, split, filters, drawn in
            guard statistic.splitRule(split) == .eachBarsOwn else { return }
            pairs += 1
            #expect(drawn.split.rule == .eachBarsOwn)
            let direct = try directCounts(statistic, split: split, store: store, filters: filters)
            var bars: [String: [String?: Int]] = [:]
            for (cell, value) in direct {
                guard let bar = drawn.split.chartRow(for: cell.bar) else { continue }
                bars[bar, default: [:]][cell.split, default: 0] += value
            }
            for row in drawn.summary.chartRows {
                let cells = bars[row.key] ?? [:]
                let known = cells.compactMap { key, value in key.map { ($0, value) } }
                    .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : byteOrder($0.0, $1.0) }
                let segments = drawn.split.segments(for: row).filter { $0.value > 0 }
                let named = segments.filter { if case .named = $0.kind { true } else { false } }
                #expect(named.map(\.key) == known.prefix(SplitSummary.namedLimit).map(\.0), "\(what): \(row.label)")
                #expect(named.map(\.value) == known.prefix(SplitSummary.namedLimit).map(\.1), "\(what): \(row.label)")
                #expect(named.enumerated().allSatisfy { $0.element.kind == .named(rank: $0.offset) }, "\(what): \(row.label)")
                #expect(named.allSatisfy { $0.label == split.label(for: $0.key!, onRow: row.key, of: drawn.shown) }, "\(what)")
                let other = known.dropFirst(SplitSummary.namedLimit).reduce(0) { $0 + $1.1 }
                #expect((segments.first { $0.kind == .other }?.value ?? 0) == other, "\(what): \(row.label)")
                #expect((segments.first { $0.kind == .unknown }?.value ?? 0) == cells[nil, default: 0], "\(what): \(row.label)")
                // Stack order: named, then Other, then Unknown.
                #expect(segments.map(\.kind) == named.map(\.kind) + (other > 0 ? [.other] : []) + (cells[nil, default: 0] > 0 ? [.unknown] : []),
                        "\(what): \(row.label)")
            }
            // The legend names ranks, only those some bar has.
            let ranks = drawn.summary.chartRows.map { row in
                drawn.split.segments(for: row).filter { if case .named = $0.kind { $0.value > 0 } else { false } }.count
            }.max() ?? 0
            let legend = drawn.split.series.filter { if case .named = $0.kind { true } else { false } }
            #expect(legend.map(\.label) == Array(["Most used", "Second", "Third", "Fourth"].prefix(ranks)), "\(what)")
        }
        // 2 sources × 3 ranges × 5 pairs.
        #expect(pairs == 30)
    }

    /// M20-01: each list row's strip. A row the chart draws as a bar has that bar's
    /// segments; the timelines' "Smaller items", which the chart draws as many bars,
    /// has their sums. Either way they add up to the row.
    @Test func listRowsHaveSegmentsThatAddUp() throws {
        var summed = 0
        try everyPair { what, _, _, _, drawn in
            let chartKeys = Set(drawn.summary.chartRows.map(\.key))
            for row in drawn.summary.listRows {
                // M28-01: an item listed rather than folded alone has its own strip.
                let segments = drawn.split.strip(for: row)
                #expect(segments.reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                #expect(segments.map(\.series) == drawn.split.series.map(\.id), "\(what): \(row.label)")
                if chartKeys.contains(row.key) { #expect(segments == drawn.split.segments(for: row), "\(what)") } else { summed += 1 }
            }
        }
        #expect(summed > 0)
    }

    /// M20-05: nothing to split is when every photo of the chart is Unknown for the split.
    @Test func nothingToSplitIsAllUnknown() throws {
        try everyPair { what, _, _, _, drawn in
            let unknownOnly = drawn.split.series.allSatisfy { $0.kind == .unknown || $0.total == 0 }
            #expect(drawn.split.nothingToSplit == (drawn.summary.total > 0 && unknownOnly), "\(what)")
        }
        // A store where no photo has a country.
        let store = try MediaStore.inMemory()
        let items = (0..<20).map { index in
            var item = MediaItem(sourceItemId: "n\(index)", kind: .photo)
            item.captureDate = "2020-05-01T10:00:00"
            item.makeRaw = index % 2 == 0 ? "Canon" : "SONY"
            item.modelRaw = index % 2 == 0 ? "Canon EOS R6" : "ILCE-7M3"
            return item
        }
        let id = try store.importSource(ListSource(location: "nowhere", items: items)).sourceId
        let drawn = try drawn(Statistic.standard[1], by: Split(id: "country")!, store: store, filters: FilterSet(sourceIds: [id]))
        #expect(drawn.split.nothingToSplit)
        #expect(drawn.split.series.map(\.kind) == [.unknown])
    }

    /// M21-00a: on the sample's iPhone 13, Cameras by Lens names its lenses without the
    /// camera, in the "mostly" line and in the segments; Years by Lens keeps the full name.
    @Test func phoneLensesOnTheirOwnCameraAreShort() throws {
        let sample = FilterSet(sourceIds: [sources[1].id])
        let lens = Split(id: "lensName")!
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let byLens = try drawn(cameras, by: lens, store: store, filters: sample)
        let iPhone = try #require(byLens.summary.listRows.first { $0.key == "Apple · iPhone 13" })
        #expect(byLens.split.mostly[iPhone.key]?.label == "Main")
        let named = byLens.split.segments(for: iPhone).filter { $0.value > 0 && $0.key != nil }.map(\.label)
        #expect(named == ["Main", "Ultra wide", "Front"])
        let years = Statistic.standard.first { $0.id == "years" }!
        let yearsByLens = try drawn(years, by: lens, store: store, filters: FilterSet(sourceIds: [sources[1].id],
                                    dateRange: DateRange(first: month("2021-01"), last: month("2021-12"))))
        let labels = yearsByLens.split.series.map(\.label) + yearsByLens.split.mostly.values.map(\.label)
            + yearsByLens.summary.chartRows.flatMap { yearsByLens.split.segments(for: $0).map(\.label) }
        #expect(labels.contains("iPhone 13 · main"))
        #expect(!labels.contains("Main"))
    }

    /// M21-00b: the split counts a statistic's allowed splits are counted ahead with are the
    /// split query's own, for every pair, source and range: one query, cancellable.
    @Test func countingAheadGivesWhatCountingOnDemandGives() async throws {
        let statistics = Statistics(store: store)
        var pairs = 0
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                let histogram = try statistics.monthHistogram(filters: filters)
                for statistic in Statistic.standard {
                    let byMonth = statistic.fillsYearGaps && (range?.showsMonths(in: histogram) ?? false)
                    let dimension = byMonth ? Dimension.month : statistic.dimension(lens: nil)
                    for split in statistic.splits {
                        pairs += 1
                        let onDemand = try statistics.splitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
                        let ahead = try await statistics.cancellableSplitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
                        #expect(ahead == onDemand, "\(source.name) \(statistic.id) by \(split.id)")
                    }
                }
            }
        }
        // M33-04: two more, Lenses and Years by Stops down; M36-02: Cameras too.
        #expect(pairs == 186)
    }

    /// M21-00b: a count ahead that is cancelled stops and gives nothing.
    @Test func aCancelledCountAheadGivesNothing() async throws {
        let statistics = Statistics(store: store)
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await statistics.cancellableSplitCounts(cameras.dimension, by: Dimension.lensName, filters: FilterSet())
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// M24-03: Over time's other read, Years' groups, counted ahead with the same query as
    /// `groupedCounts`, for the year and the month, every source and range: cancellable too.
    @Test func groupedCountsAheadAreTheGroupedCounts() async throws {
        let statistics = Statistics(store: store)
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for dimension in [Dimension.year, Dimension.month] + Statistic.standard.map({ $0.dimension(lens: nil) }) {
                    let onDemand = try statistics.groupedCounts(dimension, filters: filters)
                    let ahead = try await statistics.cancellableGroupedCounts(dimension, filters: filters)
                    #expect(ahead == onDemand, "\(source.name) \(dimension.id)")
                }
            }
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await statistics.cancellableGroupedCounts(Dimension.year, filters: FilterSet())
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// M20-00b: with shared series, a segment stands for its series' value.
    @Test func sharedSegmentsStandForTheirValue() throws {
        try everyPair { what, statistic, split, _, drawn in
            guard statistic.splitRule(split) == .sharedSeries else { return }
            #expect(drawn.split.rule == .sharedSeries)
            for row in drawn.summary.chartRows {
                for segment in drawn.split.segments(for: row) {
                    let series = drawn.split.series.first { $0.id == segment.series }
                    #expect(segment.kind == series?.kind && segment.label == series?.label, "\(what)")
                    if case .named = segment.kind { #expect(segment.key == segment.series, "\(what)") } else { #expect(segment.key == nil) }
                }
            }
        }
    }
}

/// M25-04: split by Focal range, the ordered rule. Every range with photos in the chart is a
/// series, in focal order, shortest at the axis; no four largest, no Other; Unknown last.
/// A range's shade is its place among the nine, whichever ranges are present.
@Suite struct OrderedSplitTests {
    let store: MediaStore
    let sources: [(name: String, id: Int64)]
    let focal = Split(id: "focalRange")!

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        sources = [("fixture", fixture), ("sample", sample)]
    }

    /// Every statistic split by Focal range, on both sources, all time and two ranges (one
    /// short enough for Years by month).
    private func everyPair(_ body: (String, Statistic, FilterSet, Drawn) throws -> Void) throws -> Int {
        var pairs = 0
        for source in sources {
            for range in SplitSummaryTests.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for statistic in Statistic.standard where statistic.splits.contains(focal) {
                    pairs += 1
                    let what = "\(source.name) \(statistic.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                    try body(what, statistic, filters, try drawn(statistic, by: focal, store: store, filters: filters))
                }
            }
        }
        return pairs
    }

    @Test func everyRangeWithPhotosIsASeriesInFocalOrderUnknownLast() throws {
        let pairs = try everyPair { what, statistic, filters, drawn in
            #expect(drawn.split.rule == .ordered, "\(what)")
            let direct = try directCounts(statistic, split: focal, store: store, filters: filters)
            var byRange: [String?: Int] = [:]
            for (cell, value) in direct { byRange[cell.split, default: 0] += value }
            let present = CleanUp.focalBuckets.filter { (byRange[$0] ?? 0) > 0 }
            let unknown = byRange[nil] ?? 0
            #expect(drawn.split.series.map(\.id) == present + (unknown > 0 ? [SplitSummary.unknownId] : []), "\(what): \(drawn.split.series.map(\.id))")
            #expect(!drawn.split.series.contains { $0.kind == .other }, "\(what): no Other")
            for series in drawn.split.series {
                // Each range's total is a direct count; Unknown's too.
                let direct = series.kind == .unknown ? unknown : byRange[series.id] ?? -1
                #expect(series.total == direct, "\(what): \(series.label) \(series.total) against \(direct)")
                if series.kind != .unknown { #expect(series.label == focal.label(for: series.id), "\(what)") }
            }
            for row in drawn.summary.chartRows {
                let segments = drawn.split.segments(for: row)
                // Every bar has every series, in focal order, adding up to the bar.
                #expect(segments.map(\.series) == drawn.split.series.map(\.id), "\(what): \(row.label)")
                #expect(segments.reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                // A segment stands for its range.
                for segment in segments {
                    #expect(segment.key == (segment.kind == .unknown ? nil : segment.series), "\(what)")
                }
            }
            for row in drawn.summary.listRows {
                // M28-01: an item listed rather than folded alone has its own strip.
                let segments = drawn.split.strip(for: row)
                #expect(segments.reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                #expect(segments.allSatisfy { $0.key == ($0.kind == .unknown ? nil : $0.series) }, "\(what)")
            }
        }
        // 2 sources × 3 ranges × 6 statistics.
        #expect(pairs == 36)
    }

    /// A range's shade is its place among the nine: the same in every chart, whichever
    /// ranges are present, and Unknown is Unknown.
    @Test func aShadeIsTheSameWhicheverRangesArePresent() throws {
        var kinds: [String: Set<SplitSummary.Series.Kind>] = [:]
        _ = try everyPair { _, _, _, drawn in
            for series in drawn.split.series { kinds[series.id, default: []].insert(series.kind) }
            for row in drawn.summary.chartRows {
                for segment in drawn.split.segments(for: row) { kinds[segment.series, default: []].insert(segment.kind) }
            }
        }
        // Some chart lacks a range another has, so the check has something to compare.
        #expect(kinds.count >= 5)
        for (id, found) in kinds {
            if id == SplitSummary.unknownId {
                #expect(found == [.unknown])
            } else {
                let step = try #require(CleanUp.focalBuckets.firstIndex(of: id))
                #expect(found == [.ordered(step: step, steps: CleanUp.focalBuckets.count)], "\(id): \(found)")
            }
        }
    }

    /// Between the ticks of a drag nothing is chosen: the series are the ranges counted
    /// now, whatever order was counted when the range was committed.
    @Test func nothingIsChosenWhenARangeIsCommitted() throws {
        let statistics = Statistics(store: store)
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        for source in sources {
            let filters = FilterSet(sourceIds: [source.id], dateRange: SplitSummaryTests.ranges[2])
            let fresh = try drawn(cameras, by: focal, store: store, filters: filters)
            let counts = try statistics.splitCounts(fresh.dimension, by: focal.dimension, filters: filters)
            for order in [SeriesOrder(values: [], unknown: 0),
                          try statistics.seriesOrder(cameras.dimension, by: focal.dimension, filters: FilterSet(sourceIds: [source.id]))] {
                let kept = SplitSummary(statistic: cameras, summary: fresh.summary, counts: counts, order: order, split: focal)
                #expect(kept == fresh.split, "\(source.name)")
            }
        }
    }

    /// The mostly line names a range: "MOSTLY 24–34 MM · 61%".
    @Test func theMostlyLineNamesARange() throws {
        let sample = FilterSet(sourceIds: [sources[1].id])
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let drawn = try drawn(cameras, by: focal, store: store, filters: sample)
        let lines = drawn.summary.listRows.compactMap { drawn.split.mostly[$0.key] }
        #expect(!lines.isEmpty)
        #expect(lines.allSatisfy { line in line.key.map { CleanUp.focalBuckets.contains($0) && line.label == focal.label(for: $0) } ?? true })
    }

    /// The legend's short form when nine names do not fit: the unit in the split's name.
    @Test func theLegendsShortForm() {
        #expect(focal.compactName == "Focal range, mm")
        #expect(CleanUp.focalBuckets.map { focal.compactLabel(for: $0) }
            == ["Under 18", "18–23", "24–34", "35–49", "50–69", "70–104", "105–199", "200–399", "400 and over"])
        #expect(Split(id: "lensName")!.compactName == nil)
        #expect(Split(id: "lensName")!.compactLabel(for: "XF23mmF2 R WR") == "XF23mmF2 R WR")
    }

    /// Nothing to split: no photo of the chart has a focal length.
    @Test func noFocalLengthIsNothingToSplit() throws {
        let store = try MediaStore.inMemory()
        let items = (0..<12).map { index in
            var item = MediaItem(sourceItemId: "f\(index)", kind: .photo)
            item.captureDate = "2020-05-01T10:00:00"
            item.makeRaw = "Canon"
            item.modelRaw = "Canon EOS R6"
            return item
        }
        let id = try store.importSource(ListSource(location: "no focal", items: items)).sourceId
        let drawn = try drawn(Statistic.standard[1], by: focal, store: store, filters: FilterSet(sourceIds: [id]))
        #expect(drawn.split.nothingToSplit)
        #expect(drawn.split.series.map(\.kind) == [.unknown])
        #expect(focal.noneHave == "None of these photos has a focal length")
    }
}

/// M20-00b: a store shaped like a real library, a dozen cameras each with lenses of
/// their own. One rule for every pair (the chart's four largest lenses) drew most of
/// Cameras by Lens as "Other lenses"; each bar's own never does.
@Suite struct EachBarsOwnTests {
    @Test func noCameraWithAKnownLensIsAllOther() throws {
        let store = try MediaStore.inMemory()
        let bodies: [(make: String, model: String)] = [
            ("FUJIFILM", "X-T3"), ("FUJIFILM", "X100V"), ("Canon", "Canon EOS R6"), ("Canon", "Canon EOS 5D Mark III"),
            ("NIKON CORPORATION", "NIKON Z 6"), ("NIKON CORPORATION", "NIKON D610"), ("SONY", "ILCE-7M3"), ("SONY", "ILCE-6400"),
            ("Panasonic", "DC-GX9"), ("OLYMPUS CORPORATION", "E-M10"), ("LEICA CAMERA AG", "LEICA Q2"), ("RICOH IMAGING COMPANY, LTD.", "RICOH GR III"),
        ]
        var items: [MediaItem] = []
        for (index, body) in bodies.enumerated() {
            // Fewer photos for each camera down the list; each has three lenses of its own, and some photos with none.
            let photos = 600 - index * 40
            for n in 0..<photos {
                var item = MediaItem(sourceItemId: "\(index)-\(n)", kind: .photo)
                item.captureDate = String(format: "%04d-06-01T10:00:00", 2012 + index % 10)
                item.makeRaw = body.make
                item.modelRaw = body.model
                item.lens = n % 9 == 0 ? nil : "\(body.model) lens \(n % 3 == 0 ? "A" : n % 3 == 1 ? "B" : "C")"
                items.append(item)
            }
        }
        let id = try store.importSource(ListSource(location: "dozen", items: items)).sourceId
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let lens = Split(id: "lensName")!
        #expect(cameras.splitRule(lens) == .eachBarsOwn)
        let drawn = try drawn(cameras, by: lens, store: store, filters: FilterSet(sourceIds: [id]))
        #expect(drawn.summary.chartRows.count >= 12)
        for row in drawn.summary.chartRows {
            let segments = drawn.split.segments(for: row)
            let known = segments.filter { $0.kind != .unknown }.reduce(0) { $0 + $1.value }
            guard known > 0 else { continue }
            let other = segments.first { $0.kind == .other }?.value ?? 0
            #expect(other < known, "\(row.label) is all \(lens.otherLabel)")
            #expect(segments.first?.kind == .named(rank: 0) && (segments.first?.value ?? 0) > 0, "\(row.label)")
        }
        // The same chart with one rule for every bar would have been mostly grey.
        let order = try Statistics(store: store).seriesOrder(cameras.dimension, by: lens.dimension, filters: FilterSet(sourceIds: [id]))
        let top = Set(order.values.prefix(4).map(\.key))
        let grey = drawn.summary.chartRows.filter { row in
            !drawn.split.segments(for: row).contains { $0.key.map(top.contains) ?? false }
        }
        #expect(grey.count >= 8)
    }
}
