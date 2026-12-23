import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M36-03: the lens page's value. Every lens here is invented, the sample's, or a maker's public name.
@Suite struct LensPageTests {
    static let today = Day(year: 2026, month: 12, day: 23)
    static func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }

    /// Five ranges over a track: all time, a long one (years), an open start, a short one (months), one month.
    static func ranges(_ track: MonthHistogram) -> [DateRange?] {
        guard let start = track.start, let end = track.end else { return [nil] }
        return [nil,
                DateRange(first: max(start, end.advanced(by: -41)), last: end.advanced(by: -4)),
                DateRange(first: nil, last: end.advanced(by: -20)),
                DateRange(first: end.advanced(by: -17), last: nil),
                DateRange(first: end.advanced(by: -7), last: end.advanced(by: -7))]
    }

    /// Every photo of a store, cleaned up in Swift one by one: what the direct count counts.
    struct Photo { let lens: String?, camera: String?, month: Month? }
    static func photos(_ store: MediaStore, source: Int64) throws -> [Photo] {
        try store.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT lens, make_raw, model_raw, capture_date FROM media_item WHERE source_id = ? AND media_kind = 'photo'",
                             arguments: [source]).map { row in
                let date: String? = row["capture_date"]
                return Photo(lens: CleanUpFunctions.lensName(row["lens"]), camera: CleanUpFunctions.info(make: row["make_raw"], model: row["model_raw"]).cameraKey,
                             month: date.flatMap { Month(key: String($0.prefix(7))) })
            }
        }
    }

    static func stores() throws -> [(name: String, store: MediaStore, id: Int64)] {
        let sample = try MediaStore.inMemory()
        let sampleId = try sample.importSource(SampleSource()).sourceId
        let (invented, inventedId) = try LensMaximumsTests.store()
        return [("sample", sample, sampleId), ("invented", invented, inventedId)]
    }

    // MARK: the numbers

    /// The page's focal lengths, apertures and stops left are what the three views show with the
    /// lens picked and the same range; years and cameras are a count of the photos one by one.
    @Test func everyNumberIsItsViewsNumber() throws {
        var pages = 0
        for (name, store, id) in try Self.stores() {
            let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
            let track = try statistics.monthHistogram(filters: filters)
            let photos = try Self.photos(store, source: id)
            for lens in try statistics.groupedCounts(.lensName, filters: filters).filter({ !$0.isUnknown }).map(\.key) {
                for range in Self.ranges(track) {
                    let what = "\(name) \(lens) \(String(describing: range))"
                    let page = try statistics.lensPage(lens, filters: FilterSet(sourceIds: [id], dateRange: range), track: track, today: Self.today)
                    pages += 1
                    #expect(page.lens == lens && page.range == range)
                    let picked = FilterSet(sourceIds: [id], lens: lens, dateRange: range)
                    for (view, count) in [("focalLengths", page.item.focalLengths), ("apertures", page.item.apertures)] {
                        let statistic = Self.statistic(view), dimension = statistic.dimension(lens: lens)
                        let summary = StatisticSummary(groups: try statistics.groupedCounts(dimension, filters: picked),
                                                       statistic: statistic.withDimension(dimension), chart: .bar)
                        #expect(count.rows == summary.chartRows && count.total == summary.total && count.unknown == summary.unknown, "\(what) \(view)")
                    }
                    let stops = StopsDown.foldHighISO(try statistics.groupedCounts(.stopsDownAllCameras, filters: picked)).onTheTable
                    if page.kind == .phone || page.item.widest == nil { #expect(page.item.stopsLeft == nil, "\(what)") }
                    else { #expect(page.item.stopsLeft == stops, "\(what) stops left") }

                    // One by one.
                    let months = range.map { $0.resolved(in: track)! }
                    let inRange = photos.filter { photo in
                        guard photo.lens != nil else { return false }
                        guard let range, let months else { return true }
                        guard let month = photo.month else { return false }
                        return (range.first == nil || month >= months.lowerBound) && month <= months.upperBound
                    }
                    let mine = inRange.filter { $0.lens == lens }
                    #expect(page.item.photos == mine.count, "\(what) photos")
                    #expect(page.item.known == inRange.count, "\(what) of the photos with a lens")
                    let byMonth = range?.showsMonths(in: track) ?? false
                    #expect(page.item.byMonth == byMonth)
                    var times: [String: Int] = [:]
                    for month in mine.compactMap(\.month) { times[byMonth ? month.key : String(month.year), default: 0] += 1 }
                    let bars = Dictionary(uniqueKeysWithValues: page.item.timeline.rows.filter { $0.value > 0 }.map { ($0.key, $0.value) })
                    #expect(page.item.timeline.rows.contains { $0.key == SummaryRow.earlierKey } || bars == times, "\(what) years \(bars) \(times)")
                    #expect(page.item.timeline.total == times.values.reduce(0, +), "\(what) dated")
                    var cameras: [String: Int] = [:]
                    for camera in mine.compactMap(\.camera) { cameras[camera, default: 0] += 1 }
                    let named = page.item.companions.rows.filter { !$0.isOther }
                    #expect(named.allSatisfy { cameras[$0.key] == $0.value } && page.item.companions.total == cameras.values.reduce(0, +), "\(what) cameras")
                    #expect(named.count == min(4, cameras.count))
                    #expect(page.item.mostlyWith?.value == cameras.values.max(), "\(what) mostly on")
                }
            }
        }
        #expect(pages >= 50)
    }

    /// The columns are Years' own: the same rows Years draws for the same groups, gaps filled,
    /// and by month every month of the range.
    @Test func theTimelineIsWhatYearsDraws() throws {
        for (name, store, id) in try Self.stores() {
            let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
            let track = try statistics.monthHistogram(filters: filters)
            for lens in try statistics.groupedCounts(.lensName, filters: filters).filter({ !$0.isUnknown }).map(\.key) {
                for range in Self.ranges(track) {
                    let page = try statistics.lensPage(lens, filters: FilterSet(sourceIds: [id], dateRange: range), track: track, today: Self.today)
                    let byMonth = range?.showsMonths(in: track) ?? false
                    let years = byMonth ? Self.statistic("years").byMonth() : Self.statistic("years")
                    let axis = range.map { TimeAxis(start: track.start!, months: byMonth ? $0.resolved(in: track) : nil) }
                    let summary = StatisticSummary(groups: try statistics.groupedCounts(years.dimension, filters: FilterSet(sourceIds: [id], lens: lens, dateRange: range)),
                                                   statistic: years, chart: .bar, timeAxis: axis)
                    #expect(page.item.timeline.rows == summary.chartRows && page.item.timeline.unknown == summary.unknown, "\(name) \(lens) \(String(describing: range))")
                }
            }
        }
    }

    /// First and last use are My gear's, whatever the range.
    @Test func firstAndLastUseAreMyGears() throws {
        for (name, store, id) in try Self.stores() {
            let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
            let track = try statistics.monthHistogram(filters: filters)
            for use in try statistics.gearUse(filters: filters, today: Self.today) where use.kind == .lens {
                for range in Self.ranges(track) {
                    let page = try statistics.lensPage(use.name, filters: FilterSet(sourceIds: [id], dateRange: range), track: track, today: Self.today)
                    #expect(page.item.firstUsed == use.first.map { Month(year: $0.year, month: $0.month) }
                            && page.item.lastUsed == use.last.map { Month(year: $0.year, month: $0.month) }, "\(name) \(use.name)")
                }
            }
        }
    }

    /// Four cameras, then "Others" with the rest; the largest named; equals by name.
    @Test func fourCamerasThenOthers() throws {
        let store = try MediaStore.inMemory()
        var items: [MediaItem] = []
        for (index, model) in ["X-T1", "X-T2", "X-T3", "X-T4", "X-T5", "X-T30"].enumerated() {
            for _ in 0..<(12 - 2 * index) { items.append(LensMaximumsTests.photo(items.count, lens: "AO 50mm F1.8", model: model, focal: 50, aperture: 2)) }
        }
        let id = try store.importSource(ListSource(location: "six-cameras", items: items)).sourceId
        let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
        let item = try statistics.lensPage("AO 50mm F1.8", filters: filters, track: try statistics.monthHistogram(filters: filters), today: Self.today).item
        #expect(item.companions.rows.map(\.label) == ["X-T1", "X-T2", "X-T3", "X-T4", "Others"])
        #expect(item.companions.rows.map(\.value) == [12, 10, 8, 6, 6])
        #expect(PageChart.companions.spoken(item) == "Cameras: 6, mostly X-T1, 12 photos")
        #expect(item.companions.largest?.label == "X-T1" && item.mostlyWith?.label == "X-T1")
        #expect(abs((item.mostlyWith?.share ?? 0) - 12.0 / 42) < 1e-9)
    }

    // MARK: facts

    /// The widest aperture and its source are the picker's; none for a phone; the bar at the
    /// maximum is named by its key on Apertures.
    @Test func theWidestApertureAndItsSource() throws {
        let (store, id) = try LensMaximumsTests.store()
        let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
        let track = try statistics.monthHistogram(filters: filters)
        func page(_ lens: String) throws -> LensPage { try statistics.lensPage(lens, filters: filters, track: track, today: Self.today) }
        let prime = try page("AO Prime 35").item, zoom = try page("AO Zoom").item, mystery = try page("AO Mystery").item
        #expect(prime.widest?.widest == 1.4 && prime.widest?.origin == .file && prime.widest?.varies == false)
        #expect(zoom.widest?.varies == true && abs((zoom.widest?.widest ?? 0) - 2.8) < 0.01 && abs((zoom.widest?.narrowest ?? 0) - 4) < 0.01)
        #expect(mystery.widest?.origin == .widestShot && mystery.maximumKey == "2.8")
        #expect(try page("AO 50mm F1.8").item.widest?.origin == .name)
        #expect(try page("AO 50mm F1.8").item.stopsLeft == 1)
        let phone = try page("iPhone 13 · main")
        #expect(phone.kind == .phone && phone.item.widest == nil && phone.item.stopsLeft == nil && phone.item.maximumKey == nil)
        #expect(phone.item.label == "iPhone 13 · main" && phone.item.photos == 3)
        // Never shot at its maximum: no bar to mark.
        #expect(prime.maximumKey == nil && prime.apertures.rows.first?.key == "2.8")
    }

    /// A lens with no photo in the range: no photo, nothing in the charts, its use still known.
    @Test func noPhotoInTheRange() throws {
        let (store, id) = try LensMaximumsTests.store()
        let filters = FilterSet(sourceIds: [id], dateRange: DateRange(first: Month(key: "2022-01"), last: Month(key: "2022-02")))
        let statistics = Statistics(store: store)
        let track = try statistics.monthHistogram(filters: FilterSet(sourceIds: [id]))
        let item = try statistics.lensPage("AO Mystery", filters: filters, track: track, today: Self.today).item
        #expect(item.photos == 0 && item.share == 0 && item.mostlyWith == nil && item.timeline.largest == nil)
        #expect(item.companions.rows.isEmpty && item.focalLengths.total == 0 && item.apertures.total == 0)
        #expect(item.firstUsed == Month(key: "2022-06"))
    }

    // MARK: the kind

    /// The spec's rules: a phone's lens; a prime when its name gives one focal length or one
    /// holds every photo it has, whatever the range; else a zoom.
    @Test func zoomPrimeOrPhone() throws {
        let store = try MediaStore.inMemory()
        var items: [MediaItem] = []
        func add(_ lens: String, _ focals: [Double?], year: Int = 2022, make: String = "FUJIFILM", model: String = "X-T3") {
            for focal in focals { items.append(LensMaximumsTests.photo(items.count, lens: lens, make: make, model: model, focal: focal, aperture: 4, year: year)) }
        }
        add("AO 18-55mm F3.5-5.6", [18, 55])
        add("AO 50mm F1.8", [50, 51])              // named one focal length, whatever the files say
        add("AO One Length", [35, 35.2, nil])      // one focal length holds every photo that has one
        add("AO Two Lengths", [35], year: 2021)    // one in 2021 alone, another in 2022: a zoom in every range
        add("AO Two Lengths", [70], year: 2022)
        add("AO No Length", [nil])
        add("iPhone 13 back dual wide camera 5.1mm f/1.6", [5.1], make: "Apple", model: "iPhone 13")
        let id = try store.importSource(ListSource(location: "kinds", items: items)).sourceId
        let statistics = Statistics(store: store)
        let track = try statistics.monthHistogram(filters: FilterSet(sourceIds: [id]))
        for range in [nil, DateRange(first: Month(key: "2021-01"), last: Month(key: "2021-12"))] {
            func kind(_ lens: String) throws -> LensKind {
                try statistics.lensPage(lens, filters: FilterSet(sourceIds: [id], dateRange: range), track: track, today: Self.today).kind
            }
            #expect(try kind("AO 18-55mm F3.5-5.6") == .zoom)
            #expect(try kind("AO 50mm F1.8") == .prime)
            #expect(try kind("AO One Length") == .prime)
            #expect(try kind("AO Two Lengths") == .zoom)
            #expect(try kind("AO No Length") == .zoom)
            #expect(try kind("iPhone 13 · main") == .phone)
        }
    }

    @Test func oneFocalLengthInAName() {
        for (name, focal) in [("XF23mmF2 R WR", 23.0), ("50.0 mm f/1.8", 50), ("EF50mm f/1.4 USM", 50), ("LUMIX G 25/F1.7", 25),
                              ("SUMMILUX 1:1.7/28 ASPH.", 28), ("35mm F1.4 DG HSM | Art 012", 35)] {
            #expect(CleanUp.focalLength(fromLensName: name) == focal, "\(name)")
        }
        for name in ["XF18-55mmF2.8-4 R LM OIS", "24.0-120.0 mm f/4.0", "LUMIX G VARIO 12-32/F3.5-5.6", "28-70 F2.8 DG DN", "AO Mystery",
                     "VARIO 1:2.8-4/24-90", "AO 35mm and 50mm", ""] {
            #expect(CleanUp.focalLength(fromLensName: name) == nil, "\(name)")
        }
    }
}
