import Foundation
import Testing
@testable import AsterCore

/// M16-02: what goes on the share image. The card is made from the same
/// summary the screen draws, so its numbers are the screen's numbers; it
/// names no source and shows no unknown or undated count.
private func month(_ key: String) -> Month { Month(key: key)! }

private func row(_ key: String, _ value: Int, total: Int) -> SummaryRow {
    SummaryRow(key: key, label: key, value: value, share: Double(value) / Double(total))
}

/// The screen's summary of `statistic`, counted as the statistics screen counts it:
/// Years by month for a short range, Focal lengths by 35mm equivalent with all lenses.
private func screenSummary(_ statistic: Statistic, chart: ChartStyle, store: MediaStore, filters: FilterSet)
    throws -> (shown: Statistic, summary: StatisticSummary) {
    let statistics = Statistics(store: store)
    let histogram = try statistics.monthHistogram(filters: filters)
    let byMonth = statistic.fillsYearGaps && (filters.dateRange?.showsMonths(in: histogram) ?? false)
    let dimension = byMonth ? Dimension.month : statistic.dimension(lens: nil)
    let groups = try statistics.groupedCounts(dimension, measure: statistic.measure, filters: filters)
    let shown = byMonth ? statistic.byMonth() : statistic
    var timeAxis: TimeAxis?
    if statistic.fillsYearGaps, let range = filters.dateRange, let start = histogram.start {
        timeAxis = TimeAxis(start: start, months: byMonth ? range.resolved(in: histogram) : nil)
    }
    let counted = byMonth ? shown : shown.withDimension(dimension)
    return (shown, StatisticSummary(groups: groups, statistic: counted, chart: chart, timeAxis: timeAxis))
}

/// Photos inside `range`, counted directly from the items: dated 1975 or later and within the months.
private func directCount(store: MediaStore, sourceId: Int64, range: DateRange?) throws -> Int {
    let photos = try store.items(inSource: sourceId).filter { $0.kind == .photo }
    guard let range else { return photos.count }
    return photos.filter { item in
        guard let date = item.captureDate, let found = Month(key: String(date.prefix(7))), found.year >= 1975 else { return false }
        return (range.first.map { found >= $0 } ?? true) && (range.last.map { found <= $0 } ?? true)
    }.count
}

@Suite struct ShareCardTests {
    let store: MediaStore
    let sampleId: Int64

    init() throws {
        store = try MediaStore.inMemory()
        sampleId = try store.importSource(SampleSource()).sourceId
    }

    /// Every statistic, in every style it can be drawn in, with and without a
    /// range (a long one, and one short enough for Years by month).
    @Test(arguments: [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                      DateRange(first: month("2022-01"), last: month("2023-06"))])
    func numbersEqualTheScreens(range: DateRange?) throws {
        let filters = FilterSet(sourceIds: [sampleId], dateRange: range)
        let histogram = try Statistics(store: store).monthHistogram(filters: filters)
        for statistic in Statistic.standard {
            for chart in statistic.charts {
                let (shown, summary) = try screenSummary(statistic, chart: chart, store: store, filters: filters)
                let card = ShareCard(statistic: shown, summary: summary,
                                     span: ShareCard.span(of: range, in: histogram), isRange: range != nil, isSample: true)
                let what = "\(statistic.id) \(chart) \(range.map { "\($0)" } ?? "all time")"
                #expect(card.total == summary.total, "\(what)")
                #expect(card.chartRows == summary.chartRows, "\(what)")
                // M17-00: the count on the card is the total the shares are of, the pie's centre.
                #expect(card.context.contains("\(summary.total.formatted()) photos"), "\(what): \(card.context)")
                #expect(card.headline == shown.headline)
                #expect(card.texts.allSatisfy { !$0.contains(statistic.unknownLabel) }, "\(what)")
                if statistic.fillsYearGaps {
                    // A timeline lists its six largest, with no "Smaller items".
                    #expect(card.rows.count <= ShareCard.rowLimit, "\(what)")
                    #expect(card.rows.allSatisfy { !$0.isOther }, "\(what)")
                    #expect(card.rows.map(\.value) == card.rows.map(\.value).sorted(by: >), "\(what)")
                    for cardRow in card.rows { #expect(summary.listRows.contains(cardRow), "\(what) \(cardRow.key)") }
                    let named = summary.listRows.filter { !$0.isOther }.map(\.value).sorted(by: >)
                    #expect(card.rows.map(\.value) == Array(named.prefix(ShareCard.rowLimit)), "\(what)")
                } else {
                    #expect(card.rows.reduce(0) { $0 + $1.value } == summary.total, "\(what)")
                    #expect(card.rows.count <= ShareCard.rowLimit + 1, "\(what)")
                    // The rows the card names are the list's rows, in the list's order, with the same counts and shares.
                    // M33-00d: but Apertures' card lists whole stops (`ApertureCardTests`).
                    for (index, cardRow) in card.rows.enumerated() where !cardRow.isOther && !["apertures", "stopsDown"].contains(statistic.id) {
                        #expect(cardRow == summary.listRows[index], "\(what) row \(index)")
                    }
                }
            }
        }
    }

    /// M17-00: photos with no value for the statistic (no camera, no country) are
    /// not in its shares, so they are not in the card's count either.
    @Test func theCountLeavesOutPhotosTheChartDoesNot() throws {
        let filters = FilterSet(sourceIds: [sampleId])
        let histogram = try Statistics(store: store).monthHistogram(filters: filters)
        let all = try directCount(store: store, sourceId: sampleId, range: nil)
        let brands = Statistic.standard.first { $0.id == "brands" }!
        let (shown, summary) = try screenSummary(brands, chart: .pie, store: store, filters: filters)
        #expect(summary.total < all)
        let card = ShareCard(statistic: shown, summary: summary, span: ShareCard.span(of: nil, in: histogram),
                             isRange: false, isSample: true)
        #expect(card.context.hasPrefix("Sample library · \(summary.total.formatted()) photos · "), "\(card.context)")
        #expect(!card.context.contains(all.formatted()))
    }

    @Test func sixRowsThenSmallerItems() {
        let total = (1...10).map { 100 - $0 }.reduce(0, +)
        let list = (1...10).map { row("r\($0)", 100 - $0, total: total) }
        let rows = ShareCard.rows(from: list, total: total)
        #expect(rows.map(\.key) == ["r1", "r2", "r3", "r4", "r5", "r6", SummaryRow.otherKey])
        #expect(rows.last?.label == "Smaller items")
        #expect(rows.last?.value == (7...10).map { 100 - $0 }.reduce(0, +))
        #expect(rows.last?.share == Double(rows.last!.value) / Double(total))
        #expect(rows.reduce(0) { $0 + $1.value } == total)
    }

    @Test func aSeventhRowAloneKeepsItsName() {
        let list = (1...7).map { row("r\($0)", 10, total: 70) }
        #expect(ShareCard.rows(from: list, total: 70).map(\.key) == list.map(\.key))
    }

    @Test func theListsOwnSmallerItemsStays() {
        let list = (1...6).map { row("r\($0)", 10, total: 75) } + [row(SummaryRow.otherKey, 15, total: 75)]
        #expect(ShareCard.rows(from: list, total: 75) == list)
        // Seven named rows and the list's own fold: six, and the rest together.
        let longer = (1...7).map { row("r\($0)", 10, total: 85) } + [row(SummaryRow.otherKey, 15, total: 85)]
        let rows = ShareCard.rows(from: longer, total: 85)
        #expect(rows.count == 7)
        #expect(rows.last?.isOther == true)
        #expect(rows.last?.value == 25)
    }

    @Test func contextLine() {
        // A stray 2009 photo that Years folds into "Earlier": its axis starts at 2016.
        let histogram = MonthHistogram(counts: [month("2009-05"): 3, month("2016-01"): 10, month("2025-11"): 4],
                                       start: month("2016-01"), end: month("2025-11"), earlier: 3, undated: 2)
        let years = Statistic.standard.first { $0.id == "years" }!
        func summary(_ total: Int) -> StatisticSummary {
            StatisticSummary(groups: [GroupCount(key: "2016", value: Double(total), isUnknown: false)], statistic: years, chart: .bar)
        }
        func context(_ range: DateRange?, count: Int = 4_212, sample: Bool = false, partial: Bool = false) -> String {
            ShareCard(statistic: years, summary: summary(count), span: ShareCard.span(of: range, in: histogram),
                      isRange: range != nil, isSample: sample, isPartial: partial).context
        }
        // All time: from the first year on the Years axis, not from a stray older date.
        #expect(context(nil) == "4,212 photos · 2016 – 2025")
        #expect(context(DateRange(first: month("2019-03"), last: month("2021-08"))) == "4,212 photos · MAR 2019 – AUG 2021")
        // Open ends read as on the band: an open start includes Earlier, so it reads from the oldest photo.
        #expect(context(DateRange(first: month("2019-03"), last: nil)) == "4,212 photos · MAR 2019 – NOV 2025")
        #expect(context(DateRange(first: nil, last: month("2019-03"))) == "4,212 photos · MAY 2009 – MAR 2019")
        #expect(context(DateRange(first: month("2019-03"), last: month("2019-03"))) == "4,212 photos · MAR 2019")
        #expect(context(nil, count: 1) == "1 photo · 2016 – 2025")
        #expect(context(nil, sample: true) == "Sample library · 4,212 photos · 2016 – 2025")
        #expect(context(nil, partial: true) == "4,212 photos so far · 2016 – 2025")
        // One year only.
        let one = MonthHistogram(counts: [month("2021-02"): 3], start: month("2021-01"), end: month("2021-02"), earlier: 0, undated: 0)
        #expect(ShareCard(statistic: years, summary: summary(3), span: ShareCard.span(of: nil, in: one),
                          isRange: false, isSample: false).context == "3 photos · 2021")
        // Nothing dated: the count alone.
        #expect(ShareCard(statistic: years, summary: summary(3), span: nil, isRange: false, isSample: false).context
                == "3 photos")
    }

    /// M17-00: Years and Years by month list their six largest and stop; no "Smaller items".
    @Test func timelinesListTheSixLargest() {
        let years = Statistic.standard.first { $0.id == "years" }!
        let values = [5, 40, 12, 33, 8, 21, 17, 2, 29]
        let groups = values.enumerated().map { GroupCount(key: String(2016 + $0.offset), value: Double($0.element), isUnknown: false) }
        for statistic in [years, years.byMonth()] where statistic.fillsYearGaps {
            let summary = StatisticSummary(groups: groups, statistic: years, chart: .bar)
            let card = ShareCard(statistic: statistic, summary: summary, span: nil, isRange: false, isSample: false)
            #expect(card.rows.map(\.value) == [40, 33, 29, 21, 17, 12])
            #expect(card.rows.map(\.key) == ["2017", "2019", "2024", "2021", "2022", "2018"])
            #expect(card.rows.allSatisfy { !$0.isOther })
            // The shares are still of the whole chart.
            #expect(card.rows.first?.share == 40.0 / Double(values.reduce(0, +)))
        }
    }

    /// A folder can be called anything; its name, and unknown or undated counts, are never on the card.
    @Test func neverTheSourceNameOrUnknowns() throws {
        func photo(_ id: String, _ date: String?, model: String?) -> MediaItem {
            var item = MediaItem(sourceItemId: id, kind: .photo)
            item.captureDate = date
            item.makeRaw = model == nil ? nil : "FUJIFILM"
            item.modelRaw = model
            return item
        }
        let items = (0..<30).map { photo("\($0)", "2021-0\(1 + $0 % 9)-10T10:00:00", model: $0 % 3 == 0 ? nil : "X-T\($0 % 5)") }
            + [photo("u1", nil, model: "X-T3"), photo("u2", nil, model: nil)]
        let id = try store.importSource(ListSource(location: "/Users/someone/Pictures/Dana wedding", items: items)).sourceId
        let name = "Dana wedding"
        for range in [nil, DateRange(first: month("2021-02"), last: month("2021-05"))] {
            let filters = FilterSet(sourceIds: [id], dateRange: range)
            let histogram = try Statistics(store: store).monthHistogram(filters: filters)
            for statistic in Statistic.standard {
                let (shown, summary) = try screenSummary(statistic, chart: statistic.defaultChart, store: store, filters: filters)
                let card = ShareCard(statistic: shown, summary: summary,
                                     span: ShareCard.span(of: range, in: histogram), isRange: range != nil, isSample: false)
                for text in card.texts {
                    #expect(!text.contains(name) && !text.contains("Dana") && !text.contains("/Users"), "\(statistic.id): \(text)")
                    #expect(!text.contains("Unknown") && !text.contains("Undated") && !text.contains("undated"), "\(statistic.id): \(text)")
                }
            }
        }
    }

    @Test func focalLengthsNamesThePickedLens() throws {
        let focal = Statistic.standard.first { $0.id == "focalLengths" }!
        let lens = "XF18-55mmF2.8-4 R LM OIS"
        let filters = FilterSet(sourceIds: [sampleId], lens: lens)
        let groups = try Statistics(store: store).groupedCounts(focal.dimension(lens: lens), filters: filters)
        let summary = StatisticSummary(groups: groups, statistic: focal.withDimension(focal.dimension(lens: lens)), chart: .bar)
        let card = ShareCard(statistic: focal, summary: summary, span: nil, isRange: false, isSample: true, lens: lens)
        #expect(card.lens == lens)
        // The count is the lens's photos, not the source's (M17-00).
        #expect(card.context == "Sample library · \(summary.total.formatted()) photos")
        #expect(card.texts.contains(lens))
        #expect(card.total == summary.total && card.total > 0)
    }
}

/// M19-02: the card's layout is chosen from the statistic, in one place: the
/// tall chart panel (layout B) for the timelines, Years and Years by month;
/// the standard layout for every other card.
@Suite struct ShareCardLayoutTests {
    @Test(arguments: [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                      DateRange(first: month("2022-01"), last: month("2023-06"))])
    func timelinesUseTheTallPanel(range: DateRange?) throws {
        let store = try MediaStore.inMemory()
        let sampleId = try store.importSource(SampleSource()).sourceId
        let filters = FilterSet(sourceIds: [sampleId], dateRange: range)
        var seen: Set<String> = []
        for statistic in Statistic.standard {
            for chart in statistic.charts {
                let (shown, summary) = try screenSummary(statistic, chart: chart, store: store, filters: filters)
                let card = ShareCard(statistic: shown, summary: summary, span: nil, isRange: range != nil, isSample: true)
                // M32-05: Apertures takes the tall panel too.
                let tall = ["years", "apertures", "stopsDown"].contains(statistic.id)
                #expect(card.layout == (tall ? .tallPanel : .standard), "\(shown.headline) \(chart)")
                seen.insert(shown.headline)
            }
        }
        // The short range draws Years by month, headed "Month".
        #expect(seen.contains(range == nil ? "Year" : range!.last == month("2023-06") ? "Month" : "Year"))
    }

    @Test func theLayoutIsTheStatistics() {
        for statistic in Statistic.standard + [Statistic.standard.first { $0.id == "years" }!.byMonth()] {
            #expect(ShareCard.Layout(for: statistic) == (statistic.fillsYearGaps || ["apertures", "stopsDown"].contains(statistic.id) ? .tallPanel : .standard),
                    "\(statistic.headline)")
        }
    }
}

/// M20-06: the split on the share image. The context line names it, the rows carry
/// their strip and "mostly" line, and every number agrees with every other.
@Suite struct SplitShareCardTests {
    @Test(arguments: [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                      DateRange(first: month("2022-01"), last: month("2023-06"))])
    func everyNumberAgrees(range: DateRange?) throws {
        let store = try MediaStore.inMemory()
        let sampleId = try store.importSource(SampleSource()).sourceId
        let filters = FilterSet(sourceIds: [sampleId], dateRange: range)
        let statistics = Statistics(store: store)
        let histogram = try statistics.monthHistogram(filters: filters)
        for statistic in Statistic.standard {
            for split in statistic.splits {
                let what = "\(statistic.id) by \(split.id)"
                let (shown, summary) = try screenSummary(statistic, chart: .bar, store: store, filters: filters)
                let dimension = shown.dimension.id == Dimension.month.id ? Dimension.month : statistic.dimension(lens: nil)
                let counts = try statistics.splitCounts(dimension, by: split.dimension, measure: statistic.measure, filters: filters)
                let order = try statistics.seriesOrder(statistic.dimension, by: split.dimension, filters: filters)
                let counted = shown.dimension.id == Dimension.month.id ? shown : shown.withDimension(dimension)
                let splitSummary = SplitSummary(statistic: counted, summary: summary, counts: counts, order: order, split: split)
                let card = ShareCard(statistic: shown, summary: summary, span: ShareCard.span(of: range, in: histogram),
                                     isRange: range != nil, isSample: true, split: split)
                #expect(card.context.hasSuffix(" · Split by \(split.name)"), "\(what): \(card.context)")
                #expect(card.texts.contains { $0.contains("Split by \(split.name)") })
                // The bars add up to the count in the context line, and each bar's segments to the bar.
                #expect(card.chartRows.reduce(0) { $0 + $1.value } == card.total, "\(what)")
                #expect(card.context.contains(card.total.formatted()), "\(what)")
                for row in card.chartRows {
                    #expect(splitSummary.segments(for: row).reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                }
                // Each row's strip adds up to its count; the fold's is the sum of what it folds.
                for row in card.rows {
                    let keys = row.key == SummaryRow.otherKey && !card.foldedKeys.isEmpty ? card.foldedKeys : [row.key]
                    let strip = splitSummary.listSegments(combining: keys)
                    #expect(strip.reduce(0) { $0 + $1.value } == row.value, "\(what): \(row.label)")
                    let mostly = splitSummary.mostly(combining: keys)
                    #expect(row.value == 0 || mostly != nil, "\(what): \(row.label)")
                    if let mostly { #expect(mostly.value <= row.value, "\(what): \(row.label)") }
                }
                // The folded keys are the list rows the card does not show on their own, of the list
                // as 1.3.0 folds it (M28-01: the screen's list no longer folds one item; a card does).
                let folds = !statistic.fillsYearGaps && summary.cardListRows.count > ShareCard.rowLimit + 1
                #expect(card.foldedKeys == (folds ? summary.cardListRows.dropFirst(ShareCard.rowLimit).map(\.key) : []), "\(what)")
            }
        }
    }

    /// A card with no split says nothing of one.
    @Test func noSplitNoMention() throws {
        let store = try MediaStore.inMemory()
        let sampleId = try store.importSource(SampleSource()).sourceId
        let filters = FilterSet(sourceIds: [sampleId])
        let histogram = try Statistics(store: store).monthHistogram(filters: filters)
        let (shown, summary) = try screenSummary(Statistic.standard[1], chart: .bar, store: store, filters: filters)
        let card = ShareCard(statistic: shown, summary: summary, span: ShareCard.span(of: nil, in: histogram), isRange: false, isSample: true)
        #expect(!card.context.contains("Split"))
    }
}

