import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M33-02, M33-03, M33-04: one maximum per lens and focal length, Stops down, and the split by
/// Stops down. Every lens and camera here is invented ("AO", Aster Optical) or a maker's public
/// model name.
@Suite struct LensMaximumsTests {
    /// A photo of the invented fixture.
    static func photo(_ id: Int, lens: String?, make: String = "FUJIFILM", model: String = "X-T3", focal: Double? = 35,
                      aperture: Double?, maximum: Double? = nil, specification: String? = nil, iso: Int = 200, year: Int = 2022) -> MediaItem {
        var item = MediaItem(sourceItemId: "fx-\(id)", kind: .photo)
        item.makeRaw = make
        item.modelRaw = model
        item.lens = lens
        item.focalLength = focal
        item.aperture = aperture
        item.iso = iso
        item.captureDate = "\(year)-06-0\(1 + id % 9)T10:00:00"
        if maximum != nil || specification != nil {
            item.attributes = MaximumAperture.attributes(maximum: maximum, specification: specification.flatMap(MaximumAperture.Specification.init(text:)))
        }
        return item
    }

    /// The fixture: one lens for each rule, one for the correction, a zoom with only its
    /// specification, cameras with no lens named, and a phone.
    static func fixture() -> [MediaItem] {
        var items: [MediaItem] = []
        func add(_ count: Int, _ make: (Int) -> MediaItem) { for _ in 0..<count { items.append(make(items.count)) } }
        // Rule 1, the files: the name gives nothing; most photos say f/1.4, two say f/1.8.
        add(5) { photo($0, lens: "AO Prime 35", aperture: 2.8, maximum: 1.4) }
        add(2) { photo($0, lens: "AO Prime 35", aperture: 4, maximum: 1.8) }
        // Rule 1, only the specification: a zoom, f/2.8 at 24 mm to f/4 at 70 mm.
        for focal in [24.0, 40, 70] { add(2) { photo($0, lens: "AO Zoom", focal: focal, aperture: 8, specification: "24,70,2.8,4") } }
        // Rule 2, the name: nothing in the files; a prime and a variable zoom.
        add(4) { photo($0, lens: "AO 50mm F1.8", focal: 50, aperture: 2.8) }
        for focal in [18.0, 55] { add(2) { photo($0, lens: "AO 18-55mm F3.5-5.6", focal: focal, aperture: 8) } }
        // Rule 3, the widest shot: nothing in the files or the name.
        add(3) { photo($0, lens: "AO Mystery", aperture: 2.8) }
        add(3) { photo($0, lens: "AO Mystery", aperture: 5.6) }
        // The correction: the name says f/2, a photo was taken at f/1.4.
        add(3) { photo($0, lens: "AO 85mm F2", focal: 85, aperture: 4) }
        add(1) { photo($0, lens: "AO 85mm F2", focal: 85, aperture: 1.4) }
        // No lens named: a compact and a fixed-lens rangefinder-style camera stand in for their
        // lens; an interchangeable body gets no maximum.
        add(3) { photo($0, lens: nil, make: "SONY", model: "DSC-RX100M3", focal: 8.8, aperture: 1.8) }
        add(2) { photo($0, lens: nil, make: "SONY", model: "DSC-RX100M3", focal: 8.8, aperture: 5.6, iso: 6400) }
        add(2) { photo($0, lens: nil, make: "FUJIFILM", model: "X100V", focal: 23, aperture: 2, maximum: 2) }
        add(2) { photo($0, lens: nil, make: "NIKON CORPORATION", model: "NIKON D610", focal: 50, aperture: 4) }
        // A phone, always at its one aperture.
        add(3) { photo($0, lens: "iPhone 13 back dual wide camera 5.1mm f/1.6", make: "Apple", model: "iPhone 13", focal: 5.1, aperture: 1.6) }
        // High ISO, stopped down: four thirds and eight thirds on the f/1.8 prime.
        add(1) { photo($0, lens: "AO 50mm F1.8", focal: 50, aperture: 2.8, iso: 3200) }
        add(1) { photo($0, lens: "AO 50mm F1.8", focal: 50, aperture: 4.5, iso: 3200) }
        add(1) { photo($0, lens: "AO 50mm F1.8", focal: 50, aperture: 4.5, iso: 1600) }
        return items
    }

    static func store() throws -> (MediaStore, Int64) {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ListSource(location: "fixture-lenses", items: fixture())).sourceId
        return (store, id)
    }

    private func maximum(_ maximums: LensMaximums, _ lens: String?, make: String = "FUJIFILM", model: String = "X-T3", focal: Double?) -> LensMaximums.Maximum? {
        maximums.maximum(scope: .library, lens: lens, make: make, model: model, focalLength: focal)
    }

    @Test func eachRuleAnswersItsOwnLens() throws {
        let (store, _) = try Self.store()
        let maximums = try LensMaximums.workOut(store: store)
        // 1. From the files: the most common value.
        #expect(maximum(maximums, "AO Prime 35", focal: 35) == .init(fNumber: 1.4, origin: .file))
        // 1. The specification: a zoom's ends joined by a straight line in stops.
        #expect(maximum(maximums, "AO Zoom", focal: 24) == .init(fNumber: 2.8, origin: .file))
        #expect(maximum(maximums, "AO Zoom", focal: 70) == .init(fNumber: 4, origin: .file))
        let middle = try #require(maximum(maximums, "AO Zoom", focal: 40))
        let t = (40.0 - 24) / (70 - 24)
        #expect(abs(middle.fNumber - pow(2, (2 * log2(2.8) * (1 - t) + 2 * log2(4.0) * t) / 2)) < 1e-9 && middle.origin == .file)
        // 2. From the name: a prime, and a variable zoom over the focal lengths its name gives.
        #expect(maximum(maximums, "AO 50mm F1.8", focal: 50) == .init(fNumber: 1.8, origin: .name))
        #expect(maximum(maximums, "AO 18-55mm F3.5-5.6", focal: 18) == .init(fNumber: 3.5, origin: .name))
        #expect(abs((maximum(maximums, "AO 18-55mm F3.5-5.6", focal: 55)?.fNumber ?? 0) - 5.6) < 1e-9)
        // 3. The widest aperture recorded there.
        #expect(maximum(maximums, "AO Mystery", focal: 35) == .init(fNumber: 2.8, origin: .widestShot))
        // The correction: a photo recorded wider than the name wins.
        #expect(maximum(maximums, "AO 85mm F2", focal: 85) == .init(fNumber: 1.4, origin: .widestShot))
    }

    @Test func aFixedLensCameraStandsInForItsLens() throws {
        let (store, _) = try Self.store()
        let maximums = try LensMaximums.workOut(store: store)
        // A compact (by its class): the widest it shot.
        #expect(maximum(maximums, nil, make: "SONY", model: "DSC-RX100M3", focal: 8.8) == .init(fNumber: 1.8, origin: .widestShot))
        // A fixed-lens model of a class that usually takes lenses: from its files.
        #expect(maximum(maximums, nil, make: "FUJIFILM", model: "X100V", focal: 23) == .init(fNumber: 2, origin: .file))
        // An interchangeable body with no lens named: none.
        #expect(maximum(maximums, nil, make: "NIKON CORPORATION", model: "NIKON D610", focal: 50) == nil)
        #expect(CleanUp.hasFixedLens(cameraKey: "Fujifilm · X100V"))
        #expect(CleanUp.hasFixedLens(cameraKey: "Leica · Q2"))
        #expect(CleanUp.hasFixedLens(cameraKey: "Sony · DSC-RX100M3"))
        #expect(!CleanUp.hasFixedLens(cameraKey: "Fujifilm · X-T3"))
        #expect(!CleanUp.hasFixedLens(cameraKey: "Fujifilm · X-Pro3"))
        #expect(!CleanUp.hasFixedLens(cameraKey: "Nikon · D610"))
        #expect(!CleanUp.hasFixedLens(cameraKey: "Leica · M10"))
    }

    @Test func theSampleIsJudgedOnItsOwn() throws {
        let rows = [
            LensMaximums.Photos(scope: .library, lens: "AO Twin 28", make: nil, model: nil, focalLength: 28, aperture: 2, fileMaximum: nil,
                                specification: nil, count: 3),
            LensMaximums.Photos(scope: .sample, lens: "AO Twin 28", make: nil, model: nil, focalLength: 28, aperture: 4, fileMaximum: nil,
                                specification: nil, count: 3),
        ]
        let maximums = LensMaximums.workOut(rows)
        #expect(maximums.maximum(scope: .library, lens: "AO Twin 28", make: nil, model: nil, focalLength: 28)?.fNumber == 2)
        #expect(maximums.maximum(scope: .sample, lens: "AO Twin 28", make: nil, model: nil, focalLength: 28)?.fNumber == 4)
    }

    @Test func aLensSummaryForTheList() throws {
        let (store, _) = try Self.store()
        let maximums = try LensMaximums.workOut(store: store)
        let zoom = try #require(maximums.summary(scope: .library, lens: "AO 18-55mm F3.5-5.6"))
        #expect(zoom.widest == 3.5 && abs(zoom.narrowest - 5.6) < 1e-9 && zoom.origin == .name)
        #expect(maximums.summary(scope: .library, lens: "AO Prime 35")?.origin == .file)
        #expect(maximums.summary(scope: .library, lens: "No such lens") == nil)
    }

    @Test func workedOutAgainAfterAWrite() throws {
        let (store, id) = try Self.store()
        let first = try store.maximums.ensure(store)
        #expect(try store.maximums.ensure(store) == first, "not worked out again with no write")
        try store.replaceItems([Self.photo(900, lens: "AO Prime 35", aperture: 1.2)], inSource: id)
        let second = try store.maximums.ensure(store)
        #expect(second.maximum(scope: .library, lens: "AO Prime 35", make: "FUJIFILM", model: "X-T3", focalLength: 35)?.fNumber == 1.2,
                "the new photo, wider, wins")
    }
}

@Suite struct StopsDownTests {
    private static let stopsDown = Statistic.standard.first { $0.id == "stopsDown" }!

    @Test func theLabels() {
        #expect((0...6).map { StopsDown.label(String($0), wholeStops: false) } == ["Wide open", "⅓", "⅔", "1", "1⅓", "1⅔", "2"])
        #expect(StopsDown.label("18", wholeStops: false) == "6 and more")
        #expect(StopsDown.wholeStops.map { StopsDown.label($0, wholeStops: true) } == ["Wide open", "1", "2", "3", "4 and more"])
        // Within a third of a stop is wide open; 1⅔ is 2.
        #expect([0, 1, 2, 3, 4, 5, 11, 30].map(StopsDown.wholeStop) == [0, 0, 1, 1, 1, 2, 4, 4])
    }

    @Test func theStatistic() {
        let statistic = Self.stopsDown
        #expect(statistic.charts == [.bar, .overTime] && statistic.splits.isEmpty && statistic.hasLensPicker)
        #expect(ShareCard.Layout(for: statistic) == .tallPanel)
        #expect(statistic.dimension(lens: nil) == .stopsDown && statistic.dimension(lens: "x") == .stopsDownAllCameras)
        #expect(Statistic.standard.map(\.id).firstIndex(of: "stopsDown") == Statistic.standard.map(\.id).firstIndex(of: "apertures")! + 1)
    }

    /// A photo's bar from its aperture and its lens's maximum, by hand.
    private static func byHand(_ store: MediaStore, includePhones: Bool) throws -> (bars: [String: Int], unknown: Int, phones: Int, table: Int) {
        let maximums = try LensMaximums.workOut(store: store)
        let rows = try store.writer.read { db in try Row.fetchAll(db, sql: "SELECT lens, make_raw, model_raw, focal_length, aperture, iso FROM media_item") }
        var bars: [String: Int] = [:], unknown = 0, phones = 0, table = 0
        for row in rows {
            let deviceClass = CleanUp.deviceClass(make: row["make_raw"], model: row["model_raw"])
            if !includePhones, deviceClass.isPhone || deviceClass == .tablet { phones += 1; continue }
            guard let aperture: Double = row["aperture"], let photo = ApertureScale.third(aperture),
                  let maximum = maximums.maximum(scope: .library, lens: row["lens"], make: row["make_raw"], model: row["model_raw"],
                                                 focalLength: row["focal_length"]) else { unknown += 1; continue }
            let thirds = max(photo.index - maximum.third, 0)
            bars[String(min(thirds, 18)), default: 0] += 1
            if (row["iso"] as Int? ?? 0) >= 3200, thirds >= 6 { table += 1 }
        }
        return (bars, unknown, phones, table)
    }

    @Test func eachBarIsAHandCountAndTheLineADirectCount() throws {
        let (store, id) = try LensMaximumsTests.store()
        let groups = try Statistics(store: store).groupedCounts(.stopsDown, filters: FilterSet(sourceIds: [id]))
        let summary = StatisticSummary(groups: groups, statistic: Self.stopsDown, chart: .bar)
        let hand = try Self.byHand(store, includePhones: false)
        for row in summary.chartRows { #expect(row.value == hand.bars[row.key] ?? 0, "\(row.label)") }
        #expect(summary.chartRows.first?.key == "0", "the bars start at wide open")
        #expect(summary.chartRows.map(\.value).reduce(0, +) == summary.total)
        #expect(summary.listRows.map(\.value).reduce(0, +) == summary.total)
        #expect(summary.unknown == hand.unknown && summary.leftOut == hand.phones && hand.phones == 3)
        // Stops left on the table: ISO 3,200 or above, two or more stops down.
        #expect(StopsDown.foldHighISO(groups).onTheTable == hand.table)
        #expect(hand.table == 3, "the compact at f/5.6 and ISO 6400 (two photos), and the prime at f/4.5 and ISO 3200; at f/2.8 it is only four thirds down")
    }

    /// M34-00c: the sample has photos taken in low light, so its line has a count: more with the
    /// kit zoom than with either prime. Every other number of the sample is as before (the dump
    /// against 9a387a4); only ISO, which no statistic counts, changed.
    @Test func theSampleLeavesStopsOnTheTable() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(SampleSource()).sourceId
        let statistics = Statistics(store: store)
        func table(_ lens: String?) throws -> Int {
            var filters = FilterSet(sourceIds: [id])
            filters.lens = lens
            return StopsDown.foldHighISO(try statistics.groupedCounts(lens == nil ? .stopsDown : .stopsDownAllCameras, filters: filters)).onTheTable
        }
        let all = try table(nil), zoom = try table("XF18-55mmF2.8-4 R LM OIS")
        let primes = [try table("XF23mmF2 R WR"), try table("XF50mmF2 R WR")]
        #expect(all > 20, "\(all) photos on the table")
        #expect(primes.allSatisfy { zoom > $0 }, "the zoom \(zoom), the primes \(primes)")
        // Stable: the same on every import.
        let again = try MediaStore.inMemory()
        let againId = try again.importSource(SampleSource()).sourceId
        #expect(try again.items(inSource: againId).map(\.iso) == store.items(inSource: id).map(\.iso))
    }

    @Test func overTimeHasOneRowPerWholeStop() throws {
        let (store, id) = try LensMaximumsTests.store()
        let filters = FilterSet(sourceIds: [id])
        let counts = try Statistics(store: store).splitCounts(.stopsDown, by: .year, filters: filters)
        let groups = StopsDown.byWholeStop(Statistics.groups(from: counts, dimension: .stopsDown))
        let byStop = Self.stopsDown.withDimension(.stopsDownStop)
        let summary = StatisticSummary(groups: groups, statistic: byStop, chart: .overTime)
        #expect(summary.chartRows.first?.label == "Wide open")
        let bars = StatisticSummary(groups: try Statistics(store: store).groupedCounts(.stopsDown, filters: filters), statistic: Self.stopsDown, chart: .bar)
        #expect(summary.total == bars.total && summary.leftOut == bars.leftOut)
        let years = StatisticSummary(groups: Statistics.splitGroups(from: counts, split: .year), statistic: Statistic.standard.first { $0.fillsYearGaps }!, chart: .bar)
        let grid = OverTimeSummary(summary: summary, years: years, counts: StopsDown.byWholeStop(counts))
        for row in grid.rows { #expect(row.cells.reduce(0, +) + row.undated == row.row.value, "\(row.row.label)") }
    }

    @Test func aPhonesLensPickedIsShown() throws {
        let (store, id) = try LensMaximumsTests.store()
        let filters = FilterSet(sourceIds: [id], lens: "iPhone 13 · main")
        let summary = StatisticSummary(groups: try Statistics(store: store).groupedCounts(.stopsDownAllCameras, filters: filters),
                                       statistic: Self.stopsDown.withDimension(.stopsDownAllCameras), chart: .bar)
        #expect(summary.total == 3 && summary.chartRows.map(\.key) == ["0"] && summary.leftOut == 0)
    }

    /// M33-04, M36-02: the split's rows add up to the bars they split, on Cameras, Lenses and Years.
    @Test func theSplitAddsUpOnCamerasLensesAndYears() throws {
        let (store, id) = try LensMaximumsTests.store()
        let filters = FilterSet(sourceIds: [id])
        let split = try #require(Split(id: "stopsDownSplit"))
        for statisticId in ["cameras", "lenses", "years"] {
            let statistic = Statistic.standard.first { $0.id == statisticId }!
            #expect(statistic.splits.contains(split) && statistic.splitRule(split) == .ordered)
            let counts = try Statistics(store: store).splitCounts(statistic.dimension, by: split.dimension, filters: filters)
            let groups = try Statistics(store: store).groupedCounts(statistic.dimension, filters: filters)
            let summary = StatisticSummary(groups: groups, statistic: statistic, chart: .bar)
            let splitSummary = SplitSummary(statistic: statistic, summary: summary, counts: counts, order: SeriesOrder(values: [], unknown: 0), split: split)
            for row in summary.chartRows {
                #expect(splitSummary.segments(for: row).reduce(0) { $0 + $1.value } == row.value, "\(statisticId) \(row.label)")
            }
            // Wide open first, Phone in the grey of Other, then Unknown.
            let kinds = splitSummary.series.map(\.kind)
            #expect(splitSummary.series.first?.label == "Wide open")
            if let phone = splitSummary.series.firstIndex(where: { $0.label == "Phone" }) {
                #expect(kinds[phone] == .other)
                #expect(splitSummary.series.last?.kind == .unknown || splitSummary.series.last?.label == "Phone")
            }
        }
        #expect(Statistic.standard.filter { $0.splits.contains(split) }.map(\.id) == ["cameras", "lenses", "years"])
    }

    /// M36-02: Cameras split by Stops down. Each segment equals counting that camera's photos one
    /// by one with the statistic's own per-photo key; a fixed-lens camera that names no lens is
    /// counted against its stand-in maximum; a phone is all "Phone"; a body with no lens named is Unknown.
    @Test func camerasSplitByStopsDownCountsEachCamerasOwnPhotos() throws {
        let (store, id) = try LensMaximumsTests.store()
        let statistics = Statistics(store: store), filters = FilterSet(sourceIds: [id])
        let split = try #require(Split(id: "stopsDownSplit"))
        let cameras = Statistic.standard.first { $0.id == "cameras" }!
        let counts = try statistics.splitCounts(cameras.dimension, by: split.dimension, filters: filters)
        var byPhoto: [String: [String: Int]] = [:]
        try store.writer.read { db in
            for row in try Row.fetchAll(db, sql: """
                SELECT \(Dimension.camera.keyExpression) AS camera, \(Dimension.stopsDownSplit.keyExpression) AS stops
                FROM media_item m WHERE m.source_id = ? AND m.media_kind = 'photo'
                """, arguments: [id]) {
                byPhoto[row["camera"] ?? "unknown", default: [:]][row["stops"] ?? "unknown", default: 0] += 1
            }
        }
        var counted: [String: [String: Int]] = [:]
        for count in counts { counted[count.key, default: [:]][count.splitKey ?? "unknown", default: 0] += count.value }
        #expect(!byPhoto.isEmpty && counted == byPhoto, "\(counted) \(byPhoto)")
        let fixed = byPhoto.filter { CleanUp.hasFixedLens(cameraKey: $0.key) }
        #expect(fixed.contains { camera in !camera.value.keys.contains("phone") && camera.value.keys.contains { Int($0) != nil } },
                "a fixed-lens camera is counted: \(fixed)")
        #expect(fixed.contains { $0.value.keys.sorted() == ["phone"] }, "a phone is all Phone: \(fixed)")
        // The row's line: "Mostly Wide open".
        let summary = StatisticSummary(groups: try statistics.groupedCounts(.camera, filters: filters), statistic: cameras, chart: .bar)
        let made = SplitSummary(statistic: cameras, summary: summary, counts: counts, order: SeriesOrder(values: [], unknown: 0), split: split)
        #expect(made.rule == .ordered && made.mostly.values.contains { $0.label == "Wide open" })
    }
}
