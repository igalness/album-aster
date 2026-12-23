import Foundation
import Testing
@testable import AsterCore

/// M36-04: what the lens page says. The screen draws these in capitals.
@Suite struct LensPageWordsTests {
    static func rows(_ values: [(String, String, Int)]) -> PageCount {
        let total = values.reduce(0) { $0 + $1.2 }
        return PageCount(rows: values.map { SummaryRow(key: $0.0, label: $0.1, value: $0.2, share: Double($0.2) / Double(max(total, 1))) },
                         total: total, unknown: 0)
    }

    static func item(photos: Int = 61, known: Int = 400, first: String? = "2019-03", last: String? = "2025-11", byMonth: Bool = false,
                     timeline: PageCount? = nil, widest: WidestAperture? = nil, stopsLeft: Int? = nil) -> ItemPage {
        ItemPage(key: "AO 23mm F2", label: "AO 23mm F2", photos: photos, known: known,
                 firstUsed: first.flatMap(Month.init(key:)), lastUsed: last.flatMap(Month.init(key:)),
                 timeline: timeline ?? rows([("2020", "2020", 10), ("2021", "2021", 40), ("2022", "2022", 11)]), byMonth: byMonth,
                 companions: rows([("a", "X-T3", 38), ("b", "X-T5", 23)]),
                 focalLengths: rows([("23", "23 mm", 61)]), apertures: rows([("2", "f/2", 20), ("5.6", "f/5.6", 41)]),
                 widest: widest, stopsLeft: stopsLeft)
    }

    @Test func firstAndLastUse() {
        #expect(Self.item().usedLine == "First used 2019 · last used 2025")
        #expect(Self.item(byMonth: true).usedLine == "First used Mar 2019 · last used Nov 2025")
        #expect(Self.item(first: nil, last: nil).usedLine == nil)
    }

    @Test func theShareIsTheListsShare() {
        #expect(Self.item(known: 399).shareLine == "15.3% of photos with a known lens")
        #expect(Self.item(photos: 1, known: 1).photosNoun == "photo" && Self.item().photosNoun == "photos")
    }

    @Test func widestApertureAndItsSource() {
        #expect(Self.item(widest: WidestAperture(widest: 1.4, narrowest: 1.4, origin: .file)).widestLine == "Widest f/1.4 · from the file")
        #expect(Self.item(widest: WidestAperture(widest: 2.8, narrowest: 4, origin: .name)).widestLine == "Widest f/2.8 – f/4 · from its name")
        #expect(Self.item(widest: WidestAperture(widest: 2, narrowest: 2.04, origin: .widestShot)).widestLine == "Widest f/2 · widest shot")
        #expect(Self.item().widestLine == nil)
    }

    @Test func mostlyOnAndStopsLeft() {
        #expect(Self.item().mostlyLine == "Mostly on X-T3 · 62%")
        #expect(Self.item(photos: 0, timeline: Self.rows([])).stopsLeftLine == nil)
        #expect(Self.item(stopsLeft: 12).stopsLeftLine == "Stops left on the table · 12 photos at ISO 3,200 or above, two or more stops down")
        #expect(Self.item(stopsLeft: 1).stopsLeftLine == "Stops left on the table · 1 photo at ISO 3,200 or above, two or more stops down")
    }

    @Test func eachChartNamesItsLargest() {
        let item = Self.item()
        #expect(PageChart.allCases.map { $0.title(item) } == ["Years", "Cameras", "Focal lengths", "Apertures"])
        #expect(PageChart.allCases.map { $0.largest(item) } == ["Most in 2021", "Mostly X-T3", "Mostly 23 mm", "Mostly f/5.6"])
        let months = Self.item(byMonth: true, timeline: Self.rows([("2024-03", "Mar 24", 5), ("2024-04", "Apr 24", 2)]))
        #expect(PageChart.timeline.title(months) == "Months" && PageChart.timeline.largest(months) == "Most in Mar 2024")
        // Years before the first year on the axis, folded.
        let early = Self.item(timeline: Self.rows([(SummaryRow.earlierKey, "Earlier", 9), ("2020", "2020", 2)]))
        #expect(PageChart.timeline.largest(early) == "Most earlier")
    }

    @Test func aChartWithNothingSaysSo() {
        let empty = ItemPage(key: "x", label: "x", photos: 3, known: 9, firstUsed: nil, lastUsed: nil, timeline: Self.rows([]), byMonth: false,
                             companions: Self.rows([]), focalLengths: Self.rows([]), apertures: Self.rows([]))
        #expect(PageChart.allCases.map { $0.nothing(empty) } == ["None of these photos has a date.", "None of these photos names a camera.",
                                                                "None of these photos has a focal length.", "None of these photos records an aperture."])
        #expect(PageChart.allCases.allSatisfy { $0.largest(empty) == nil })
        #expect(PageChart.allCases.allSatisfy { $0.nothing(Self.item()) == nil })
    }

    @Test func spoken() {
        let item = Self.item()
        #expect(PageChart.timeline.spoken(item) == "Years: 2020 to 2022, most in 2021, 40 photos")
        #expect(PageChart.companions.spoken(item) == "Cameras: 2, mostly X-T3, 38 photos")
        #expect(PageChart.focalLengths.spoken(item) == "Focal lengths: 23 mm, 61 photos")
        #expect(PageChart.apertures.spoken(item) == "Apertures: f/2 to f/5.6, mostly f/5.6, 41 photos")
    }
}
