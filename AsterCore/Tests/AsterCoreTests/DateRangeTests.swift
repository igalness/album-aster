import Foundation
import Testing
@testable import AsterCore

/// M14-02: the date range is one more field on `FilterSet`, honoured by every
/// query that takes one.
private func counts(_ groups: [GroupCount]) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
}

private func photo(_ id: String, _ date: String?, model: String = "NIKON D500", lens: String? = nil,
                   focal: Double? = nil, focal35: Double? = nil) -> MediaItem {
    var item = MediaItem(sourceItemId: id, kind: .photo)
    item.captureDate = date
    item.makeRaw = "NIKON CORPORATION"
    item.modelRaw = model
    item.lens = lens
    item.focalLength = focal
    item.focalLength35 = focal35
    return item
}

private func month(_ key: String) -> Month { Month(key: key)! }

// MARK: months

@Suite struct MonthTests {
    @Test func keysRoundTrip() {
        #expect(Month(year: 2019, month: 3).key == "2019-03")
        #expect(Month(key: "2019-03") == Month(year: 2019, month: 3))
        #expect(Month(key: "2019-12")?.month == 12)
        #expect(Month(key: "2019-13") == nil)
        #expect(Month(key: "2019-00") == nil)
        #expect(Month(key: "19-03") == nil)
    }

    @Test func monthsCountAcrossYears() {
        #expect(month("2019-11").advanced(by: 3) == month("2020-02"))
        #expect(month("2019-01").distance(to: month("2020-12")) == 23)
        #expect(Array(month("2019-11")...month("2020-02")).map(\.key) == ["2019-11", "2019-12", "2020-01", "2020-02"])
    }

    @Test func labels() {
        #expect(month("2019-03").shortLabel == "MAR 19")
        #expect(month("2021-08").longLabel == "AUG 2021")
        #expect(month("2021-08").spokenLabel == "August 2021")
    }

    @Test func storesAsItsKey() throws {
        let range = DateRange(first: month("2019-03"), last: nil)
        let data = try JSONEncoder().encode(range)
        #expect(String(decoding: data, as: UTF8.self) == #"{"first":"2019-03"}"#)
        #expect(try JSONDecoder().decode(DateRange.self, from: data) == range)
    }
}

// MARK: the filter on every query

@Suite struct DateRangeFilterTests {
    let store: MediaStore
    let sourceId: Int64

    init() throws {
        store = try MediaStore.inMemory()
        sourceId = try store.importSource(ListSource(location: "range", items: [
            photo("a", "1990-06-01T10:00:00"),
            photo("b", "2018-12-31T23:59:59", lens: "50mm F1.8", focal: 50, focal35: 75),
            photo("c", "2019-01-01T00:00:00", lens: "50mm F1.8", focal: 50, focal35: 75),
            photo("d", "2019-03-15T12:00:00", model: "NIKON D610", lens: "50mm F1.8", focal: 50, focal35: 50),
            photo("e", "2019-03-20T12:00:00", lens: "18-55mm", focal: 18, focal35: 27),
            photo("f", "2020-07-04T09:00:00", lens: "18-55mm", focal: 55, focal35: 82),
            photo("g", nil, lens: "18-55mm", focal: 35, focal35: 52),
            photo("h", "0000-00-00T00:00:00"),
            photo("i", "2020-07-31T09:00:00", lens: "50mm F1.8", focal: 50, focal35: 75),
        ] + (0..<400).map { photo("bulk\($0)", "2019-0\(1 + $0 % 9)-10T10:00:00") })).sourceId
    }

    private var statistics: Statistics { Statistics(store: store) }
    private func filters(_ first: String?, _ last: String?) -> FilterSet {
        FilterSet(sourceIds: [sourceId], dateRange: DateRange(first: first.map(month), last: last.map(month)))
    }

    @Test func noRangeIsNoDateCondition() throws {
        let plain = try statistics.groupedCounts(.year, filters: FilterSet(sourceIds: [sourceId]))
        let none = try statistics.groupedCounts(.year, filters: FilterSet(sourceIds: [sourceId], dateRange: nil))
        #expect(plain == none)
        #expect(counts(plain)["undated"] == 2)
    }

    @Test func aRangeTakesWholeMonthsAtBothEnds() throws {
        let years = counts(try statistics.groupedCounts(.month, filters: filters("2019-01", "2019-03")))
        #expect(years["2018-12"] == nil)
        #expect(years["2019-01"] == 1 + 45)
        #expect(years["2019-03"] == 2 + 45)
        #expect(years["2019-04"] == nil)
    }

    @Test func undatedPhotosAreOutsideEveryRange() throws {
        for range in [filters(nil, nil), filters(nil, "2020-07"), filters("2019-01", nil), filters("1990-01", "2020-12")] {
            let groups = try statistics.groupedCounts(.year, filters: range)
            #expect(counts(groups)["undated"] == nil)
            #expect(try statistics.groupedCounts(.brand, filters: range).reduce(0) { $0 + Int($1.value) }
                == groups.reduce(0) { $0 + Int($1.value) })
        }
    }

    @Test func openEndsReachTheOldestAndNewest() throws {
        let all = counts(try statistics.groupedCounts(.year, filters: filters(nil, nil)))
        #expect(all["1990"] == 1)
        #expect(all["2020"] == 2)
        let fromNineteen = counts(try statistics.groupedCounts(.year, filters: filters("2019-01", nil)))
        #expect(fromNineteen["1990"] == nil && fromNineteen["2018"] == nil && fromNineteen["2020"] == 2)
    }

    @Test func theLensFilterAndTheRangeCombine() throws {
        var lens = filters("2019-01", "2019-12")
        lens.lens = "50mm F1.8"
        #expect(counts(try statistics.groupedCounts(.focalLength, filters: lens)) == ["50": 2])
    }

    @Test func cropFactorComesFromPhotosInTheRange() throws {
        #expect(try statistics.cropFactor(forLens: "50mm F1.8", filters: filters("2019-03", "2019-03")) == 1)
        #expect(try statistics.cropFactor(forLens: "50mm F1.8", filters: filters("2020-01", nil)) == 1.5)
        #expect(try statistics.cropFactor(forLens: "18-55mm", filters: filters("2021-01", nil)) == nil)
    }

    @Test func lensBrandsHonourTheRange() throws {
        #expect(try statistics.lensBrands(filters: filters("2019-01", nil))["50mm F1.8"] == "Nikon")
        #expect(try statistics.lensBrands(filters: filters("1990-01", "1990-12")).isEmpty)
    }

    @Test func brandOrderIgnoresTheRange() throws {
        // Brand order takes no filters at all: colours hold still whatever the range.
        #expect(try statistics.brandOrder() == ["Nikon"])
    }

    @Test func everyStatisticHonoursTheRange() throws {
        let range = filters("2019-03", "2020-07")
        for statistic in Statistic.standard {
            let all = try statistics.groupedCounts(statistic.dimension(lens: nil), filters: FilterSet(sourceIds: [sourceId]))
            let inRange = try statistics.groupedCounts(statistic.dimension(lens: nil), filters: range)
            let total = { (groups: [GroupCount]) in groups.reduce(0) { $0 + Int($1.value) } }
            #expect(total(all) == 0 || total(inRange) < total(all), "\(statistic.id)")
        }
    }
}

// MARK: a range equals a direct count

@Suite struct DateRangeDirectCountTests {
    /// The sample library, and a second store holding only its photos dated
    /// inside the range, picked in Swift from the dates as stored. Every
    /// statistic over the range must equal the same statistic over the copy.
    @Test(arguments: [("2019-03", "2021-08"), ("2016-01", "2016-01"), ("2020-11", "2022-02")])
    func sampleRangeEqualsAFilteredCopy(first: String, last: String) throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(SampleSource()).sourceId
        let thisYear = Calendar.current.component(.year, from: Date())
        let inside = try store.items(inSource: id).filter { item in
            guard let date = item.captureDate, date.count >= 7, let year = Int(date.prefix(4)), (1975...thisYear).contains(year) else { return false }
            let key = String(date.prefix(7))
            return key >= first && key <= last
        }
        #expect(!inside.isEmpty)
        let copy = try MediaStore.inMemory()
        let copyId = try copy.importSource(ListSource(location: "copy", items: inside)).sourceId

        let range = FilterSet(sourceIds: [id], dateRange: DateRange(first: month(first), last: month(last)))
        // M33-03: not Stops down, whose maxima come from every photo of the store, so a copy
        // holding only some of them may judge a lens otherwise.
        for statistic in Statistic.standard where statistic.id != "stopsDown" {
            let ranged = try Statistics(store: store).groupedCounts(statistic.dimension(lens: nil), filters: range)
            let direct = try Statistics(store: copy).groupedCounts(statistic.dimension(lens: nil), filters: FilterSet(sourceIds: [copyId]))
            #expect(counts(ranged) == counts(direct), "\(statistic.id) \(first)–\(last)")
        }
        let ranged = try Statistics(store: store).groupedCounts(.month, filters: range)
        let direct = try Statistics(store: copy).groupedCounts(.month, filters: FilterSet(sourceIds: [copyId]))
        #expect(counts(ranged) == counts(direct))
    }

    /// With no range, every statistic gives the 1.0.0 numbers, on the fixture and the sample.
    @Test func allTimeEqualsTheNumbersWithoutARange() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        for id in [fixture, sample] {
            for statistic in Statistic.standard {
                for chart in statistic.charts {
                    let before = try Statistics(store: store).groupedCounts(statistic.dimension(lens: nil), filters: FilterSet(sourceIds: [id]))
                    var allTime = FilterSet(sourceIds: [id])
                    allTime.dateRange = nil
                    let after = try Statistics(store: store).groupedCounts(statistic.dimension(lens: nil), filters: allTime)
                    #expect(before == after)
                    #expect(StatisticSummary(groups: before, statistic: statistic, chart: chart)
                        == StatisticSummary(groups: after, statistic: statistic, chart: chart, timeAxis: nil))
                }
            }
        }
        // And the fixture still matches the reference counts.
        let years = counts(try Statistics(store: store).groupedCounts(.year, filters: FilterSet(sourceIds: [fixture])))
        #expect(years == (Fixture.expected["byYear"] as! [String: Any]).mapValues { $0 as! Int })
    }
}

// MARK: the histogram

@Suite struct MonthHistogramTests {
    @Test func photosPerMonthWithEarlierAndUndatedApart() throws {
        let store = try MediaStore.inMemory()
        var items = [photo("old", "1990-06-01T10:00:00"), photo("undated", nil), photo("bad", "0000-00-00T00:00:00")]
        items += (0..<500).map { photo("p\($0)", String(format: "20%02d-%02d-15T10:00:00", 15 + $0 % 5, 1 + $0 % 12)) }
        var video = MediaItem(sourceItemId: "v", kind: .video)
        video.captureDate = "2030-01-01T00:00:00"
        items.append(video)
        let id = try store.importSource(ListSource(location: "h", items: items)).sourceId

        var filters = FilterSet(sourceIds: [id], lens: "anything", dateRange: DateRange(first: month("2016-01"), last: month("2016-02")))
        let histogram = try Statistics(store: store).monthHistogram(filters: filters)
        // Lens and range are ignored: the track never changes while the handles move.
        filters.lens = nil
        filters.dateRange = nil
        #expect(try Statistics(store: store).monthHistogram(filters: filters) == histogram)

        // The years axis folds 1990 into Earlier (one photo of 501, separated by empty years).
        #expect(histogram.start == month("2015-01"))
        #expect(histogram.end == month("2019-12"))
        #expect(histogram.earlier == 1)
        #expect(histogram.undated == 2)
        #expect(histogram.months.count == 60)
        #expect(histogram.count(month("2015-01")) == 9)
        #expect(histogram.months.reduce(0) { $0 + histogram.count($1) } == 500)
        // Months before the track keep their counts, but are not on it.
        #expect(histogram.count(month("1990-06")) == 1)
        #expect(!histogram.months.contains(month("1990-06")))
    }

    @Test func withNothingFoldedTheTrackStartsInJanuaryOfTheFirstYear() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ListSource(location: "h", items: [
            photo("a", "2019-05-01T00:00:00"), photo("b", "2020-02-01T00:00:00"),
        ])).sourceId
        let histogram = try Statistics(store: store).monthHistogram(filters: FilterSet(sourceIds: [id]))
        #expect(histogram.start == month("2019-01"))
        #expect(histogram.end == month("2020-02"))
        #expect(histogram.earlier == 0)
        #expect(histogram.months.count == 14)
    }

    @Test func noDatedPhotosNoTrack() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ListSource(location: "h", items: [photo("a", nil)])).sourceId
        let histogram = try Statistics(store: store).monthHistogram(filters: FilterSet(sourceIds: [id]))
        #expect(histogram.start == nil && histogram.end == nil)
        #expect(histogram.months.isEmpty)
        #expect(histogram.undated == 1)
    }

    @Test func theYearsAxisStartsWhereTheHistogramDoes() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(SampleSource()).sourceId
        let histogram = try Statistics(store: store).monthHistogram(filters: FilterSet(sourceIds: [id]))
        let years = try Statistics(store: store).groupedCounts(.year, filters: FilterSet(sourceIds: [id]))
        let summary = StatisticSummary(groups: years, statistic: Statistic.standard.first { $0.id == "years" }!, chart: .bar)
        let firstBar = summary.chartRows.first { $0.key != SummaryRow.earlierKey }
        #expect(firstBar?.key == String(histogram.start!.year))
        #expect(summary.chartRows.first { $0.key == SummaryRow.earlierKey }?.value ?? 0 == histogram.earlier)
    }
}

// MARK: the band's count from the histogram (M29-00g)

@Suite struct BandCountFromTheHistogramTests {
    /// The photos inside a range, from the month histogram the band already has, are exactly what
    /// the band's own query counts (Years' groups for the range, no lens), for every range: open
    /// ends, ends past the track, one month, years; on the fixture, the sample, both, and an
    /// invented store with dates before 1975, in the future, unreadable and videos.
    @Test func theSameAsTheQuery() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        var items = [photo("old", "1974-12-31T10:00:00"), photo("first", "1975-01-01T00:00:00"), photo("undated", nil),
                     photo("bad", "0000-00-00T00:00:00"), photo("future", "2099-06-01T10:00:00"), photo("year only", "2018")]
        items += (0..<300).map { photo("p\($0)", String(format: "20%02d-%02d-%02dT10:00:00", 10 + $0 % 9, 1 + $0 % 12, 1 + $0 % 28)) }
        var video = MediaItem(sourceItemId: "v", kind: .video)
        video.captureDate = "2016-03-01T00:00:00"
        items.append(video)
        let invented = try store.importSource(ListSource(location: "band", items: items)).sourceId
        let statistics = Statistics(store: store)
        for ids in [[fixture], [sample], [invented], [fixture, sample, invented]] {
            let filters = FilterSet(sourceIds: Set(ids))
            let histogram = try statistics.monthHistogram(filters: filters)
            guard let start = histogram.start, let end = histogram.end else { continue }
            let ranges: [DateRange?] = [
                nil, DateRange(first: start, last: end), DateRange(first: start.advanced(by: 1), last: end),
                DateRange(first: nil, last: start.advanced(by: 14)), DateRange(first: end.advanced(by: -30), last: nil),
                DateRange(first: end.advanced(by: -35), last: end.advanced(by: -12)), DateRange(first: end, last: end),
                DateRange(first: start.advanced(by: -40), last: end.advanced(by: 40)), DateRange(first: month("1975-01"), last: month("2016-03")),
            ]
            for range in ranges {
                var ranged = filters
                ranged.dateRange = range
                ranged.lens = "a lens, which the band's count does not filter by"
                var unlensed = ranged
                unlensed.lens = nil
                let query = try statistics.groupedCounts(.year, filters: unlensed).reduce(0) { $0 + Int($1.value) }
                if let range {
                    #expect(histogram.photos(in: range) == query, "\(ids) \(range)")
                }
            }
        }
    }
}

// MARK: open ends, clamping and the months rule

@Suite struct DateRangeTrackTests {
    /// A track from January 2015 to August 2019, with photos before it.
    let track = MonthHistogram(counts: [:], start: Month(key: "2015-01"), end: Month(key: "2019-08"), earlier: 3, undated: 0)

    @Test func aRangeInsideTheTrackStaysAsItIs() {
        let range = DateRange(first: month("2016-02"), last: month("2017-05"))
        #expect(range.clamped(to: track) == range)
    }

    @Test func monthsOffTheTrackAreClampedToIt() {
        #expect(DateRange(first: month("2012-04"), last: month("2016-01")).clamped(to: track)
            == DateRange(first: month("2015-01"), last: month("2016-01")))
        #expect(DateRange(first: month("2017-01"), last: month("2021-04")).clamped(to: track)
            == DateRange(first: month("2017-01"), last: nil))
        #expect(DateRange(first: month("2020-01"), last: month("2020-06")).clamped(to: track)
            == DateRange(first: month("2019-08"), last: nil))
        #expect(DateRange(first: nil, last: month("2010-01")).clamped(to: track)
            == DateRange(first: nil, last: month("2015-01")))
    }

    @Test func aRangeOverTheWholeTrackIsAllTime() {
        #expect(DateRange(first: nil, last: nil).clamped(to: track) == nil)
        #expect(DateRange(first: nil, last: month("2019-08")).clamped(to: track) == nil)
        // Without photos before the track, its first month is the very start.
        let noEarlier = MonthHistogram(counts: [:], start: track.start, end: track.end, earlier: 0, undated: 0)
        #expect(DateRange(first: month("2015-01"), last: nil).clamped(to: noEarlier) == nil)
        // With them, starting at the first month leaves Earlier out, so it is a range.
        #expect(DateRange(first: month("2015-01"), last: nil).clamped(to: track) == DateRange(first: month("2015-01"), last: nil))
    }

    @Test func anOpenEndStillReachesTheNewestAfterARescan() {
        let range = DateRange(first: month("2018-01"), last: nil)
        let later = MonthHistogram(counts: [:], start: track.start, end: Month(key: "2021-03"), earlier: 3, undated: 0)
        #expect(range.resolved(in: later)?.upperBound == month("2021-03"))
    }

    @Test func noTrackNoRange() {
        let empty = MonthHistogram(counts: [:], start: nil, end: nil, earlier: 0, undated: 4)
        #expect(DateRange(first: month("2018-01"), last: nil).clamped(to: empty) == nil)
    }

    @Test func monthsAtTwentyFourMonthsOrFewer() {
        #expect(DateRange(first: month("2016-01"), last: month("2017-12")).showsMonths(in: track))
        #expect(!DateRange(first: month("2016-01"), last: month("2018-01")).showsMonths(in: track))
        #expect(DateRange(first: month("2017-09"), last: nil).showsMonths(in: track))   // to August 2019: 24
        #expect(!DateRange(first: month("2017-08"), last: nil).showsMonths(in: track))  // 25
        #expect(DateRange(first: nil, last: month("2016-12")).showsMonths(in: track))   // from January 2015: 24
        #expect(DateRange(first: month("2016-01"), last: month("2016-01")).showsMonths(in: track))
        #expect(DateRange(first: nil, last: nil).showsMonths(in: track) == false)
    }
}

// MARK: Years by month

@Suite struct YearsByMonthTests {
    let years = Statistic.standard.first { $0.id == "years" }!

    @Test func theMonthStatistic() {
        let months = years.byMonth()
        #expect(months.dimension.id == Dimension.month.id)
        #expect(months.headline == "Month")
        #expect(months.label(for: "2019-03") == "MAR 19")
        #expect(months.label(for: "undated") == "Undated")
        #expect(months.charts == [.bar])
    }

    @Test func emptyMonthsInTheRangeAreShown() {
        let groups = [GroupCount(key: "2019-03", value: 4, isUnknown: false), GroupCount(key: "2019-06", value: 2, isUnknown: false)]
        let axis = TimeAxis(start: month("2015-01"), months: month("2019-02")...month("2019-07"))
        let summary = StatisticSummary(groups: groups, statistic: years.byMonth(), chart: .bar, timeAxis: axis)
        #expect(summary.chartRows.map(\.key) == ["2019-02", "2019-03", "2019-04", "2019-05", "2019-06", "2019-07"])
        #expect(summary.chartRows.map(\.value) == [0, 4, 0, 0, 2, 0])
        #expect(summary.total == 6)
    }

    @Test func earlierPhotosFoldIntoTheirOwnBarWithAnOpenStart() {
        let groups = [GroupCount(key: "1990-06", value: 1, isUnknown: false), GroupCount(key: "2015-02", value: 4, isUnknown: false)]
        let axis = TimeAxis(start: month("2015-01"), months: month("2015-01")...month("2015-03"))
        let summary = StatisticSummary(groups: groups, statistic: years.byMonth(), chart: .bar, timeAxis: axis)
        #expect(summary.chartRows.map(\.key) == [SummaryRow.earlierKey, "2015-01", "2015-02", "2015-03"])
        #expect(summary.chartRows.first?.value == 1)
        #expect(summary.total == 5)
    }

    @Test func yearsWithARangeFoldOnlyBeforeTheTrack() {
        // 2012 is three photos after an empty year: all time would fold it, but the
        // range starts there, so it keeps its bar. Earlier is what lies before the track.
        let groups = [("2012", 3), ("2014", 400), ("2015", 500)].map { GroupCount(key: $0.0, value: Double($0.1), isUnknown: false) }
        let ranged = StatisticSummary(groups: groups, statistic: years, chart: .bar, timeAxis: TimeAxis(start: month("2012-01")))
        #expect(ranged.chartRows.map(\.key) == ["2012", "2013", "2014", "2015"])
        let allTime = StatisticSummary(groups: groups, statistic: years, chart: .bar)
        #expect(allTime.chartRows.first?.key == SummaryRow.earlierKey)
    }
}
