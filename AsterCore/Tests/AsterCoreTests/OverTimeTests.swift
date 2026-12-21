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
    // M32-04: counted by the statistic's dimension over time (Apertures: whole stops).
    let statistic = statistic.withDimension(statistic.dimension(lens: filters.lens, overTime: true))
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
    let statistic = statistic.withDimension(statistic.dimension(lens: filters.lens, overTime: true))
    var conditions = ["m.media_kind = 'photo'", "(\(statistic.dimension.keyExpression)) IS NOT NULL"]
    // M32-04: what the chart leaves out (Apertures: phones and tablets) is in no cell.
    if let leftOut = statistic.dimension.leftOutKey { conditions.append("(\(statistic.dimension.keyExpression)) != '\(leftOut)'") }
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
    /// M32-05: Apertures has it too, with Bars and no pie.
    @Test func theTableIsTheSpecs() {
        let with = Statistic.standard.filter { $0.charts.contains(.overTime) }.map(\.id)
        #expect(with == ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "apertures", "stopsDown", "countries"])
        #expect(Statistic.standard.filter(\.hasOverTime).map(\.id) == with)
        // Each keeps its 1.2.0 default and its Pie or Bars; Over time comes last.
        let charts = Dictionary(uniqueKeysWithValues: Statistic.standard.map { ($0.id, $0.charts) })
        #expect(charts == [
            "brands": [.pie, .bar, .overTime], "cameras": [.bar, .pie, .overTime], "phoneCameras": [.pie, .bar, .overTime],
            "lenses": [.bar, .pie, .overTime], "focalRanges": [.bar, .pie, .overTime], "focalLengths": [.bar],
            "apertures": [.bar, .overTime], "stopsDown": [.bar, .overTime], "years": [.bar], "countries": [.bar, .pie, .overTime],
        ])
        #expect(!yearsStatistic.byMonth().hasOverTime)
    }

    /// M24-04: the one place a card's layout is chosen: the timelines and every Over time
    /// chart take the tall panel.
    @Test func overTimeCardsTakeTheTallPanel() {
        for statistic in Statistic.standard {
            for style in statistic.charts {
                // M32-05: and Apertures, whatever its kind.
                let expected: ShareCard.Layout = statistic.fillsYearGaps || style == .overTime || ["apertures", "stopsDown"].contains(statistic.id)
                    ? .tallPanel : .standard
                #expect(ShareCard.Layout(for: statistic, style: style) == expected, "\(statistic.id) \(style)")
            }
            #expect(ShareCard.Layout(for: statistic) == ShareCard.Layout(for: statistic, style: .bar))
        }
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
        // M24-02: Command-E steps through the switch's kinds, round again; nothing with one kind.
        #expect(brands.nextChartKind(after: .pie) == .bar)
        #expect(brands.nextChartKind(after: .bar) == .overTime)
        #expect(brands.nextChartKind(after: .overTime) == .pie)
        #expect(yearsStatistic.nextChartKind(after: .bar) == nil)
        for statistic in Statistic.standard where statistic.switchKinds.count > 1 {
            var seen: [ChartStyle] = []
            var style = statistic.switchKinds[0]
            for _ in statistic.switchKinds { seen.append(style); style = statistic.nextChartKind(after: style)! }
            #expect(seen == statistic.switchKinds && style == statistic.switchKinds[0], "\(statistic.id)")
        }
    }

    /// M24-00: the level rule goes by multiples: level = 1 + the whole part of
    /// 4 × log(count ÷ smallest) ÷ log(largest ÷ smallest), at most 4; empty for zero; all
    /// full when the smallest and the largest are equal. Counts clear of a band's edge.
    @Test(arguments: [
        // Cells from 1 to 10,000: 1 to 9, 10 to 99, 100 to 999, 1,000 and over.
        (0, 1, 10_000, 0), (1, 1, 10_000, 1), (5, 1, 10_000, 1), (8, 1, 10_000, 1), (12, 1, 10_000, 2), (50, 1, 10_000, 2),
        (90, 1, 10_000, 2), (120, 1, 10_000, 3), (800, 1, 10_000, 3), (1_200, 1, 10_000, 4), (10_000, 1, 10_000, 4),
        // Cells from 5 to 130: about 5 to 11, 12 to 25, 26 to 57, 58 and over.
        (5, 5, 130, 1), (10, 5, 130, 1), (13, 5, 130, 2), (24, 5, 130, 2), (28, 5, 130, 3), (55, 5, 130, 3),
        (60, 5, 130, 4), (130, 5, 130, 4),
        // All equal: full. Folded sums outside the bands: above the largest full, below the smallest lightest.
        (7, 7, 7, 4), (500, 5, 130, 4), (2, 5, 130, 1),
    ])
    func levelRule(count: Int, smallest: Int, largest: Int, level: Int) {
        #expect(OverTimeSummary.level(count, smallest: smallest, largest: largest) == level)
    }

    /// The rule's shape: the largest is full, the smallest the lightest (unless all are equal),
    /// no cell with photos is empty, and a larger count never has a lower level.
    @Test func levelsNeverGoDown() {
        for (smallest, largest) in [(1, 10_000), (5, 130), (1, 2), (40, 6_546), (3, 3)] {
            #expect(OverTimeSummary.level(largest, smallest: smallest, largest: largest) == 4)
            #expect(OverTimeSummary.level(smallest, smallest: smallest, largest: largest) == (smallest == largest ? 4 : 1))
            var previous = 0
            for count in 1...largest {
                let level = OverTimeSummary.level(count, smallest: smallest, largest: largest)
                #expect(level >= max(previous, 1) && level <= 4, "\(count) of \(smallest)…\(largest)")
                previous = level
            }
        }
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

    /// M24-04: an Over time card. The tall panel, chosen in the one place a layout is chosen;
    /// "Over time" in the context line; each of its rows, the card's own "Smaller items" too,
    /// has cells and undated photos that add up to its count, and its span line.
    @Test func theOverTimeCard() throws {
        let cases = try everyCase { what, statistic, filters, drawn in
            let grid = drawn.overTime
            let histogram = try Statistics(store: store).monthHistogram(filters: filters)
            let card = ShareCard(statistic: statistic, summary: drawn.summary, span: ShareCard.span(of: filters.dateRange, in: histogram),
                                 isRange: filters.dateRange != nil, isSample: false, style: .overTime)
            #expect(card.layout == .tallPanel, "\(what)")
            #expect(card.context.hasSuffix(" · Over time"), "\(what): \(card.context)")
            #expect(card.chartRows == grid.rows.map(\.row), "\(what): the grid's rows")
            for row in card.rows {
                let line = grid.cardRow(row, of: card.rows)
                #expect(line.row == row, "\(what): \(row.label)")
                #expect(line.cells.count == grid.columns.count, "\(what): \(row.label)")
                #expect(line.cells.reduce(0, +) + line.undated == row.value, "\(what): \(row.label) adds up")
                #expect(zip(line.cells, line.levels).allSatisfy { ($0 == 0) == ($1 == 0) && $1 >= 0 && $1 <= OverTimeSummary.fills },
                        "\(what): \(row.label) levels")
                if let named = grid.row(for: row.key), !row.isOther {
                    #expect(line == named, "\(what): \(row.label) as on screen")
                }
            }
            // The same card with Bars: as in 1.2.0, the standard layout and no kind named
            // (M32-05: Apertures keeps the tall panel with Bars too).
            let bars = ShareCard(statistic: statistic, summary: drawn.summary, span: ShareCard.span(of: filters.dateRange, in: histogram),
                                 isRange: filters.dateRange != nil, isSample: false)
            let tall = ["apertures", "stopsDown"].contains(statistic.id)
            #expect(bars.layout == (tall ? .tallPanel : .standard) && !bars.context.contains("Over time"), "\(what)")
            // M33-00d: Apertures' Bars card lists whole stops, so its rows are its own.
            #expect((bars.rows == card.rows || tall) && bars.chartRows == card.chartRows && bars.total == card.total, "\(what)")
        }
        #expect(cases == 2 * 3 * Statistic.standard.filter(\.hasOverTime).count)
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
        // 2 sources × 3 ranges × 7 statistics (M32-05: Apertures too).
        #expect(cases == 2 * 3 * Statistic.standard.filter(\.hasOverTime).count)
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
            // M24-00: Years' bars, less any column at either end with no photo in any row.
            let bars = drawn.years.chartRows
            if let first = grid.columns.first, let start = bars.firstIndex(where: { $0.key == first.key }) {
                let drawnBars = Array(bars[start..<(start + grid.columns.count)])
                #expect(grid.columns.map(\.key) == drawnBars.map(\.key), "\(what)")
                #expect(grid.columns.map(\.label) == drawnBars.map(\.label), "\(what)")
            } else {
                #expect(grid.columns.isEmpty, "\(what): a column that is not a Years bar")
            }
            if !grid.columns.isEmpty {
                let total = { (index: Int) in grid.rows.reduce(0) { $0 + $1.cells[index] } }
                #expect(total(0) > 0 && total(grid.columns.count - 1) > 0, "\(what): an empty column at an end")
            }
            #expect(grid.byMonth == drawn.byMonth, "\(what)")
            // Months for the short range only; every month between the first and the last drawn,
            // empty ones included (M24-00: empty months at either end are not drawn).
            if let range = filters.dateRange, drawn.byMonth {
                let months = grid.columns.filter { !$0.isEarlier }.map(\.key)
                let all = Array(range.first!...range.last!).map(\.key)
                if let first = months.first, let start = all.firstIndex(of: first) {
                    #expect(months == Array(all[start..<min(all.count, start + months.count)]), "\(what)")
                } else {
                    #expect(months.isEmpty, "\(what)")
                }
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
            // Years' bars, before the empty ends are dropped.
            let barKeys = Set(drawn.years.chartRows.map(\.key))
            var expected: [String: Int] = [:]
            for (pair, count) in direct {
                guard let time = pair.time else { continue }
                expected[barKeys.contains(time) ? time : SummaryRow.earlierKey, default: 0] += count
            }
            let drawnColumn = { (key: String) in grid.columns.firstIndex { $0.key == key } }
            let cells = { (key: String) in drawnColumn(key).map { index in grid.rows.reduce(0) { $0 + $1.cells[index] } } ?? 0 }
            for column in grid.columns {
                #expect(cells(column.key) == expected[column.key] ?? 0, "\(what): \(column.label)")
            }
            // A Years bar that is not drawn has no photo with a value for the statistic.
            for bar in drawn.years.chartRows where drawnColumn(bar.key) == nil {
                #expect((expected[bar.key] ?? 0) == 0, "\(what): \(bar.label) dropped with photos")
            }
            // Statistics without an inclusion count every photo: each column is the Years bar itself.
            // M32-04: not where some photos are left out of the chart (Apertures: phones and tablets).
            let dimension = statistic.dimension(lens: filters.lens, overTime: true)
            if dimension.inclusion == nil, dimension.leftOutKey == nil {
                let unknown = try Statistics(store: store).splitCounts(dimension, by: drawn.byMonth ? .month : .year, filters: filters)
                    .filter(\.isUnknown)
                for bar in drawn.years.chartRows where drawnColumn(bar.key) != nil {
                    let unknownInColumn = unknown.filter { count in
                        guard let key = count.splitKey else { return false }
                        return (barKeys.contains(key) ? key : SummaryRow.earlierKey) == bar.key
                    }.reduce(0) { $0 + $1.value }
                    #expect(cells(bar.key) + unknownInColumn == bar.value, "\(what): \(bar.label)")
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
                    guard let index = columnKeys.firstIndex(of: time) ?? columnKeys.firstIndex(of: SummaryRow.earlierKey) else {
                        Issue.record("\(what): \(row.row.label) has photos in \(time), which is not drawn")
                        continue
                    }
                    cells[index] += count
                }
                #expect(row.cells == cells, "\(what): \(row.row.label)")
                let with = cells.indices.filter { cells[$0] > 0 }
                #expect(row.first == with.first, "\(what): \(row.row.label) first")
                #expect(row.last == with.last, "\(what): \(row.row.label) last")
                // The busiest column; the earliest of equals.
                let most = cells.max() ?? 0
                #expect(row.busiest == (most > 0 ? cells.firstIndex(of: most) : nil), "\(what): \(row.row.label) busiest")
                // M24-01: the list's span line in words, from the same direct count.
                let words = grid.spanLine(for: row)
                if let first = with.first, let last = with.last, let busiest = cells.firstIndex(of: most) {
                    let name = { (index: Int) in grid.columns[index].longLabel }
                    let span = first == last ? "\(name(first)) only" : "\(name(first)) – \(name(last))"
                    #expect(words?.span == span, "\(what): \(row.row.label) span")
                    #expect(words?.busiest == (first == last ? nil : name(busiest)), "\(what): \(row.row.label) busiest words")
                } else {
                    #expect(words == nil, "\(what): \(row.row.label) has no dated photo")
                }
            }
        }
    }

    @Test func levelsFollowTheRuleOverTheWholeGrid() throws {
        _ = try everyCase { what, _, _, drawn in
            let grid = drawn.overTime
            // M24-00: the scale is set by the cells of named rows in real columns only.
            let scale = grid.rows.filter { !$0.row.isOther }.flatMap { row in
                row.cells.enumerated().filter { !grid.columns[$0.offset].isEarlier && $0.element > 0 }.map(\.element)
            }
            #expect(grid.largest?.count == scale.max(), "\(what)")
            #expect(grid.smallest == scale.min(), "\(what)")
            if let cell = grid.largest {
                #expect(!grid.rows[cell.row].row.isOther && !grid.columns[cell.column].isEarlier, "\(what)")
                #expect(grid.rows[cell.row].cells[cell.column] == cell.count, "\(what)")
                #expect(grid.rows[cell.row].levels[cell.column] == 4, "\(what): the largest cell is at the full fill")
            }
            for row in grid.rows {
                if let smallest = scale.min(), let largest = scale.max() {
                    #expect(row.levels == row.cells.map { OverTimeSummary.level($0, smallest: smallest, largest: largest) }, "\(what): \(row.row.label)")
                }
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
    private func photo(_ id: String, _ date: String?, model: String, lens: String? = nil) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: .photo)
        item.captureDate = date
        item.makeRaw = "FUJIFILM"
        item.modelRaw = model
        item.lens = lens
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

    /// M24-01: the list's second line, its shorter forms, and the words for VoiceOver and hover.
    @Test func spanLines() throws {
        var items: [MediaItem] = []
        // X-T3: 2019 ×2, 2022 ×6, 2025 ×1, and one undated. X100V: 2021 ×4 only. GR III: undated only.
        for n in 0..<2 { items.append(photo("a\(n)", "2019-05-0\(n + 1)T10:00:00", model: "X-T3")) }
        for n in 0..<6 { items.append(photo("b\(n)", "2022-07-0\(n + 1)T10:00:00", model: "X-T3")) }
        items.append(photo("c0", "2025-01-01T10:00:00", model: "X-T3"))
        items.append(photo("c1", nil, model: "X-T3"))
        for n in 0..<4 { items.append(photo("d\(n)", "2021-03-0\(n + 1)T10:00:00", model: "X100V")) }
        items.append(photo("e0", nil, model: "GR III"))
        let (store, filters) = try store(items)
        let shown = try drawn(cameras, store: store, filters: filters)
        let grid = shown.overTime
        // M24-04: the card's context line names the kind.
        let card = ShareCard(statistic: cameras, summary: shown.summary,
                             span: ShareCard.span(of: nil, in: try Statistics(store: store).monthHistogram(filters: filters)),
                             isRange: false, isSample: false, style: .overTime)
        #expect(card.context == "15 photos · 2019 – 2025 · Over time")
        let xt3 = try #require(grid.row(for: grid.rows.first { $0.row.label.contains("X-T3") }!.row.key))
        let line = try #require(grid.spanLine(for: xt3))
        #expect(line.span == "2019 – 2025" && line.busiest == "2022")
        #expect(line.full == "2019 – 2025 · most in 2022")
        #expect(line.shorter == ["2019 – 2025 · most in 2022", "2019 – 2025 · 2022", "2019 – 2025"])
        #expect(line.spoken == "2019 to 2025, most in 2022")
        let x100v = try #require(grid.rows.first { $0.row.label.contains("X100V") })
        #expect(grid.spanLine(for: x100v)?.full == "2021 only")
        #expect(grid.spanLine(for: x100v)?.shorter == ["2021 only"])
        #expect(grid.spanLine(for: x100v)?.spoken == "2021 only")
        let gr = try #require(grid.rows.first { $0.row.label.contains("GR") })
        #expect(grid.spanLine(for: gr) == nil)
        // A cell's words for hover, the share being of the row's count (its undated photos too).
        let column2022 = try #require(grid.columns.firstIndex { $0.key == "2022" })
        #expect(xt3.row.value == 10)
        #expect(grid.cellLine(row: xt3, column: column2022) == "2022 · 6 · 60%")
        #expect(grid.cellLine(row: xt3, column: column2022 - 1) == "2021 · 0")
        #expect(grid.spokenCell(row: xt3, column: column2022) == "2022, 6 photos")
        #expect(grid.spokenCell(row: xt3, column: column2022 - 1) == "2021, no photos")
        let column2021 = try #require(grid.columns.firstIndex { $0.key == "2021" })
        #expect(grid.spokenCell(row: x100v, column: column2021) == "2021, 4 photos")
    }

    /// With months as columns, the line names months: "MAR 2024 – JAN 2025 · most in AUG 2024".
    @Test func spanLinesByMonth() throws {
        var items: [MediaItem] = []
        items.append(photo("a0", "2024-03-10T10:00:00", model: "X-T3"))
        for n in 0..<3 { items.append(photo("b\(n)", "2024-08-0\(n + 1)T10:00:00", model: "X-T3")) }
        items.append(photo("c0", "2025-01-10T10:00:00", model: "X-T3"))
        // Outside the range, so the range narrows the library.
        items.append(photo("z0", "2019-01-10T10:00:00", model: "X100V"))
        let (store, all) = try store(items)
        var filters = all
        filters.dateRange = DateRange(first: Month(key: "2024-01")!, last: Month(key: "2025-06")!)
        let grid = try drawn(cameras, store: store, filters: filters).overTime
        #expect(grid.byMonth)
        let row = try #require(grid.rows.first)
        let line = try #require(grid.spanLine(for: row))
        #expect(line.full == "MAR 2024 – JAN 2025 · most in AUG 2024")
        #expect(line.spoken == "March 2024 to January 2025, most in August 2024")
    }

    /// M24-00: columns at either end with no photo in any row are not drawn; empty columns
    /// in between stay. Here the Years bars run from an "Earlier" 1990 and 2015 to 2021, but
    /// only 2017 to 2020 have photos with a lens.
    @Test func emptyEndsAreNotDrawn() throws {
        var items: [MediaItem] = []
        for n in 0..<400 { items.append(photo("u\(n)", "2015-0\(n % 9 + 1)-01T10:00:00", model: "X-T3")) }
        items.append(photo("old", "1990-01-01T10:00:00", model: "X-T3"))
        for n in 0..<5 { items.append(photo("a\(n)", "2017-03-01T10:00:00", model: "X-T3", lens: "XF23mmF2 R WR")) }
        for n in 0..<3 { items.append(photo("b\(n)", "2020-03-01T10:00:00", model: "X-T3", lens: "XF35mmF2 R WR")) }
        items.append(photo("c0", "2021-03-01T10:00:00", model: "X-T3"))
        let (store, filters) = try store(items)
        let lenses = Statistic.standard.first { $0.id == "lenses" }!
        let drawn = try drawn(lenses, store: store, filters: filters)
        #expect(drawn.years.chartRows.first?.key == SummaryRow.earlierKey)
        let grid = drawn.overTime
        #expect(grid.columns.map(\.label) == ["2017", "2018", "2019", "2020"])
        #expect(grid.rows.map(\.cells) == [[5, 0, 0, 0], [0, 0, 0, 3]])
    }

    /// M24-00: "Smaller items" and "Earlier" are sums of many: photos added to them never change
    /// another cell's level or the "MOST" line, and "MOST" never names one of their cells.
    @Test func foldedRowsAndColumnsDoNotSetTheScale() throws {
        // Twenty cameras: the bars keep twelve and fold eight into "Smaller items". `extraFolded`
        // photos go to each folded camera in 2018: each stays smaller than the twelfth camera,
        // but their sum is far above every named cell.
        func items(extraFolded: Int, extraEarlier: Int) -> [MediaItem] {
            var items: [MediaItem] = []
            for camera in 1...20 {
                for year in 2016...2021 {
                    let count = camera <= 12 ? (camera * 3 + year - 2016) : 1
                    for n in 0..<count { items.append(photo("\(camera)-\(year)-\(n)", "\(year)-05-01T10:00:00", model: "M\(camera)")) }
                }
            }
            // A stray old year, folded into "Earlier" by Years' 0.5% rule.
            items.append(photo("old-0", "1990-01-01T10:00:00", model: "M5"))
            for n in 0..<extraEarlier { items.append(photo("old-\(n + 1)", "1991-01-01T10:00:00", model: "M1")) }
            for camera in 13...20 {
                for n in 0..<extraFolded { items.append(photo("folded-\(camera)-\(n)", "2018-05-01T10:00:00", model: "M\(camera)")) }
            }
            return items
        }
        let cameras = cameras
        func grid(_ extraFolded: Int, _ extraEarlier: Int) throws -> OverTimeSummary {
            let (store, filters) = try store(items(extraFolded: extraFolded, extraEarlier: extraEarlier))
            return try drawn(cameras, store: store, filters: filters).overTime
        }
        let plain = try grid(0, 0)
        #expect(plain.rows.last?.row.isOther == true)
        #expect(plain.columns.first?.isEarlier == true)
        let named = { (grid: OverTimeSummary) in grid.rows.filter { !$0.row.isOther }.map { Array($0.levels.dropFirst()) } }
        // The folded row far above every named cell, and "Earlier" with more photos.
        for changed in [try grid(20, 0), try grid(0, 2), try grid(20, 2)] {
            #expect(changed.columns == plain.columns)
            #expect(named(changed) == named(plain))
            #expect(changed.mostLine == plain.mostLine)
            #expect(changed.largest == plain.largest)
        }
        let heavy = try grid(20, 0)
        let folded = try #require(heavy.rows.last)
        #expect(folded.levels[heavy.columns.firstIndex { $0.key == "2018" }!] == 4, "a sum above the largest is full")
        #expect(heavy.mostLine == "Most: 41 in 2021")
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
        // Levels and the largest cell are worked out again over the folded grid, without "Earlier".
        let real = folded.rows.flatMap { $0.cells.dropFirst() }.filter { $0 > 0 }
        #expect(folded.largest?.count == real.max() && folded.largest?.column != 0)
        #expect(folded.smallest == real.min())
        #expect(folded.mostLine == "Most: \(real.max()!.formatted()) in 2021")
        // "Earlier", a sum of five years, is above the largest real cell: full.
        #expect(folded.rows.allSatisfy { $0.levels[0] == 4 })
        #expect(folded.rows.allSatisfy { $0.levels == $0.cells.map { OverTimeSummary.level($0, smallest: real.min()!, largest: real.max()!) } })
        // A grid with an Earlier column already folds into it.
        let again = folded.fitting(columns: 5)
        #expect(again.columns.map(\.label) == ["Earlier", "2018", "2019", "2020", "2021"])
        #expect(again.rows.map { $0.cells.reduce(0, +) } == grid.rows.map { $0.cells.reduce(0, +) })
    }
}
