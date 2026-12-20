import Foundation
import Testing
@testable import AsterCore

/// M25-01: saved views. A name and the choices on screen, by id: the statistic, its
/// remembered chart kind, its split, the date range and, on Focal lengths, the lens. No
/// source. Kept in the app's settings under `savedViews`.
private func month(_ key: String) -> Month { Month(key: key)! }

private func view(_ name: String = "", _ statistic: String, kind: ChartStyle? = .bar, split: String? = nil,
                  range: DateRange? = nil, lens: String? = nil) -> SavedView {
    SavedView(name: name, statistic: statistic, chartKind: kind, split: split, range: range, lens: lens)
}

/// A track from January 2016 to the newest photo in `end`, its oldest photo in `oldest`.
private func track(oldest: String = "2016-01", end: String = "2025-11") -> MonthHistogram {
    MonthHistogram(counts: [month(oldest): 3, month(end): 5], start: month("2016-01"), end: month(end), earlier: 0, undated: 0)
}

@Suite struct SavedViewTests {
    @Test func theLensIsHeldOnlyOnFocalLengths() {
        #expect(view("a", "focalLengths", lens: "XF 23mm F2").lens == "XF 23mm F2")
        #expect(view("a", "cameras", lens: "XF 23mm F2").lens == nil)
    }

    @Test func aMatchNeedsEveryPart() {
        let range = DateRange(first: month("2019-01"), last: month("2023-12"))
        let saved = view("Cameras by Lens", "cameras", kind: .overTime, split: "lensName", range: range)
        let state = view("", "cameras", kind: .overTime, split: "lensName", range: range)
        #expect(saved.matches(state))
        #expect(!saved.matches(view("", "lenses", kind: .overTime, split: "lensName", range: range)))
        #expect(!saved.matches(view("", "cameras", kind: .bar, split: "lensName", range: range)))
        #expect(!saved.matches(view("", "cameras", kind: .overTime, split: "country", range: range)))
        #expect(!saved.matches(view("", "cameras", kind: .overTime, split: nil, range: range)))
        #expect(!saved.matches(view("", "cameras", kind: .overTime, split: "lensName", range: nil)))
        #expect(!saved.matches(view("", "cameras", kind: .overTime, split: "lensName",
                                    range: DateRange(first: month("2019-01"), last: nil))))
        // The name is not a choice.
        #expect(view("x", "brands").matches(view("y", "brands")))
        // The lens, on Focal lengths.
        #expect(view("", "focalLengths", lens: "XF 23mm F2").matches(view("", "focalLengths", lens: "XF 23mm F2")))
        #expect(!view("", "focalLengths", lens: "XF 23mm F2").matches(view("", "focalLengths", lens: nil)))
    }

    @Test func suggestedNames() {
        let histogram = track()
        #expect(view("", "brands", kind: .pie).suggestedName(in: histogram) == "Brands")
        #expect(view("", "brands", kind: .bar).suggestedName(in: histogram) == "Brands")
        #expect(view("", "cameras", split: "lensName").suggestedName(in: histogram) == "Cameras by Lens")
        // With a split on, the chart is bars whatever kind is remembered: the split names it.
        #expect(view("", "cameras", kind: .overTime, split: "lensName").suggestedName(in: histogram) == "Cameras by Lens")
        #expect(view("", "lenses", kind: .overTime).suggestedName(in: histogram) == "Lenses over time")
        #expect(view("", "cameras", split: "lensName", range: DateRange(first: month("2019-01"), last: month("2023-12")))
            .suggestedName(in: histogram) == "Cameras by Lens · 2019 – 2023")
        #expect(view("", "years", range: DateRange(first: month("2024-03"), last: month("2025-01")))
            .suggestedName(in: histogram) == "Years · MAR 2024 – JAN 2025")
        #expect(view("", "focalLengths", lens: "XF 23mm F2").suggestedName(in: histogram) == "Focal lengths · XF 23mm F2")
        // Open ends read as the band reads them: the oldest photo's month, the newest's.
        #expect(view("", "brands", range: DateRange(first: nil, last: month("2020-06")))
            .suggestedName(in: track(oldest: "2014-05")) == "Brands · MAY 2014 – JUN 2020")
        #expect(view("", "brands", range: DateRange(first: month("2019-01"), last: nil))
            .suggestedName(in: track(end: "2025-12")) == "Brands · 2019 – 2025")
        // One year, one month.
        #expect(view("", "brands", range: DateRange(first: month("2021-01"), last: month("2021-12")))
            .suggestedName(in: histogram) == "Brands · 2021")
        #expect(view("", "brands", range: DateRange(first: month("2021-04"), last: month("2021-04")))
            .suggestedName(in: histogram) == "Brands · APR 2021")
    }

    /// M25-03: the sheet's line under the name says in words what will be kept.
    @Test func whatWillBeKept() {
        let histogram = track()
        let range = DateRange(first: month("2019-01"), last: month("2023-12"))
        #expect(view("", "cameras", kind: .bar, split: "lensName", range: range).keptLine(in: histogram)
            == "Cameras · split by Lens · 2019 – 2023")
        #expect(view("", "brands", kind: .pie).keptLine(in: histogram) == "Brands · Pie · All time")
        // M26-00d: with a split the line names no kind, since the chart is bars whatever kind
        // is remembered; the view still holds the remembered kind.
        let split = view("", "cameras", kind: .pie, split: "focalRange")
        #expect(split.keptLine(in: histogram) == "Cameras · split by Focal range · All time")
        #expect(split.chartKind == .pie)
        #expect(view("", "cameras", kind: .overTime, split: "country").keptLine(in: histogram)
            == "Cameras · split by Country · All time")
        #expect(view("", "cameras", kind: .overTime).keptLine(in: histogram) == "Cameras · Over time · All time")
        #expect(view("", "focalLengths", kind: .bar, range: DateRange(first: month("2024-03"), last: month("2025-01")), lens: "XF 23mm F2")
            .keptLine(in: histogram) == "Focal lengths · Bars · XF 23mm F2 · MAR 2024 – JAN 2025")
        #expect(view("", "years", kind: nil).keptLine(in: histogram) == "Years · All time")
    }

    /// Longer than 40 characters: the range goes first, then the split.
    @Test func aLongSuggestionLosesTheRangeThenTheSplit() {
        let histogram = track()
        let range = DateRange(first: month("2019-03"), last: month("2023-08"))
        let long = view("", "phoneCameras", split: "country", range: range)
        // "Phone cameras by Country · MAR 2019 – AUG 2023" is 46.
        #expect(long.suggestedName(in: histogram) == "Phone cameras by Country")
        let lens = view("", "focalLengths", range: range, lens: "FE 70-200mm F2.8 GM OSS II with 1.4x Teleconverter")
        let name = lens.suggestedName(in: histogram)
        #expect(name.count <= SavedViews.nameLimit)
        #expect(name.hasPrefix("Focal lengths · FE 70-200mm"))
        for statistic in Statistic.standard {
            for split in [nil] + statistic.splits.map(\.id) {
                for kind in statistic.charts {
                    let name = view("", statistic.id, kind: kind, split: split, range: range).suggestedName(in: histogram)
                    #expect(!name.isEmpty && name.count <= SavedViews.nameLimit, "\(name)")
                }
            }
        }
    }
}

@Suite struct SavedViewsTests {
    @Test func savedInOrderAndNamesAreCleaned() {
        var views = SavedViews()
        #expect(views.save(view("", "brands"), as: "  Brands  ") == .added)
        #expect(views.save(view("", "cameras"), as: "Cameras") == .added)
        #expect(views.views.map(\.name) == ["Brands", "Cameras"])
        let long = String(repeating: "x", count: 50)
        #expect(views.save(view("", "lenses"), as: long) == .added)
        #expect(views.views.last?.name == String(repeating: "x", count: 40))
        #expect(SavedViews.cleanName("  \(String(repeating: "y", count: 39)) z") == String(repeating: "y", count: 39))
    }

    @Test func anEmptyNameIsRefused() {
        var views = SavedViews()
        #expect(views.save(view("", "brands"), as: "") == .refused)
        #expect(views.save(view("", "brands"), as: "   ") == .refused)
        #expect(views.views.isEmpty)
    }

    /// Unique ignoring capitals and spaces at either end; saving under a name that exists
    /// replaces that view in its place.
    @Test func anExistingNameIsReplacedInItsPlace() {
        var views = SavedViews()
        views.save(view("", "brands"), as: "Mine")
        views.save(view("", "cameras"), as: "Other")
        #expect(views.contains(named: " MINE "))
        #expect(views.save(view("", "lenses", kind: .overTime), as: " mine") == .replaced)
        #expect(views.views.count == 2)
        #expect(views.views[0].name == "mine" && views.views[0].statistic == "lenses" && views.views[0].chartKind == .overTime)
        #expect(views.views[1].name == "Other")
    }

    @Test func atMostTwenty() {
        var views = SavedViews()
        for index in 1...20 { #expect(views.save(view("", "brands"), as: "View \(index)") == .added) }
        #expect(views.isFull)
        #expect(views.save(view("", "brands"), as: "View 21") == .refused)
        #expect(views.views.count == 20)
        // Replacing is still allowed at twenty.
        #expect(views.save(view("", "cameras"), as: "view 3") == .replaced)
        #expect(views.views[2].statistic == "cameras")
        views.remove(named: "VIEW 3")
        #expect(views.views.count == 19 && !views.contains(named: "View 3"))
        #expect(!views.isFull)
    }

    @Test func theTickGoesToTheFirstMatch() {
        var views = SavedViews()
        views.save(view("", "brands"), as: "A")
        views.save(view("", "cameras", split: "lensName"), as: "B")
        views.save(view("", "cameras", split: "lensName"), as: "C")
        #expect(views.matching(view("", "cameras", split: "lensName"))?.name == "B")
        #expect(views.matching(view("", "cameras")) == nil)
    }
}

@Suite struct SavedViewMemoryTests {
    let defaults: UserDefaults
    let suite: String

    init() {
        suite = "SavedViewMemoryTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    /// Every part survives a round trip, each kind, each split, open and closed ends, a lens.
    @Test func everyPartSurvivesARoundTrip() {
        let ranges: [DateRange?] = [nil, DateRange(first: month("2019-03"), last: month("2021-08")),
                                    DateRange(first: nil, last: month("2015-12")), DateRange(first: month("2020-01"), last: nil)]
        // Each statistic, each kind, splits, open and closed ends, and the lens.
        var views = SavedViews()
        let all: [SavedView] = [
            view("", "brands", kind: .pie, split: nil, range: ranges[1]),
            view("", "cameras", kind: .overTime, split: "lensName", range: ranges[2]),
            view("", "phoneCameras", kind: .bar, split: "camera", range: ranges[3]),
            view("", "lenses", kind: .overTime, split: "camera"),
            view("", "focalRanges", kind: .pie, split: "country"),
            view("", "focalLengths", kind: .bar, lens: "XF 23mm F2"),
            view("", "focalLengths", kind: .bar, range: ranges[1]),
            view("", "years", kind: .bar, split: "brand", range: DateRange(first: month("2024-03"), last: month("2025-01"))),
            view("", "countries", kind: .bar, split: "lensName"),
            view("", "brands", kind: nil),
        ]
        for (index, item) in all.enumerated() { views.save(item, as: "Ünïcode · view \(index) “quoted”") }
        let memory = SavedViewMemory(defaults: defaults)
        memory.save(views)
        let read = SavedViewMemory(defaults: UserDefaults(suiteName: suite)!).load()
        #expect(read == views)
        #expect(read.views.count == all.count)
        for (saved, original) in zip(read.views, all) {
            #expect(saved.matches(original) && saved.chartKind == original.chartKind && saved.lens == original.lens)
        }
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func keptUnderOneKey() {
        var views = SavedViews()
        views.save(view("", "brands"), as: "Brands")
        SavedViewMemory(defaults: defaults).save(views)
        #expect(defaults.object(forKey: "savedViews") != nil)
        #expect(SavedViewMemory.key == "savedViews")
        // None saved: nothing stored.
        SavedViewMemory(defaults: defaults).save(SavedViews())
        #expect(SavedViewMemory(defaults: defaults).load().views.isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }

    /// An unknown statistic drops the view; an unknown kind, split or lens is read as none
    /// for that part and the rest is kept; data that cannot be read gives no views.
    @Test func readingIsForgiving() throws {
        let json = """
            [
              {"name": "Gone", "statistic": "shutterSpeeds", "chartKind": "bar"},
              {"name": "Odd kind", "statistic": "cameras", "chartKind": "radar", "split": "lensName", "first": "2019-03"},
              {"name": "Odd split", "statistic": "cameras", "chartKind": "pie", "split": "aperture"},
              {"name": "Odd lens", "statistic": "focalLengths", "chartKind": "bar", "lens": 42},
              {"name": "Lens elsewhere", "statistic": "brands", "lens": "XF 23mm F2"},
              {"name": "Odd range", "statistic": "brands", "first": "2019-13", "last": "2020-01"},
              {"statistic": "brands"},
              {"name": "  ", "statistic": "brands"},
              "not a view",
              {"name": "odd kind", "statistic": "lenses"}
            ]
            """
        defaults.set(Data(json.utf8), forKey: "savedViews")
        let views = SavedViewMemory(defaults: defaults).load().views
        #expect(views.map(\.name) == ["Odd kind", "Odd split", "Odd lens", "Lens elsewhere", "Odd range"])
        #expect(views[0].chartKind == nil && views[0].split == "lensName" && views[0].range == DateRange(first: month("2019-03"), last: nil))
        #expect(views[1].chartKind == .pie && views[1].split == nil)
        #expect(views[2].lens == nil && views[2].statistic == "focalLengths")
        #expect(views[3].lens == nil)
        #expect(views[4].range == nil)

        for unreadable: Any in [Data("not json".utf8), Data("{\"a\": 1}".utf8), "a string", 42] {
            defaults.set(unreadable, forKey: "savedViews")
            #expect(SavedViewMemory(defaults: defaults).load().views.isEmpty)
        }
        defaults.removePersistentDomain(forName: suite)
    }

    /// More than twenty stored (by an older or newer app): the first twenty are kept.
    @Test func readingKeepsTheFirstTwenty() throws {
        let items = (1...25).map { ["name": "V\($0)", "statistic": "brands"] }
        defaults.set(try JSONSerialization.data(withJSONObject: items), forKey: "savedViews")
        let views = SavedViewMemory(defaults: defaults).load().views
        #expect(views.count == 20 && views.first?.name == "V1" && views.last?.name == "V20")
        defaults.removePersistentDomain(forName: suite)
    }
}
