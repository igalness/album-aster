import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M28-01: the list's "Smaller items" opens into the rows it folds. The summary gives them,
/// largest first, at most 200; the split and over-time summaries give each its strip and
/// second line from the counts already made; a list never folds a single item, while charts
/// and share cards fold exactly as in 1.3.0.
private func month(_ key: String) -> Month { Month(key: key)! }

private func groups(_ pairs: [(String, Int)]) -> [GroupCount] {
    pairs.map { GroupCount(key: $0.0, value: Double($0.1), isUnknown: false) }
}

private func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }

/// The statistic as the screen counts it with `filters`: Years by month for a short range,
/// Focal lengths by 35mm equivalent; its dimension and its summary in `chart`.
private struct Counted {
    let shown: Statistic
    let dimension: AsterCore.Dimension
    let groups: [GroupCount]
    let timeAxis: TimeAxis?
    func summary(_ chart: ChartStyle) -> StatisticSummary {
        StatisticSummary(groups: groups, statistic: shown, chart: chart, timeAxis: timeAxis)
    }
}

private func counted(_ statistic: Statistic, store: MediaStore, filters: FilterSet) throws -> Counted {
    let statistics = Statistics(store: store)
    let histogram = try statistics.monthHistogram(filters: filters)
    let byMonth = statistic.fillsYearGaps && (filters.dateRange?.showsMonths(in: histogram) ?? false)
    let dimension = byMonth ? Dimension.month : statistic.dimension(lens: nil)
    let shown = byMonth ? statistic.byMonth() : statistic.withDimension(dimension)
    var timeAxis: TimeAxis?
    if statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start {
        timeAxis = TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }
    let groups = try statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters)
    return Counted(shown: shown, dimension: dimension, groups: groups, timeAxis: timeAxis)
}

/// Photos per (group key, second key) with SQL written here, not with the split query:
/// photos with a value for `dimension`, inside its inclusion, under `filters`.
private func directCells(_ dimension: AsterCore.Dimension, by second: String, store: MediaStore,
                         filters: FilterSet) throws -> [String: [String?: Int]] {
    var conditions = ["m.media_kind = 'photo'", "(\(dimension.keyExpression)) IS NOT NULL"]
    var arguments: [any DatabaseValueConvertible] = []
    if let ids = filters.sourceIds {
        conditions.append("m.source_id IN (\(ids.map { _ in "?" }.joined(separator: ",")))")
        arguments += ids.sorted().map { $0 as any DatabaseValueConvertible }
    }
    if let inclusion = dimension.inclusion { conditions.append("(\(inclusion))") }
    if let range = filters.dateRange {
        conditions.append("m.capture_month >= ? AND m.capture_month <= ?")
        arguments += [range.first?.key ?? "1975-01", range.last?.key ?? "9999-12"]
    }
    let sql = """
        SELECT \(dimension.keyExpression) AS key, \(second) AS second, COUNT(*) AS n
        FROM media_item m WHERE \(conditions.joined(separator: " AND ")) GROUP BY 1, 2
        """
    return try store.writer.read { db in
        var cells: [String: [String?: Int]] = [:]
        for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
            cells[row["key"], default: [:]][row["second"] as String?, default: 0] += row["n"] as Int
        }
        return cells
    }
}

// MARK: the rule, on made-up groups

@Suite struct SmallerItemsRuleTests {
    /// Cameras with Bars keep twelve: thirteen cameras list all thirteen, while the chart
    /// still folds the thirteenth into "Smaller items", and a card folds as in 1.3.0.
    @Test func aListNeverFoldsOneItem() {
        let pairs = (1...13).map { ("Nikon · Z\($0)", 200 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic("cameras"), chart: .bar)
        #expect(summary.chartRows.count == 13)
        #expect(summary.chartRows.last?.isOther == true && summary.chartRows.last?.value == 187)
        #expect(summary.listRows.map(\.key) == pairs.map(\.0))
        #expect(summary.listRows.last?.label == "Z13" && summary.listRows.last?.value == 187)
        #expect(summary.smallerRow == nil && summary.smallerRows.isEmpty && summary.smallerCount == 0 && summary.smallerBeyond == nil)
        // The card is made from the list as 1.3.0 folds it.
        #expect(summary.cardListRows == summary.chartRows)
    }

    @Test func twoFoldedItemsStayFolded() {
        let pairs = (1...14).map { ("Nikon · Z\($0)", 200 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic("cameras"), chart: .bar)
        #expect(summary.listRows == summary.chartRows)
        #expect(summary.smallerRow?.value == 187 + 186)
        #expect(summary.smallerRows.map(\.label) == ["Z13", "Z14"])
        #expect(summary.smallerRows.map(\.share) == [187, 186].map { Double($0) / Double(summary.total) })
        #expect(summary.smallerCount == 2 && summary.smallerBeyond == nil)
    }

    /// A pie keeps seven slices (Brands six): the list folds where the pie does, never one item.
    @Test(arguments: ["brands", "cameras", "lenses", "countries"])
    func aPieListNeverFoldsOneItem(id: String) {
        let statistic = statistic(id)
        let keep = min(StatisticSummary.maxPieSlices - 1, statistic.dimension.topN ?? 7)
        let pairs = (1...(keep + 1)).map { ("Nikon · Z\($0)", 100 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic, chart: .pie)
        #expect(summary.chartRows.last?.isOther == true, "\(id)")
        #expect(summary.listRows.count == keep + 1 && !summary.listRows.contains(where: \.isOther), "\(id)")
        #expect(summary.cardListRows == summary.chartRows, "\(id)")
    }

    /// Focal ranges, Years and Focal lengths draw every value and list their seven largest: an
    /// eighth is listed rather than folded alone; a ninth and tenth fold, largest first.
    @Test func orderedListsNeverFoldOneItem() {
        let ranges = statistic("focalRanges")
        let eight = Array(CleanUp.focalBuckets.prefix(8).enumerated().map { ($0.element, 100 - $0.offset) })
        let summary = StatisticSummary(groups: groups(eight), statistic: ranges, chart: .bar)
        #expect(summary.listRows.count == 8 && !summary.listRows.contains(where: \.isOther))
        #expect(summary.chartRows.map(\.key) == eight.map(\.0))
        #expect(summary.cardListRows.count == 8 && summary.cardListRows.last?.isOther == true)

        let years = statistic("years")
        let ten = (2010...2019).map { (String($0), 10 + $0 - 2010) }
        let folded = StatisticSummary(groups: groups(ten), statistic: years, chart: .bar)
        #expect(folded.listRows.count == 8 && folded.smallerRow?.value == 10 + 11 + 12)
        #expect(folded.smallerRows.map(\.key) == ["2012", "2011", "2010"])
        #expect(folded.cardListRows == folded.listRows)
    }

    /// "Earlier" keeps its own row and is never among the opened rows.
    @Test func anAxisTailIsNotOpened() {
        let pairs = [("1982", 4)] + (2005...2025).map { (String($0), 500 + $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic("years"), chart: .bar)
        #expect(summary.listRows.contains { $0.key == SummaryRow.earlierKey })
        #expect(!summary.smallerRows.contains { $0.key == SummaryRow.earlierKey || $0.key == "1982" })
        #expect(summary.smallerCount == 21 - 6)
        #expect(summary.smallerRows.reduce(0) { $0 + $1.value } == summary.smallerRow?.value)
    }

    /// At most 200 opened rows; the rest is one line with how many and their photos.
    @Test func twoHundredThenTheRest() {
        let pairs = (1...330).map { ("Nikon · Z\($0)", 1_000 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic("cameras"), chart: .bar)
        #expect(summary.smallerCount == 330 - 12)
        #expect(summary.smallerRows.count == StatisticSummary.smallerLimit)
        #expect(summary.smallerRows.first?.label == "Z13" && summary.smallerRows.last?.label == "Z212")
        let beyond = (213...330).map { 1_000 - $0 }
        #expect(summary.smallerBeyond == StatisticSummary.Beyond(items: beyond.count, photos: beyond.reduce(0, +)))
        #expect(summary.smallerRows.reduce(0) { $0 + $1.value } + beyond.reduce(0, +) == summary.smallerRow?.value)
    }

    /// Equal counts keep the chart's order: the opened rows run on from the listed ones.
    @Test func equalsKeepTheChartsOrder() {
        let pairs = (1...16).map { ("Nikon · Z\($0)", $0 <= 10 ? 50 : 7) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: statistic("cameras"), chart: .bar)
        #expect(summary.listRows.prefix(12).map(\.key) == pairs.prefix(12).map(\.0))
        #expect(summary.smallerRows.map(\.key) == pairs.suffix(4).map(\.0))
    }
}

// MARK: on the fixture, the sample library and an invented store

@Suite struct SmallerItemsTests {
    let store: MediaStore
    let sources: [(name: String, id: Int64)]

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        let many = try store.importSource(ListSource(location: "/invented", items: Self.manyItems())).sourceId
        sources = [("fixture", fixture), ("sample", sample), ("invented", many)]
    }

    /// 240 cameras with a lens each and 30 countries, over six years, so every ranking folds
    /// and Cameras and Lenses fold more than 200.
    static func manyItems() -> [MediaItem] {
        var items: [MediaItem] = []
        for camera in 1...240 {
            for photo in 0..<(1 + (240 - camera) / 30) {
                var item = MediaItem(sourceItemId: "c\(camera)-\(photo)", kind: .photo)
                item.makeRaw = ["NIKON", "Canon", "FUJIFILM", "SONY"][camera % 4]
                item.modelRaw = "Model \(camera)"
                item.lens = "Lens \(camera % 230) mm"
                item.focalLength = Double(10 + (camera * 7 + photo) % 300)
                item.captureDate = String(format: "%04d-%02d-14T10:00:00", 2018 + (camera + photo) % 6, 1 + (camera * 5 + photo) % 12)
                item.countryName = "Country \(camera % 30)"
                item.countryCode = "C\(camera % 30)"
                items.append(item)
            }
        }
        return items
    }

    /// All time, a long range, and one short enough for Years to draw months.
    static let ranges: [DateRange?] = [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                                       DateRange(first: month("2022-01"), last: month("2023-06"))]

    private func everyCase(_ body: (String, Statistic, FilterSet, Counted) throws -> Void) throws -> Int {
        var cases = 0
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for statistic in Statistic.standard {
                    let what = "\(source.name) \(statistic.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                    try body(what, statistic, filters, try counted(statistic, store: store, filters: filters))
                    cases += 1
                }
            }
        }
        return cases
    }

    /// For every statistic and every kind, at all time and with two ranges: the opened rows
    /// and the listed rows add up to the total; each opened row's count and share are a direct
    /// count of its item; no list ends in a fold of one; the card's list is 1.3.0's.
    @Test func openedRowsAddUpAndAreDirectCounts() throws {
        var folds = 0, beyond = 0
        let cases = try everyCase { what, statistic, filters, counted in
            let direct = Dictionary(uniqueKeysWithValues: counted.groups.filter { !$0.isUnknown }.map { ($0.key, Int($0.value)) })
            for chart in statistic.charts {
                let summary = counted.summary(chart)
                let listed = summary.listRows.filter { !$0.isOther }.reduce(0) { $0 + $1.value }
                let opened = summary.smallerRows.reduce(0) { $0 + $1.value } + (summary.smallerBeyond?.photos ?? 0)
                #expect(listed + opened == summary.total, "\(what) \(chart): adds up")
                #expect((summary.smallerRow?.value ?? 0) == opened, "\(what) \(chart): the row is what it opens into")
                #expect(summary.smallerCount == summary.smallerRows.count + (summary.smallerBeyond?.items ?? 0), "\(what) \(chart)")
                #expect(summary.smallerCount != 1, "\(what) \(chart): no fold of one")
                #expect((summary.smallerRow == nil) == (summary.smallerCount == 0), "\(what) \(chart)")
                #expect(summary.smallerRows.count <= StatisticSummary.smallerLimit, "\(what) \(chart)")
                #expect(summary.smallerRows.map(\.value) == summary.smallerRows.map(\.value).sorted(by: >), "\(what) \(chart): largest first")
                let shown = Set(summary.listRows.map(\.key))
                for row in summary.smallerRows {
                    #expect(!shown.contains(row.key), "\(what) \(chart): \(row.label) is not listed too")
                    #expect(row.value == direct[row.key], "\(what) \(chart): \(row.label) is a direct count")
                    #expect(row.share == Double(row.value) / Double(summary.total), "\(what) \(chart): \(row.label) share of the whole")
                    #expect(row.label == counted.shown.label(for: row.key), "\(what) \(chart): \(row.label)")
                }
                // Nothing opened: the card's list is the list as 1.3.0 folds it, which differs only by a fold of one.
                if summary.cardListRows != summary.listRows {
                    let other = summary.cardListRows.last
                    #expect(other?.isOther == true && summary.listRows.count == summary.cardListRows.count, "\(what) \(chart)")
                    #expect(Array(summary.listRows.dropLast()) == Array(summary.cardListRows.dropLast()), "\(what) \(chart)")
                    #expect(summary.listRows.last?.value == other?.value && summary.listRows.last?.isOther == false, "\(what) \(chart)")
                }
                if summary.smallerCount > 0 { folds += 1 }
                if summary.smallerBeyond != nil { beyond += 1 }
            }
        }
        #expect(cases == 3 * 3 * Statistic.standard.count)
        #expect(folds > 30 && beyond > 0, "\(folds) folds, \(beyond) past 200")
    }

    /// With a split: an opened row's strip and "mostly" line are its own photos, as a direct
    /// count gives them, and equal what a summary that lists the item gives it.
    @Test func openedRowsSplit() throws {
        var checked = 0
        let statistics = Statistics(store: store)
        _ = try everyCase { what, statistic, filters, counted in
            for split in statistic.splits {
                let summary = counted.summary(.bar)
                let counts = try statistics.splitCounts(counted.dimension, by: split.dimension, measure: statistic.measure, filters: filters)
                let order = try statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: filters)
                let drawn = SplitSummary(statistic: counted.shown, summary: summary, counts: counts, order: order, split: split)
                let direct = try directCells(counted.dimension, by: split.dimension.keyExpression, store: store, filters: filters)
                let rule = statistic.splitRule(split)
                let pinned: Set<String> = [SummaryRow.earlierKey, SummaryRow.shorterKey, SummaryRow.longerKey]
                for row in (summary.smallerRows + summary.listRows).filter({ !$0.isOther && !pinned.contains($0.key) }) {
                    let strip = drawn.strip(for: row)
                    let cells = direct[row.key] ?? [:]
                    #expect(strip.reduce(0) { $0 + $1.value } == row.value, "\(what) by \(split.id): \(row.label) adds up")
                    #expect(strip.map(\.series) == drawn.series.map(\.id), "\(what) by \(split.id): \(row.label) in the legend's order")
                    switch rule {
                    case .sharedSeries, .ordered:
                        for segment in strip where segment.key != nil {
                            #expect(segment.value == cells[segment.key] ?? 0, "\(what) by \(split.id): \(row.label) \(segment.label)")
                        }
                    case .eachBarsOwn:
                        let own = cells.compactMap { key, value in key.map { (key: $0, value: value) } }
                            .sorted { $0.value != $1.value ? $0.value > $1.value : Array($0.key.utf8).lexicographicallyPrecedes($1.key.utf8) }
                        for segment in strip { if case .named(let rank) = segment.kind, rank < own.count {
                            #expect(segment.key == own[rank].key && segment.value == own[rank].value, "\(what) by \(split.id): \(row.label) rank \(rank)")
                        } }
                    }
                    #expect(strip.first { $0.kind == .unknown }?.value ?? 0 == cells[nil] ?? 0, "\(what) by \(split.id): \(row.label) unknown")
                    let mostly = drawn.mostlyLine(for: row)
                    let known = cells.compactMap { key, value in key.flatMap { value > 0 ? (key: $0, value: value) : nil } }
                        .sorted { $0.value != $1.value ? $0.value > $1.value : Array($0.key.utf8).lexicographicallyPrecedes($1.key.utf8) }
                    if let top = known.first {
                        #expect(mostly?.key == top.key && mostly?.value == top.value, "\(what) by \(split.id): \(row.label) mostly")
                    } else if row.value > 0 {
                        #expect(mostly?.key == nil && mostly?.value == row.value, "\(what) by \(split.id): \(row.label) all unknown")
                    }
                }
                // The same item where a summary lists it: the strip and line are the same.
                for row in summary.smallerRows.prefix(5) {
                    let kept = summary.listRows.filter { !$0.isOther }.prefix(4).map(\.key) + [row.key]
                    let fewer = counted.groups.filter { kept.contains($0.key) || $0.isUnknown }
                    let listing = StatisticSummary(groups: fewer, statistic: counted.shown, chart: .bar, timeAxis: counted.timeAxis)
                    guard let listed = listing.listRows.first(where: { $0.key == row.key }) else { continue }
                    let other = SplitSummary(statistic: counted.shown, summary: listing, counts: counts.filter { kept.contains($0.key) || $0.isUnknown },
                                             order: order, split: split)
                    let nonEmpty = { (segments: [SplitSummary.Segment]) in segments.filter { $0.value > 0 }.map { "\($0.kind) \($0.key ?? "-") \($0.value)" } }
                    #expect(nonEmpty(drawn.strip(for: row)) == nonEmpty(other.strip(for: listed)), "\(what) by \(split.id): \(row.label) as listed")
                    #expect(drawn.mostlyLine(for: row) == other.mostlyLine(for: listed), "\(what) by \(split.id): \(row.label) mostly as listed")
                    checked += 1
                }
            }
        }
        #expect(checked > 50, "\(checked)")
    }

    /// Split counts with Stops down's high-ISO mark folded into its bar's key.
    static func foldingHighISO(_ counts: [SplitCount]) -> [SplitCount] {
        struct Pair: Hashable { let key: String, splitKey: String?, isUnknown: Bool }
        var values: [Pair: Int] = [:], order: [Pair] = []
        for count in counts {
            let key = !count.isUnknown && count.key.hasSuffix(StopsDown.highISOSuffix) ? String(count.key.dropLast()) : count.key
            let pair = Pair(key: key, splitKey: count.splitKey, isUnknown: count.isUnknown)
            if values[pair] == nil { order.append(pair) }
            values[pair, default: 0] += count.value
        }
        return order.map { SplitCount(key: $0.key, splitKey: $0.splitKey, value: values[$0]!, isUnknown: $0.isUnknown) }
    }

    /// With Over time: an opened row's cells, undated photos and span line are its own, as a
    /// direct count gives them, and equal what a grid that has the item as a row gives it.
    @Test func openedRowsOverTime() throws {
        var checked = 0
        let statistics = Statistics(store: store)
        let years = statistic("years")
        _ = try everyCase { what, statistic, filters, counted in
            guard statistic.hasOverTime else { return }
            let histogram = try statistics.monthHistogram(filters: filters)
            let byMonth = filters.dateRange?.showsMonths(in: histogram) ?? false
            let time = byMonth ? Dimension.month : Dimension.year
            var timeAxis: TimeAxis?
            if let range = filters.dateRange, let start = histogram.start {
                timeAxis = TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
            }
            let yearSummary = StatisticSummary(groups: try statistics.groupedCounts(time, filters: filters),
                                               statistic: byMonth ? years.byMonth() : years, chart: .bar, timeAxis: timeAxis)
            var counts = try statistics.splitCounts(statistic.dimension, by: time, measure: statistic.measure, filters: filters)
            // M34-00c: Stops down's thirds carry the high-ISO mark ("7h"); the grid counts each
            // photo in its own bar, as the screen does (it folds the mark with `byWholeStop`).
            if statistic.dimension.isStopsDown { counts = Self.foldingHighISO(counts) }
            let summary = counted.summary(.overTime)
            let grid = OverTimeSummary(summary: summary, years: yearSummary, counts: counts)
            for row in summary.smallerRows + summary.listRows {
                guard let line = grid.listRow(row, of: summary.listRows) else {
                    Issue.record("\(what): \(row.label) has no line")
                    continue
                }
                #expect(line.row == row, "\(what): \(row.label)")
                #expect(line.cells.count == grid.columns.count, "\(what): \(row.label)")
                #expect(line.cells.reduce(0, +) + line.undated == row.value, "\(what): \(row.label) adds up")
                #expect(zip(line.cells, line.levels).allSatisfy { ($0 == 0) == ($1 == 0) }, "\(what): \(row.label) levels")
            }
            for row in summary.smallerRows.prefix(5) {
                let kept = summary.listRows.filter { !$0.isOther }.prefix(4).map(\.key) + [row.key]
                let fewer = counted.groups.filter { kept.contains($0.key) || $0.isUnknown }
                let listing = StatisticSummary(groups: fewer, statistic: counted.shown, chart: .overTime)
                let other = OverTimeSummary(summary: listing, years: yearSummary, counts: counts.filter { kept.contains($0.key) || $0.isUnknown })
                guard let line = grid.listRow(row, of: summary.listRows), let listed = other.row(for: row.key) else {
                    Issue.record("\(what): \(row.label)")
                    continue
                }
                let byColumn = { (grid: OverTimeSummary, line: OverTimeSummary.Row) in
                    Dictionary(uniqueKeysWithValues: zip(grid.columns.map(\.key), line.cells)).filter { $0.value > 0 }
                }
                #expect(byColumn(grid, line) == byColumn(other, listed), "\(what): \(row.label) cells as listed")
                #expect(line.undated == listed.undated, "\(what): \(row.label) undated as listed")
                #expect(grid.spanLine(for: line) == other.spanLine(for: listed), "\(what): \(row.label) span as listed")
                checked += 1
            }
        }
        #expect(checked > 20, "\(checked)")
    }
}
