import Foundation
import Testing
@testable import AsterCore

/// M37: a prime's and a phone lens's own pages, and what a page and its card say. Every lens is
/// invented, or a maker's public name.
@Suite struct LensPageKindsTests {
    static let today = Day(year: 2024, month: 6, day: 15)

    static func photo(_ id: Int, lens: String, make: String = "FUJIFILM", model: String = "X-T3", focal: Double?, focal35: Double? = nil,
                      date: String? = "2022-06-04T10:00:00") -> MediaItem {
        var item = LensMaximumsTests.photo(id, lens: lens, make: make, model: model, focal: focal, aperture: 4)
        item.focalLength35 = focal35
        item.captureDate = date
        return item
    }

    struct Shelf {
        let statistics: Statistics, filters: FilterSet, track: MonthHistogram
        init(_ items: [MediaItem]) throws {
            let store = try MediaStore.inMemory()
            filters = FilterSet(sourceIds: [try store.importSource(ListSource(location: "kinds", items: items)).sourceId])
            statistics = Statistics(store: store)
            track = try statistics.monthHistogram(filters: filters)
        }
        func page(_ lens: String, _ range: DateRange? = nil) throws -> LensPage {
            var filters = filters
            filters.dateRange = range
            return try statistics.lensPage(lens, filters: filters, track: track, today: LensPageKindsTests.today)
        }
        func gear(_ lens: String) throws -> GearUse? {
            try statistics.gearUse(filters: filters, today: LensPageKindsTests.today).first { $0.kind == .lens && $0.name == lens }
        }
    }

    // MARK: first and last use

    /// M37-00b: a photo dated after today counts as a photo, not as a use: by the day, not the
    /// month, as in My gear.
    @Test func aPhotoDatedAfterTodayIsNoUse() throws {
        let dates = ["2021-03-02T10:00:00", "2024-05-20T10:00:00", "2024-06-15T23:00:00", "2024-06-16T00:00:00", "2024-06-28T10:00:00", "2031-01-01T10:00:00",
                     "1960-01-01T10:00:00", nil]
        let shelf = try Shelf(dates.enumerated().map { Self.photo($0, lens: "AO 50mm F1.8", focal: 50, date: $1) }
                              // Its only dated photo this month is ahead of today.
                              + ["2022-01-05T10:00:00", "2024-06-20T10:00:00"].enumerated().map { Self.photo(20 + $0, lens: "AO Clock Ahead", focal: 35, date: $1) }
                              + [Self.photo(30, lens: "AO Tomorrow", focal: 35, date: "2024-06-16T10:00:00")])
        let page = try shelf.page("AO 50mm F1.8").item
        #expect(page.photos == dates.count)
        #expect(page.firstUsed == Month(key: "2021-03") && page.lastUsed == Month(key: "2024-06"))
        let ahead = try shelf.page("AO Clock Ahead").item
        #expect(ahead.firstUsed == Month(key: "2022-01") && ahead.lastUsed == Month(key: "2022-01"))
        let tomorrow = try shelf.page("AO Tomorrow").item
        #expect(tomorrow.firstUsed == nil && tomorrow.lastUsed == nil && tomorrow.usedLine == nil)
        for lens in ["AO 50mm F1.8", "AO Clock Ahead", "AO Tomorrow"] {
            let page = try shelf.page(lens).item, gear = try #require(try shelf.gear(lens))
            #expect(page.firstUsed == gear.first.map { Month(year: $0.year, month: $0.month) }
                    && page.lastUsed == gear.last.map { Month(year: $0.year, month: $0.month) }, "\(lens)")
        }
    }

    // MARK: a prime

    /// "23 mm · 35 mm in full-frame terms" by the files' own value or the camera's crop factor,
    /// "23 mm" alone where neither is known; a zoom and a phone's lens have no such line.
    @Test func aPrimesFocalLength() throws {
        let shelf = try Shelf([
            Self.photo(0, lens: "AO 23mm F2", focal: 23, focal35: 35), Self.photo(1, lens: "AO 23mm F2", focal: 23, focal35: 35),
            Self.photo(2, lens: "AO Derived 50", focal: 50),                                                       // the camera's crop factor
            Self.photo(3, lens: "AO 40mm F2.8", make: "Aster", model: "Unheard Of", focal: 40),                    // no equivalent
            Self.photo(4, lens: "AO 85mm F2", make: "Aster", model: "Unheard Of", focal: nil),                     // the name's length
            Self.photo(5, lens: "AO 18-55mm F3.5-5.6", focal: 18, focal35: 27), Self.photo(6, lens: "AO 18-55mm F3.5-5.6", focal: 55, focal35: 83),
            Self.photo(7, lens: "iPhone 13 back dual wide camera 5.1mm f/1.6", make: "Apple", model: "iPhone 13", focal: 5.1, focal35: 26),
            Self.photo(10, lens: "AO Old Fifty", focal: 49.8), Self.photo(11, lens: "AO Old Fifty", focal: 50.1),   // one length once rounded
            // Named one length, used at two (an adapter): the name's.
            Self.photo(8, lens: "AO 100mm F4", focal: 100, focal35: 150), Self.photo(9, lens: "AO 100mm F4", focal: 140, focal35: 210),
        ])
        func line(_ lens: String) throws -> String? { try shelf.page(lens).item.focalLine }
        #expect(try line("AO 23mm F2") == "23 mm · 35 mm in full-frame terms")
        #expect(try line("AO Derived 50") == "50 mm · 75 mm in full-frame terms")
        #expect(try line("AO Old Fifty") == "50 mm · 75 mm in full-frame terms")
        #expect(try line("AO 40mm F2.8") == "40 mm")
        #expect(try line("AO 85mm F2") == "85 mm")
        #expect(try line("AO 100mm F4") == "100 mm · 150 mm in full-frame terms")
        #expect(try line("AO 18-55mm F3.5-5.6") == nil)
        #expect(try line("iPhone 13 · main") == nil)
    }

    /// M38-00b: on cameras of different sensor sizes a prime has no one equivalent, and none
    /// halfway between: its length stands alone. Values a camera rounds are no other sensor.
    @Test func aPrimeOnTwoSensorSizesHasNoOneEquivalent() throws {
        func photos(_ start: Int, _ count: Int, _ lens: String, _ model: String, focal: Double, focal35: Double?) -> [MediaItem] {
            (0..<count).map { Self.photo(start + $0, lens: lens, model: model, focal: focal, focal35: focal35) }
        }
        let shelf = try Shelf(photos(0, 4, "AO 23mm F2", "X-T3", focal: 23, focal35: 35) + photos(10, 4, "AO 23mm F2", "GFX100S", focal: 23, focal35: 18)
            // One photo on the other sensor is enough.
            + photos(20, 9, "AO 45mm F2.8", "GFX100S", focal: 45, focal35: nil) + photos(30, 1, "AO 45mm F2.8", "X-T3", focal: 45, focal35: nil)
            // The same sensor size: a value from the file (35), one from the camera (34.5), and a file that rounds down.
            + photos(40, 2, "AO 23mm F1.4", "X-T3", focal: 23, focal35: 35) + photos(50, 2, "AO 23mm F1.4", "X-T5", focal: 23, focal35: nil)
            + photos(60, 2, "AO 23mm F1.4", "X100V", focal: 23, focal35: 34)
            // A camera of no known size says nothing against the others.
            + photos(70, 2, "AO 35mm F2", "X-T3", focal: 35, focal35: 53) + photos(80, 5, "AO 35mm F2", "Unheard Of", focal: 35, focal35: nil)
            // One camera, some photos cropped in it: its sensor is still one.
            + photos(90, 5, "AO 50mm F2", "GFX100S", focal: 50, focal35: 40) + photos(100, 2, "AO 50mm F2", "GFX100S", focal: 50, focal35: 63)
            // As many cropped as not: nothing halfway either.
            + photos(110, 4, "AO 80mm F2", "GFX100S", focal: 80, focal35: 63) + photos(120, 4, "AO 80mm F2", "GFX100S", focal: 80, focal35: 101))
        func line(_ lens: String) throws -> String? { try shelf.page(lens).item.focalLine }
        #expect(try line("AO 23mm F2") == "23 mm")
        #expect(try line("AO 45mm F2.8") == "45 mm")
        #expect(try line("AO 23mm F1.4")?.hasSuffix("mm in full-frame terms") == true)
        #expect(try line("AO 35mm F2") == "35 mm · 53 mm in full-frame terms")
        #expect(try line("AO 50mm F2") == "50 mm · 40 mm in full-frame terms")
        #expect(try line("AO 80mm F2") == "80 mm")
        // Focal lengths keeps its own axis.
        #expect(try shelf.statistics.cropFactor(forLens: "AO 23mm F2", filters: shelf.filters) != nil)
        // The page's own card: no halfway value either.
        let card = try #require(LensCard(page: try shelf.page("AO 23mm F2"), track: shelf.track, isSample: false))
        #expect(!card.texts.joined(separator: "|").contains("full-frame"))
    }

    /// The equivalent is the one Focal lengths draws a picked lens's axis with: the median crop factor.
    @Test func theEquivalentIsFocalLengthsOwn() throws {
        for (name, store, id) in try LensPageTests.stores() {
            let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
            let track = try statistics.monthHistogram(filters: filters)
            var primes = 0
            for lens in try statistics.groupedCounts(.lensName, filters: filters).filter({ !$0.isUnknown }).map(\.key) {
                let page = try statistics.lensPage(lens, filters: filters, track: track, today: LensPageTests.today)
                guard page.kind == .prime, let focal = page.item.focal else { #expect(page.item.focal == nil); continue }
                primes += 1
                #expect(focal.equivalent == (try statistics.cropFactor(forLens: lens, filters: filters)).map { $0 * focal.length }, "\(name) \(lens)")
            }
            #expect(primes > 0)
        }
    }

    /// The kind and its length are the lens's whole life: a zoom used at one length for a month
    /// stays a zoom there, and a prime keeps its line in a range without a photo of it.
    @Test func theRangeDoesNotChangeTheKind() throws {
        let shelf = try Shelf([Self.photo(0, lens: "AO Zoom", focal: 24, date: "2020-01-02T10:00:00"), Self.photo(1, lens: "AO Zoom", focal: 70, date: "2022-01-02T10:00:00"),
                               Self.photo(2, lens: "AO 23mm F2", focal: 23, focal35: 35, date: "2022-01-02T10:00:00")])
        let january = DateRange(first: Month(key: "2020-01"), last: Month(key: "2020-01"))
        let zoom = try shelf.page("AO Zoom", january), prime = try shelf.page("AO 23mm F2", january)
        #expect(zoom.kind == .zoom && zoom.item.focalLengths.rows.count == 1 && zoom.item.focalLine == nil)
        #expect(prime.kind == .prime && prime.item.photos == 0 && prime.item.focalLine == "23 mm · 35 mm in full-frame terms")
    }

    // MARK: the arrangements

    static func page(_ kind: LensKind, label: String = "AO 23mm F2", photos: Int = 61, focal: OneFocalLength? = nil, widest: WidestAperture? = nil,
                     stopsLeft: Int? = nil, range: DateRange? = nil, byMonth: Bool = false) -> LensPage {
        var item = LensPageWordsTests.item(photos: photos, byMonth: byMonth, widest: widest, stopsLeft: stopsLeft)
        item = ItemPage(key: label, label: label, photos: photos, known: item.known, firstUsed: item.firstUsed, lastUsed: item.lastUsed, timeline: item.timeline,
                        byMonth: byMonth, companions: item.companions, focalLengths: item.focalLengths, apertures: item.apertures, focal: focal,
                        widest: widest, stopsLeft: stopsLeft)
        return LensPage(lens: label, range: range, kind: kind, item: item)
    }

    @Test func eachKindHasItsOwnCharts() {
        #expect(Self.page(.zoom).charts == [[.timeline, .companions], [.focalLengths, .apertures]])
        #expect(Self.page(.prime).charts == [[.timeline, .companions], [.apertures]])
        #expect(Self.page(.phone).charts == [[.timeline], [.companions]])
    }

    /// The left column's lines, in the order they are drawn and read.
    @Test func eachKindHasItsOwnLines() {
        let wide = WidestAperture(widest: 2, narrowest: 2, origin: .file)
        #expect(Self.page(.zoom, widest: wide, stopsLeft: 3).lines.map(\.id) == ["used", "widest", "mostly", "stopsLeft"])
        let prime = Self.page(.prime, focal: OneFocalLength(length: 23, equivalent: 34.5), widest: wide, stopsLeft: 3)
        #expect(prime.lines.map(\.id) == ["used", "focal", "widest", "mostly", "stopsLeft"])
        #expect(prime.lines[1].text == "23 mm · 35 mm in full-frame terms")
        let phone = Self.page(.phone, label: "iPhone 13 · main")
        #expect(phone.lines.map(\.id) == ["used", "mostly", "phone"])
        #expect(phone.lines.last?.text == "A phone lens: its aperture and focal length are fixed.")
    }

    /// M37-00a: a phone lens's name breaks at its dot and nowhere else; no other name has a place to.
    @Test func whereANameBreaks() {
        #expect(Self.page(.phone, label: "iPhone 13 · ultra wide").nameParts == ["iPhone 13", "ultra wide"])
        #expect(Self.page(.zoom, label: "AO 18-55mm F3.5-5.6").nameParts == ["AO 18-55mm F3.5-5.6"])
        #expect(Self.page(.prime, label: "SUMMILUX 1:1.7/28 ASPH.").nameParts == ["SUMMILUX 1:1.7/28 ASPH."])
    }

    // MARK: a row, spoken

    @Test func aRowSaysWhatItIs() {
        func row(_ value: Int, _ share: Double) -> SummaryRow { SummaryRow(key: "k", label: "AO 23mm F2", value: value, share: share) }
        #expect(row(204, 0.153).spokenRow == "AO 23mm F2, 204 photos, 15 percent")
        #expect(row(1, 0.0004).spokenRow == "AO 23mm F2, 1 photo, less than 1 percent")
        #expect(row(12_345, 1).spokenRow == "AO 23mm F2, \(12_345.formatted()) photos, 100 percent")
    }

    // MARK: the card

    static func track(_ months: [String]) -> MonthHistogram {
        let months = months.compactMap(Month.init(key:))
        return MonthHistogram(counts: Dictionary(uniqueKeysWithValues: months.map { ($0, 3) }), start: months.min(), end: months.max(), earlier: 0, undated: 0)
    }

    @Test func whatTheCardSays() throws {
        let wide = WidestAperture(widest: 2.8, narrowest: 4, origin: .file)
        let track = Self.track(["2016-01", "2025-11"])
        let all = try #require(LensCard(page: Self.page(.zoom, widest: wide, stopsLeft: 12), track: track, isSample: false))
        #expect(all.facts == "61 photos · first used 2019 · last used 2025 · widest f/2.8 – f/4")
        #expect(all.context == "All time")
        // By month on the page, by year on the card; the range named as the other cards name it.
        let range = DateRange(first: Month(key: "2021-03"), last: Month(key: "2022-02"))
        let short = try #require(LensCard(page: Self.page(.prime, photos: 1, range: range, byMonth: true), track: track, isSample: true, isPartial: true))
        #expect(short.facts == "1 photo so far · first used 2019 · last used 2025")
        #expect(short.context == "Sample library · MAR 2021 – FEB 2022")
        let open = try #require(LensCard(page: Self.page(.phone, label: "iPhone 13 · main", range: DateRange(first: nil, last: Month(key: "2022-02"))), track: track, isSample: false))
        #expect(open.context == "JAN 2016 – FEB 2022")
        // Nothing to draw: no card.
        #expect(LensCard(page: Self.page(.zoom, photos: 0), track: track, isSample: false) == nil)
    }

    /// Never the stops-left line, nor where the maximum came from; and only what its kind draws.
    @Test func whatTheCardNeverSays() throws {
        let wide = WidestAperture(widest: 2, narrowest: 2, origin: .file)
        for kind in LensKind.allCases {
            let page = Self.page(kind, focal: OneFocalLength(length: 23, equivalent: 35), widest: kind == .phone ? nil : wide, stopsLeft: 12)
            let card = try #require(LensCard(page: page, track: Self.track(["2020-01"]), isSample: false))
            let text = card.texts.joined(separator: "|").lowercased()
            #expect(!text.contains("stops") && !text.contains("from the file") && !text.contains("iso"), "\(kind)")
            #expect(text.contains("focal lengths") == (kind == .zoom) && text.contains("apertures") == (kind != .phone), "\(kind)")
        }
    }

    /// A name with a slash or a colon makes one file, not a folder.
    @Test func theCardsFileName() throws {
        let card = try #require(LensCard(page: Self.page(.prime, label: "SUMMILUX 1:1.7/28"), track: Self.track([]), isSample: false))
        #expect(card.fileName == "Album Aster - SUMMILUX 1-1.7-28.png")
    }
}
