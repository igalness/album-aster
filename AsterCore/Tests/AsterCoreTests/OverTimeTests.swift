import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M23-04: Over time, a third chart kind: the statistic counted by its own key and the
/// year (or month), with the split query of 1.2.0. Rows are the statistic's bars,
/// columns the Years statistic's bars for the same filters.
private func month(_ key: String) -> Month { Month(key: key)! }

/// What the statistics screen counts for Over time on `statistic` with `filters`: the
/// statistic's bar summary, the Years summary for the same filters (by month for a short
/// range, as Years is drawn), and the split counts by year or month.
private struct Drawn {
    let byMonth: Bool
    let summary: StatisticSummary
    let years: StatisticSummary
    let counts: [SplitCount]
    var overTime: OverTimeSummary { OverTimeSummary(summary: summary, years: years, counts: counts) }
}

private let yearsStatistic = Statistic.standard.first { $0.id == "years" }!

private func drawn(_ statistic: Statistic, store: MediaStore, filters: FilterSet) throws -> Drawn {
    let statistics = Statistics(store: store)
    let histogram = try statistics.monthHistogram(filters: filters)
    let byMonth = filters.dateRange?.showsMonths(in: histogram) ?? false
    let time = byMonth ? Dimension.month : Dimension.year
    // Years, summarised as the screen summarises it.
    let shownYears = byMonth ? yearsStatistic.byMonth() : yearsStatistic
    var timeAxis: TimeAxis?
    if let range = filters.dateRange, let start = histogram.start {
        timeAxis = TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }
    let yearGroups = try statistics.groupedCounts(time, filters: filters)
    let years = StatisticSummary(groups: yearGroups, statistic: shownYears, chart: .bar, timeAxis: timeAxis)
    let counts = try statistics.splitCounts(statistic.dimension, by: time, measure: statistic.measure, filters: filters)
    // The statistic's own bars, from its own query, as 1.2.0 counts them.
    let groups = try statistics.groupedCounts(statistic.dimension, measure: statistic.measure, filters: filters)
    let summary = StatisticSummary(groups: groups, statistic: statistic, chart: .overTime)
    return Drawn(byMonth: byMonth, summary: summary, years: years, counts: counts)
}

/// Photos per (statistic value, year or month) with SQL written here: photos with a value
/// for the statistic, inside its inclusion, under `filters`. `nil` time: undated.
private func directCounts(_ statistic: Statistic, byMonth: Bool, store: MediaStore, filters: FilterSet) throws -> [Pair: Int] {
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
    // Dated from 1975 to this year, as the year dimension has it.
    let thisYear = Calendar.current.component(.year, from: Date())
    let time = byMonth ? "substr(m.capture_date, 1, 7)" : "substr(m.capture_date, 1, 4)"
    let dated = "(m.capture_month IS NOT NULL AND CAST(substr(m.capture_date, 1, 4) AS INTEGER) BETWEEN 1975 AND \(thisYear))"
    let sql = """
        SELECT \(statistic.dimension.keyExpression) AS bar, CASE WHEN \(dated) THEN \(byMonth ? "m.capture_month" : time) END AS time, COUNT(*) AS n
        FROM media_item m WHERE \(conditions.joined(separator: " AND ")) GROUP BY 1, 2
        """
    return try store.writer.read { db in
        var cells: [Pair: Int] = [:]
        for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
            cells[Pair(bar: row["bar"], time: row["time"]), default: 0] += row["n"] as Int
        }
        return cells
    }
}

private struct Pair: Hashable {
    let bar: String
    let time: String?
}

@Suite struct OverTimeTableTests {
    /// The spec's table: six statistics have Over time; Years and Focal lengths do not.
    @Test func theTableIsTheSpecs() {
        let with = Statistic.standard.filter { $0.charts.contains(.overTime) }.map(\.id)
        #expect(with == ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "countries"])
        #expect(Statistic.standard.filter(\.hasOverTime).map(\.id) == with)
        // Each keeps its 1.2.0 default and its Pie or Bars; Over time comes last.
        let charts = Dictionary(uniqueKeysWithValues: Statistic.standard.map { ($0.id, $0.charts) })
        #expect(charts == [
            "brands": [.pie, .bar, .overTime], "cameras": [.bar, .pie, .overTime], "phoneCameras": [.pie, .bar, .overTime],
            "lenses": [.bar, .pie, .overTime], "focalRanges": [.bar, .pie, .overTime], "focalLengths": [.bar],
            "years": [.bar], "countries": [.bar, .pie, .overTime],
        ])
        #expect(!yearsStatistic.byMonth().hasOverTime)
    }

    /// The stored `chartStyle.<id>` values: 1.2.0's two are unchanged, the new one is its own word.
    @Test func storedValues() {
        #expect(ChartStyle.allCases.map(\.rawValue) == ["pie", "bar", "overTime"])
        #expect(ChartStyle(rawValue: "overTime") == .overTime)
    }

    /// The switch's order is Pie, Bars, Over time, showing only the kinds the statistic has.
    @Test func switchOrder() {
        let brands = Statistic.standard[0]
        #expect(brands.switchKinds == [.pie, .bar, .overTime])
        #expect(Statistic.standard.first { $0.id == "focalLengths" }!.switchKinds == [.bar])
        #expect(yearsStatistic.switchKinds == [.bar])
    }

    /// The level rule: empty for zero, else the square root of (count ÷ largest), rounded up
    /// to the next quarter, as levels 1 to 4.
    @Test(arguments: [
        (0, 1204, 0), (1, 1204, 1), (75, 1204, 1), (76, 1204, 2), (301, 1204, 2), (302, 1204, 3),
        (677, 1204, 3), (678, 1204, 4), (1204, 1204, 4), (1, 1, 4), (1, 16, 1), (4, 16, 2), (9, 16, 3), (10, 16, 4),
        (1, 8000, 1), (40, 4000, 1), (250, 4000, 1), (251, 4000, 2),
    ])
    func levelRule(count: Int, largest: Int, level: Int) {
        #expect(OverTimeSummary.level(count, of: largest) == level)
        // Any cell with a photo is at least the lightest fill.
        if count > 0 { #expect(OverTimeSummary.level(count, of: largest) >= 1) }
    }
}

@Suite struct OverTimeSummaryTests {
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

    /// All time, a long range, and one short enough for months.
    static let ranges: [DateRange?] = [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                                       DateRange(first: month("2022-01"), last: month("2023-06"))]

    /// Every statistic with Over time on both sources, with each range.
    private func everyCase(_ body: (String, Statistic, FilterSet, Drawn) throws -> Void) throws -> Int {
        var cases = 0
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for statistic in Statistic.standard where statistic.hasOverTime {
                    let what = "\(source.name) \(statistic.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                    try body(what, statistic, filters, try drawn(statistic, store: store, filters: filters))
                    cases += 1
                }
            }
        }
        return cases
    }

    @Test func aRowsCellsAndUndatedPhotosAddUpToItsCount() throws {
        let cases = try everyCase { what, _, _, drawn in
            let grid = drawn.overTime
            #expect(grid.rows.map(\.row) == drawn.summary.chartRows, "\(what): the rows are the bars")
            for row in grid.rows {
                #expect(row.cells.count == grid.columns.count, "\(what): \(row.row.label)")
                #expect(row.cells.reduce(0, +) + row.undated == row.row.value, "\(what): \(row.row.label)")
            }
            #expect(grid.undated == grid.rows.reduce(0) { $0 + $1.undated })
        }
        // 2 sources × 3 ranges × 6 statistics.
        #expect(cases == 36)
    }

    /// Years' own groups, added up from the over-time counts (`Statistics.splitGroups`), are
    /// exactly what Years' query gives, for every statistic without an inclusion: so a tick of a
    /// drag needs one query. Phone cameras counts phones only, so it cannot.
    @Test func yearsGroupsAddUpFromTheCounts() throws {
        _ = try everyCase { what, statistic, filters, drawn in
            let time = drawn.byMonth ? Dimension.month : Dimension.year
            let fromCounts = Statistics.splitGroups(from: drawn.counts, split: time)
            let own = try Statistics(store: store).groupedCounts(time, filters: filters)
            if statistic.dimension.inclusion == nil {
                #expect(fromCounts == own, "\(what)")
            } else {
                #expect(fromCounts.reduce(0) { $0 + $1.value } <= own.reduce(0) { $0 + $1.value }, "\(what)")
            }
        }
    }

    @Test func theColumnsAreTheYearsBars() throws {
        _ = try everyCase { what, _, filters, drawn in
            let grid = drawn.overTime
            #expect(grid.columns.map(\.key) == drawn.years.chartRows.map(\.key), "\(what)")
            #expect(grid.columns.map(\.label) == drawn.years.chartRows.map(\.label), "\(what)")
            #expect(grid.byMonth == drawn.byMonth, "\(what)")
            // Months for the short range only; every month of it, empty ones included.
            if let range = filters.dateRange, drawn.byMonth {
                let months = grid.columns.filter { !$0.isEarlier }.map(\.key)
                #expect(months == Array(range.first!...range.last!).map(\.key), "\(what)")
            } else {
                // One per year from the first to the last, empty years included.
                let years = grid.columns.filter { !$0.isEarlier }.compactMap { Int($0.key) }
                if let first = years.first, let last = years.last { #expect(years == Array(first...last), "\(what)") }
            }
        }
    }

    @Test func aColumnsCellsAreTheYearsBarOverPhotosWithAValue() throws {
        _ = try everyCase { what, statistic, filters, drawn in
            let grid = drawn.overTime
            let direct = try directCounts(statistic, byMonth: drawn.byMonth, store: store, filters: filters)
            let columnKeys = Set(grid.columns.map(\.key))
            var expected: [String: Int] = [:]
            for (pair, count) in direct {
                guard let time = pair.time else { continue }
                expected[columnKeys.contains(time) ? time : SummaryRow.earlierKey, default: 0] += count
            }
            for (index, column) in grid.columns.enumerated() {
                #expect(grid.rows.reduce(0) { $0 + $1.cells[index] } == expected[column.key] ?? 0, "\(what): \(column.label)")
            }
            // Statistics without an inclusion count every photo: each column is the Years bar itself.
            if statistic.dimension.inclusion == nil {
                let unknown = try Statistics(store: store).splitCounts(statistic.dimension, by: drawn.byMonth ? .month : .year, filters: filters)
                    .filter(\.isUnknown)
                for (index, bar) in drawn.years.chartRows.enumerated() {
                    let unknownInColumn = unknown.filter { count in
                        guard let key = count.splitKey else { return false }
                        return (columnKeys.contains(key) ? key : SummaryRow.earlierKey) == bar.key
                    }.reduce(0) { $0 + $1.value }
                    #expect(grid.rows.reduce(0) { $0 + $1.cells[index] } + unknownInColumn == bar.value, "\(what): \(bar.label)")
                }
            }
        }
    }

    @Test func spanAndBusiestColumnAgreeWithADirectCount() throws {
        _ = try everyCase { what, statistic, filters, drawn in
            let grid = drawn.overTime
            let direct = try directCounts(statistic, byMonth: drawn.byMonth, store: store, filters: filters)
            let columnKeys = grid.columns.map(\.key)
            for row in grid.rows where !row.row.isOther {
                var cells = Array(repeating: 0, count: columnKeys.count)
                for (pair, count) in direct where pair.bar == row.row.key {
                    guard let time = pair.time else { continue }
                    let index = columnKeys.firstIndex(of: time) ?? columnKeys.firstIndex(of: SummaryRow.earlierKey)!
                    cells[index] += count
                }
                #expect(row.cells == cells, "\(what): \(row.row.label)")
                let with = cells.indices.filter { cells[$0] > 0 }
                #expect(row.first == with.first, "\(what): \(row.row.label) first")
                #expect(row.last == with.last, "\(what): \(row.row.label) last")
                // The busiest column; the earliest of equals.
                let most = cells.max() ?? 0
                #expect(row.busiest == (most > 0 ? cells.firstIndex(of: most) : nil), "\(what): \(row.row.label) busiest")
            }
        }
    }

    @Test func levelsFollowTheRuleOverTheWholeGrid() throws {
        _ = try everyCase { what, _, _, drawn in
            let grid = drawn.overTime
            let largest = grid.rows.flatMap(\.cells).max() ?? 0
            #expect(grid.largest?.count == (largest > 0 ? largest : nil), "\(what)")
            if let cell = grid.largest {
                #expect(grid.rows[cell.row].cells[cell.column] == largest, "\(what)")
                #expect(grid.rows[cell.row].levels[cell.column] == 4, "\(what): the largest cell is at the full fill")
            }
            for row in grid.rows {
                #expect(row.levels == row.cells.map { OverTimeSummary.level($0, of: largest) }, "\(what): \(row.row.label)")
                #expect(zip(row.cells, row.levels).allSatisfy { ($0 == 0) == ($1 == 0) }, "\(what): no cell with photos is empty")
            }
        }
    }

    /// With Pie or Bars, every number is what 1.2.0 gives: Over time summarises its rows as bars.
    @Test func pieAndBarsAreUnchanged() throws {
        for source in sources {
            for range in Self.ranges {
                let filters = FilterSet(sourceIds: [source.id], dateRange: range)
                for statistic in Statistic.standard where statistic.hasOverTime {
                    let groups = try Statistics(store: store).groupedCounts(statistic.dimension, filters: filters)
                    let bars = StatisticSummary(groups: groups, statistic: statistic, chart: .bar)
                    let overTime = StatisticSummary(groups: groups, statistic: statistic, chart: .overTime)
                    #expect(overTime == bars, "\(statistic.id)")
                    // The pie is its own, as in 1.2.0: at most eight slices.
                    let pie = StatisticSummary(groups: groups, statistic: statistic, chart: .pie)
                    #expect(pie.chartRows.count <= StatisticSummary.maxPieSlices)
                    #expect(pie.total == bars.total && pie.unknown == bars.unknown)
                }
            }
        }
    }
}

/// Undated photos, an empty year and a stray old year that folds into "Earlier", on a
/// small store of invented photos, where every number can be counted by hand.
@Suite struct OverTimeEdgeTests {
    private func photo(_ id: String, _ date: String?, model: String) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: .photo)
        item.captureDate = date
        item.makeRaw = "FUJIFILM"
        item.modelRaw = model
        return item
    }

    private func store(_ items: [MediaItem]) throws -> (MediaStore, FilterSet) {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ListSource(location: "/invented", items: items)).sourceId
        return (store, FilterSet(sourceIds: [id]))
    }

    private var cameras: Statistic { Statistic.standard.first { $0.id == "cameras" }! }

    @Test func gapsEarlierAndUndatedPhotos() throws {
        var items: [MediaItem] = []
        // X-T3: 2019 ×3, 2021 ×5, two undated. X100V: 2021 ×1. A stray 1990 photo folds into Earlier.
        for n in 0..<3 { items.append(photo("a\(n)", "2019-05-0\(n + 1)T10:00:00", model: "X-T3")) }
        for n in 0..<5 { items.append(photo("b\(n)", "2021-07-0\(n + 1)T10:00:00", model: "X-T3")) }
        items.append(photo("c0", nil, model: "X-T3"))
        items.append(photo("c1", nil, model: "X-T3"))
        items.append(photo("d0", "2021-01-01T10:00:00", model: "X100V"))
        // Many more photos so the 1990 one is under the 0.5% Years folds.
        for n in 0..<300 { items.append(photo("e\(n)", "2020-02-01T10:00:00", model: "X-E4")) }
        items.append(photo("f0", "1990-01-01T10:00:00", model: "X-E4"))
        let (store, filters) = try store(items)
        let drawn = try drawn(cameras, store: store, filters: filters)
        let grid = drawn.overTime
        #expect(grid.columns.map(\.label) == ["Earlier", "2019", "2020", "2021"])
        #expect(grid.columns.first?.isEarlier == true)
        let xt3 = try #require(grid.rows.first { $0.row.label == "X-T3" })
        #expect(xt3.cells == [0, 3, 0, 5])
        #expect(xt3.undated == 2 && xt3.row.value == 10)
        #expect((xt3.first, xt3.last, xt3.busiest) == (1, 3, 3))
        let xe4 = try #require(grid.rows.first { $0.row.label == "X-E4" })
        #expect(xe4.cells == [1, 0, 300, 0])
        #expect(grid.largest == OverTimeSummary.Cell(row: grid.rows.firstIndex { $0.row.label == "X-E4" }!, column: 2, count: 300))
        #expect(grid.undated == 2)
        #expect(grid.columns.map(\.longLabel) == ["Earlier", "2019", "2020", "2021"])
        // The legend's words for the largest cell (M23-05).
        #expect(grid.mostLine == "Most: 300 in 2020")
    }

    @Test func oneColumnStillDraws() throws {
        let items = (0..<4).map { photo("a\($0)", "2021-0\($0 + 1)-01T10:00:00", model: "X-T3") }
        let (store, filters) = try store(items)
        let grid = try drawn(cameras, store: store, filters: filters).overTime
        #expect(grid.columns.map(\.key) == ["2021"])
        #expect(grid.rows.map(\.cells) == [[4]])
        #expect(grid.rows[0].levels == [4])
    }

    @Test func monthsHaveLongLabels() throws {
        let items = (0..<4).map { photo("a\($0)", "2021-0\($0 + 1)-01T10:00:00", model: "X-T3") }
        let (store, filters) = try store(items)
        var ranged = filters
        ranged.dateRange = DateRange(first: month("2021-02"), last: month("2021-03"))
        let grid = try drawn(cameras, store: store, filters: ranged).overTime
        #expect(grid.byMonth)
        #expect(grid.columns.map(\.label) == ["FEB 21", "MAR 21"])
        #expect(grid.columns.map(\.longLabel) == ["FEB 2021", "MAR 2021"])
        #expect(grid.rows.map(\.cells) == [[1, 1]])
        #expect(grid.mostLine == "Most: 1 in FEB 2021")
    }

    @Test func anEmptyRangeHasRowsOfNothing() throws {
        let items = (0..<4).map { photo("a\($0)", "2021-0\($0 + 1)-01T10:00:00", model: "X-T3") }
        let (store, filters) = try store(items)
        var ranged = filters
        ranged.dateRange = DateRange(first: month("2019-01"), last: month("2019-06"))
        let grid = try drawn(cameras, store: store, filters: ranged).overTime
        #expect(grid.rows.isEmpty)
        #expect(grid.largest == nil)
        #expect(grid.mostLine == nil)
    }

    /// When the columns do not fit, the oldest fold into "Earlier" until they do.
    @Test func foldingToFit() throws {
        var items: [MediaItem] = []
        for year in 2010...2021 {
            for n in 0..<(year - 2008) { items.append(photo("\(year)-\(n)", "\(year)-03-01T10:00:00", model: n.isMultiple(of: 2) ? "X-T3" : "X100V")) }
        }
        let (store, filters) = try store(items)
        let grid = try drawn(cameras, store: store, filters: filters).overTime
        #expect(grid.columns.count == 12)
        #expect(grid.fitting(columns: 12) == grid)
        let folded = grid.fitting(columns: 8)
        #expect(folded.columns.count == 8)
        #expect(folded.columns.map(\.label) == ["Earlier", "2015", "2016", "2017", "2018", "2019", "2020", "2021"])
        for (row, before) in zip(folded.rows, grid.rows) {
            #expect(row.row == before.row)
            #expect(row.cells.reduce(0, +) == before.cells.reduce(0, +))
            #expect(row.cells[0] == before.cells.prefix(5).reduce(0, +))
            #expect(Array(row.cells.dropFirst()) == Array(before.cells.suffix(7)))
            #expect(row.undated == before.undated)
        }
        // Levels and the largest cell are worked out again over the folded grid.
        let largest = folded.rows.flatMap(\.cells).max()!
        #expect(folded.largest?.count == largest && folded.largest?.column == 0)
        // The largest cell in "Earlier" is named by the first year after it.
        #expect(folded.mostLine == "Most: \(largest.formatted()) before 2015")
        #expect(folded.rows.allSatisfy { $0.levels == $0.cells.map { OverTimeSummary.level($0, of: largest) } })
        // A grid with an Earlier column already folds into it.
        let again = folded.fitting(columns: 5)
        #expect(again.columns.map(\.label) == ["Earlier", "2018", "2019", "2020", "2021"])
        #expect(again.rows.map { $0.cells.reduce(0, +) } == grid.rows.map { $0.cells.reduce(0, +) })
    }
}
