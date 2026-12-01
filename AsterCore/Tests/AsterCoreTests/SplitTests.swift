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

@Suite struct SplitTableTests {
    @Test func theTableIsTheSpecs() {
        let table = Dictionary(uniqueKeysWithValues: Statistic.standard.map { ($0.id, $0.splits.map(\.name)) })
        #expect(table == [
            "brands": ["Camera", "Lens", "Country"],
            "cameras": ["Lens", "Country"],
            "phoneCameras": ["Brand", "Camera", "Lens", "Country"],
            "lenses": ["Brand", "Camera", "Country"],
            "focalRanges": ["Brand", "Camera", "Lens", "Country"],
            "focalLengths": [],
            "years": ["Brand", "Camera", "Lens", "Country"],
            "countries": ["Brand", "Camera", "Lens"],
        ])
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
        #expect(Split.all.map(\.dimension.id) == ["brand", "camera", "lensName", "country"])
        let lens = Split.all[2]
        #expect(lens.name == "Lens" && lens.otherLabel == "Other lenses" && lens.unknownLabel == "Unknown lens")
        #expect(Split.all[3].otherLabel == "Other countries" && Split.all[3].unknownLabel == "Unknown country")
        #expect(Split.all[1].label(for: "Fujifilm · X-T3") == "X-T3")
        #expect(Split.all[2].label(for: "iPhone 13 · main") == "iPhone 13 · main")
        #expect(Split(id: "lensName") == lens && Split(id: "focalLength") == nil)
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
        // 2 sources × 3 ranges × the table's 23 allowed pairs.
        #expect(pairs == 138)
    }

    @Test func namedSeriesEqualADirectCount() throws {
        try everyPair { what, statistic, split, filters, drawn in
            for series in drawn.split.series {
                let inChart = drawn.summary.chartRows.reduce(0) { total, row in
                    total + (drawn.split.segments(for: row).first { $0.series == series.id }?.value ?? 0)
                }
                #expect(inChart == series.total, "\(what): \(series.label)")
                switch series.kind {
                case .named:
                    let direct = try directCount(statistic, split: split, value: series.id, store: store, filters: filters)
                    #expect(series.total == direct, "\(what): \(series.label) \(series.total) against \(direct)")
                case .unknown:
                    let direct = try directCount(statistic, split: split, value: nil, store: store, filters: filters)
                    #expect(series.total == direct, "\(what): unknown \(series.total) against \(direct)")
                case .other:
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

    @Test func namedSeriesHoldStillAtAnyRange() throws {
        for source in sources {
            for statistic in Statistic.standard {
                for split in statistic.splits {
                    let named = try Self.ranges.map { range in
                        try drawn(statistic, by: split, store: store, filters: FilterSet(sourceIds: [source.id], dateRange: range))
                            .split.series.map(\.id)
                    }
                    #expect(Set(named.map { $0 }).count == 1, "\(source.name) \(statistic.id) by \(split.id): \(named)")
                }
            }
        }
    }

    @Test func atMostFourNamedThenOtherThenUnknown() throws {
        try everyPair { what, _, _, _, drawn in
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
                guard let mostly = drawn.split.mostly[row.key] else {
                    Issue.record("\(what): no mostly line for \(row.label)")
                    continue
                }
                // The keys of the bars folded into this row, as the chart folds them.
                let keys = Set(counts.filter { !$0.isUnknown }.map(\.key)).filter { drawn.split.listRow(for: $0) == row.key }
                var byValue: [String: Int] = [:]
                for count in counts where keys.contains(count.key) && !count.isUnknown {
                    if let value = count.splitKey { byValue[value, default: 0] += count.value }
                }
                if let largest = byValue.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) {
                    #expect(mostly.key == largest.key && mostly.value == largest.value, "\(what): \(row.label)")
                    #expect(abs(mostly.share - Double(largest.value) / Double(row.value)) < 1e-9, "\(what): \(row.label)")
                    #expect(mostly.label == split.label(for: largest.key))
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
}
