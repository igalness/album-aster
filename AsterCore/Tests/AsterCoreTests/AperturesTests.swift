import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M32-04: the f-numbers photos were taken at, in thirds of a stop (1.5.0, section 2).
@Suite struct AperturesTests {
    private static let apertures = Statistic.standard.first { $0.id == "apertures" }!

    // MARK: the clean-up function

    @Test func everyStepOfTheScaleIsItself() {
        #expect(ApertureScale.thirds.count == 31)
        for (index, key) in ApertureScale.thirds.enumerated() {
            #expect(ApertureScale.third(Double(key)!) == .init(index: index, beyond: nil), "f/\(key)")
            #expect(ApertureScale.thirdKey(Double(key)!) == key)
        }
    }

    /// Between two neighbouring steps the boundary is halfway in stops: 2^((i + ½) / 6).
    @Test func everyBoundaryBetweenNeighbouringSteps() {
        for index in 0..<30 {
            let boundary = pow(2, (Double(index) + 0.5) / 6)
            #expect(ApertureScale.third(boundary * (1 - 1e-6))?.index == index, "just under the boundary after f/\(ApertureScale.thirds[index])")
            #expect(ApertureScale.third(boundary * (1 + 1e-6))?.index == index + 1, "just over the boundary after f/\(ApertureScale.thirds[index])")
        }
    }

    @Test func theSpecsValues() {
        // Wider than f/1 counts at f/1, and says so.
        #expect(ApertureScale.third(0.95) == .init(index: 0, beyond: .wider))
        #expect(ApertureScale.thirdKey(0.95) == ApertureScale.widerKey)
        // Half stops land on their neighbour.
        #expect(ApertureScale.thirdKey(1.7) == "1.8")
        #expect(ApertureScale.thirdKey(6.7) == "6.3")
        #expect(ApertureScale.thirdKey(9.5) == "9")
        // Narrower than f/32 counts at f/32, and says so.
        #expect(ApertureScale.third(45) == .init(index: 30, beyond: .narrower))
        #expect(ApertureScale.thirdKey(45) == ApertureScale.narrowerKey)
        // f/1 and f/32 themselves are not beyond.
        #expect(ApertureScale.third(1)?.beyond == nil)
        #expect(ApertureScale.third(32)?.beyond == nil)
        // No aperture.
        #expect(ApertureScale.third(0) == nil)
        #expect(ApertureScale.third(-2) == nil)
        #expect(ApertureScale.third(.nan) == nil)
    }

    @Test func wholeStops() {
        #expect(ApertureScale.wholeStops == ["1", "1.4", "2", "2.8", "4", "5.6", "8", "11", "16", "22", "32"])
        // f/1.8 is in f/2; f/1.6 is in f/1.4.
        #expect(ApertureScale.wholeStopKey(1.8) == "2")
        #expect(ApertureScale.wholeStopKey(1.6) == "1.4")
        #expect(ApertureScale.wholeStopKey(1.2) == "1.4")
        #expect(ApertureScale.wholeStopKey(1.1) == "1")
        #expect(ApertureScale.wholeStopKey(0.95) == "1")
        #expect(ApertureScale.wholeStopKey(45) == "32")
        #expect(ApertureScale.wholeStopKey(0) == nil)
        // Every third goes to the nearest whole stop, never a tie.
        for (index, key) in ApertureScale.thirds.enumerated() {
            #expect(ApertureScale.wholeStop(ofThird: index) == Int((Double(index) / 3).rounded()), "f/\(key)")
        }
    }

    // MARK: the dimension, on a store

    /// Invented photos: a camera, a lens on it, a phone, a tablet; apertures and none.
    private static func item(_ id: Int, make: String, model: String, lens: String?, aperture: Double?, year: Int = 2021) -> MediaItem {
        var item = MediaItem(sourceItemId: "\(id)", kind: .photo)
        item.makeRaw = make
        item.modelRaw = model
        item.lens = lens
        item.aperture = aperture
        item.captureDate = "\(year)-05-01T10:00:00"
        return item
    }

    private static func store() throws -> (MediaStore, Int64) {
        let store = try MediaStore.inMemory()
        var items: [MediaItem] = []
        let camera: [(Double?, Int)] = [(1.4, 3), (1.7, 2), (1.8, 1), (2.8, 4), (5.6, 2), (6.7, 1), (16, 1), (0.95, 1), (45, 2), (nil, 2)]
        for (aperture, count) in camera {
            for _ in 0..<count {
                items.append(item(items.count, make: "FUJIFILM", model: "X-T3", lens: "XF35mmF1.4 R", aperture: aperture,
                                  year: 2018 + items.count % 4))
            }
        }
        for _ in 0..<5 { items.append(item(items.count, make: "Apple", model: "iPhone 13", lens: "iPhone 13 back dual wide camera 5.1mm f/1.6", aperture: 1.6)) }
        items.append(item(items.count, make: "Apple", model: "iPhone 13", lens: "iPhone 13 front camera 2.71mm f/2.2", aperture: nil))
        for _ in 0..<2 { items.append(item(items.count, make: "Apple", model: "iPad Pro (11-inch)", lens: "iPad Pro (11-inch) back camera 4.25mm f/1.8", aperture: 1.8)) }
        let source = try store.importSource(ListSource(location: "apertures", items: items))
        return (store, source.sourceId)
    }

    private func counts(_ groups: [GroupCount]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
    }

    @Test func withAllLensesPhonesAndTabletsAreLeftOutAndCounted() throws {
        let (store, source) = try Self.store()
        let filters = FilterSet(sourceIds: [source])
        let dimension = Self.apertures.dimension(lens: nil)
        #expect(dimension == .apertureThird)
        let groups = try Statistics(store: store).groupedCounts(dimension, filters: filters)
        #expect(counts(groups) == ["1.4": 3, "1.8": 3, "2.8": 4, "5.6": 2, "6.3": 1, "16": 1, "<1": 1, ">32": 2,
                                  "unknown": 2, ApertureScale.phoneKey: 8])
        let summary = StatisticSummary(groups: groups, statistic: Self.apertures, chart: .bar)
        #expect(summary.leftOut == 8, "five phone photos, one with no aperture, and two tablet photos")
        #expect(summary.total == 17)
        #expect(summary.unknown == 2)
        #expect(summary.chartRows.map(\.value).reduce(0, +) == summary.total)
        #expect(summary.listRows.map(\.value).reduce(0, +) == summary.total)
    }

    @Test func barsRunFromTheWidestToTheNarrowestEveryThirdEmptyOrNot() throws {
        let (store, source) = try Self.store()
        let groups = try Statistics(store: store).groupedCounts(.apertureThird, filters: FilterSet(sourceIds: [source]))
        let summary = StatisticSummary(groups: groups, statistic: Self.apertures, chart: .bar)
        // The f/1 bar holds the f/0.95 photo and says so; the f/32 bar holds the f/45 ones.
        #expect(summary.chartRows.map(\.key) == [ApertureScale.widerKey] + ApertureScale.thirds.dropFirst().dropLast() + [ApertureScale.narrowerKey])
        #expect(summary.chartRows.first?.label == "f/1 and wider")
        #expect(summary.chartRows.last?.label == "f/32 and narrower")
        #expect(summary.chartRows.first { $0.key == "1.8" }?.label == "f/1.8")
        #expect(summary.chartRows.filter { $0.value == 0 }.count == 31 - 8)
        // The list: one row per third with photos, largest first, nothing folded.
        #expect(summary.listRows.map(\.key) == ["2.8", "1.4", "1.8", "5.6", ">32", "<1", "6.3", "16"])
        #expect(summary.smallerRow == nil)
    }

    @Test func barsStartAtTheWidestPhotoAndEndAtTheNarrowest() throws {
        let groups = [GroupCount(key: "2.8", value: 3, isUnknown: false), GroupCount(key: "4", value: 1, isUnknown: false)]
        let summary = StatisticSummary(groups: groups, statistic: Self.apertures, chart: .bar)
        #expect(summary.chartRows.map(\.key) == ["2.8", "3.2", "3.5", "4"])
        #expect(summary.chartRows.map(\.value) == [3, 0, 0, 1])
    }

    @Test func eachBarEqualsADirectCountOfTheStoredValuesThatRoundToIt() throws {
        let (store, source) = try Self.store()
        let groups = try Statistics(store: store).groupedCounts(.apertureThird, filters: FilterSet(sourceIds: [source]))
        let summary = StatisticSummary(groups: groups, statistic: Self.apertures, chart: .bar)
        let stored = try store.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT make_raw, model_raw, aperture FROM media_item")
        }
        var direct: [String: Int] = [:]
        for row in stored {
            let deviceClass = CleanUp.deviceClass(make: row["make_raw"], model: row["model_raw"])
            guard !deviceClass.isPhone, deviceClass != .tablet, let f: Double = row["aperture"], f > 0 else { continue }
            let key = f < 1 ? ApertureScale.widerKey : f > 32 ? ApertureScale.narrowerKey
                : ApertureScale.thirds[Int((6 * log2(f)).rounded())]
            direct[key, default: 0] += 1
        }
        for row in summary.chartRows {
            #expect(row.value == direct[row.key] ?? 0, "\(row.key)")
        }
    }

    @Test func pickingALensShowsAPhonesLensToo() throws {
        let (store, source) = try Self.store()
        let lens = "iPhone 13 · main"
        let dimension = Self.apertures.dimension(lens: lens)
        #expect(dimension == .apertureThirdAllCameras)
        let filters = FilterSet(sourceIds: [source], lens: lens)
        let summary = StatisticSummary(groups: try Statistics(store: store).groupedCounts(dimension, filters: filters),
                                       statistic: Self.apertures.withDimension(dimension), chart: .bar)
        #expect(summary.leftOut == 0)
        #expect(summary.total == 5)
        #expect(summary.chartRows.map(\.key) == ["1.6"])
        // And a camera's lens is as with all lenses, less the phones.
        let xf = FilterSet(sourceIds: [source], lens: "XF35mmF1.4 R")
        let picked = StatisticSummary(groups: try Statistics(store: store).groupedCounts(.apertureThirdAllCameras, filters: xf),
                                      statistic: Self.apertures.withDimension(.apertureThirdAllCameras), chart: .bar)
        #expect(picked.total == 17 && picked.unknown == 2)
    }

    @Test func overTimeHasOneRowPerWholeStopInFStopOrder() throws {
        let (store, source) = try Self.store()
        let filters = FilterSet(sourceIds: [source])
        let dimension = Self.apertures.dimension(lens: nil, overTime: true)
        #expect(dimension == .apertureStop)
        #expect(Self.apertures.dimension(lens: "x", overTime: true) == .apertureStopAllCameras)
        let counts = try Statistics(store: store).splitCounts(dimension, by: .year, filters: filters)
        let groups = Statistics.groups(from: counts, dimension: dimension)
        let summary = StatisticSummary(groups: groups, statistic: Self.apertures.withDimension(dimension), chart: .overTime)
        // 0.95 → f/1; 1.4 → f/1.4; 1.7 and 1.8 → f/2; 2.8; 5.6 and 6.7 → f/5.6; 16; 45 → f/32.
        #expect(summary.chartRows.map(\.key) == ApertureScale.wholeStops)
        #expect(summary.chartRows.map(\.value) == [1, 3, 3, 4, 0, 3, 0, 0, 1, 0, 2])
        #expect(summary.leftOut == 8)
        let years = StatisticSummary(groups: Statistics.splitGroups(from: counts, split: .year), statistic: Statistic.standard.first { $0.fillsYearGaps }!, chart: .bar)
        let grid = OverTimeSummary(summary: summary, years: years, counts: counts)
        #expect(grid.rows.map(\.row.key) == ApertureScale.wholeStops)
        for row in grid.rows { #expect(row.cells.reduce(0, +) + row.undated == row.row.value, "\(row.row.key)") }
    }

    @Test func theStatistic() {
        let apertures = Self.apertures
        #expect(apertures.title == "Apertures" && apertures.headline == "Aperture")
        #expect(apertures.charts == [.bar, .overTime])
        #expect(apertures.splits.isEmpty)
        #expect(apertures.hasLensPicker)
        #expect(apertures.unknownLabel == "Unknown aperture")
        #expect(ShareCard.Layout(for: apertures) == .tallPanel)
        #expect(Statistic.standard.map(\.id) == ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "focalLengths",
                                                  "apertures", "stopsDown", "years", "countries"])
        #expect(Statistic.standard.filter(\.hasLensPicker).map(\.id) == ["focalLengths", "apertures", "stopsDown"])
    }

    /// The unused `Dimension.aperture` of 1.0.0 is gone; the new ones are registered.
    @Test func theRegistry() {
        #expect(DimensionRegistry.standard.dimension("aperture") == nil)
        for dimension in [Dimension.apertureThird, .apertureThirdAllCameras, .apertureStop, .apertureStopAllCameras] {
            #expect(DimensionRegistry.standard.dimension(dimension.id) == dimension)
        }
    }
}

/// M32-05: Over time's whole stops added up from the thirds the bars are counted in equal
/// counting by whole stop.
@Suite struct ApertureWholeStopTests {
    @Test func addingUpThirdsEqualsCountingByWholeStop() throws {
        let store = try MediaStore.inMemory()
        var items: [MediaItem] = []
        let apertures: [Double?] = [0.95, 1, 1.1, 1.2, 1.4, 1.6, 1.7, 1.8, 2, 2.8, 3.5, 4, 5.6, 6.7, 9.5, 11, 22, 32, 45, nil]
        for (index, aperture) in apertures.enumerated() {
            for copy in 0...(index % 3) {
                var item = MediaItem(sourceItemId: "\(index)-\(copy)", kind: .photo)
                item.makeRaw = index % 5 == 0 ? "Apple" : "NIKON CORPORATION"
                item.modelRaw = index % 5 == 0 ? "iPhone 13" : "NIKON D610"
                item.aperture = aperture
                item.captureDate = "\(2015 + index % 7)-0\(1 + copy)-10T10:00:00"
                items.append(item)
            }
        }
        try store.importSource(ListSource(location: "stops", items: items))
        let statistics = Statistics(store: store)
        for (thirds, stops) in [(Dimension.apertureThird, Dimension.apertureStop), (.apertureThirdAllCameras, .apertureStopAllCameras)] {
            let added = ApertureScale.byWholeStop(try statistics.groupedCounts(thirds))
            #expect(added == (try statistics.groupedCounts(stops)), "\(thirds.id)")
            let addedCells = ApertureScale.byWholeStop(try statistics.splitCounts(thirds, by: .year))
            let counted = try statistics.splitCounts(stops, by: .year)
            struct Cell: Hashable { let key: String, year: String?, value: Int }
            #expect(Set(addedCells.map { Cell(key: $0.key, year: $0.splitKey, value: $0.value) })
                    == Set(counted.map { Cell(key: $0.key, year: $0.splitKey, value: $0.value) }), "\(thirds.id)")
        }
    }
}

/// M33-00d: the Apertures card lists whole stops; its chart stays in thirds.
@Suite struct ApertureCardTests {
    @Test func theCardListsWholeStops() {
        let apertures = Statistic.standard.first { $0.id == "apertures" }!
        let groups = ["1.4": 30, "1.6": 4, "1.8": 20, "2": 50, "2.2": 9, "2.8": 40, "3.2": 6, "4": 25, "5.6": 12, "8": 3, "11": 1]
            .map { GroupCount(key: $0.key, value: Double($0.value), isUnknown: false) }
        let summary = StatisticSummary(groups: Statistics.fixedOrder(groups, .apertureThird), statistic: apertures, chart: .bar)
        let card = ShareCard(statistic: apertures, summary: summary, span: nil, isRange: false, isSample: false)
        // f/1.4 34 (1.4 and 1.6), f/2 79 (1.8, 2, 2.2), f/2.8 46, f/4 25, f/5.6 12, f/8 3, f/11 1.
        #expect(card.rows.map(\.label) == ["f/2", "f/2.8", "f/1.4", "f/4", "f/5.6", "f/8", "f/11"])
        #expect(card.rows.map(\.value) == [79, 46, 34, 25, 12, 3, 1])
        #expect(card.rows.reduce(0) { $0 + $1.value } == summary.total)
        #expect(card.chartRows == summary.chartRows, "the chart stays in thirds")
        #expect(summary.listRows.count == 11, "the screen's list stays in thirds")
    }

    /// M33-06: each bar in thirds belongs to the whole-stop row it is counted in, so the card's
    /// chart lights the bars of the list's first row.
    @Test func eachBarBelongsToTheWholeStopItIsCountedIn() {
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "3.5", stopsDown: false) == ShareCard.wholeStopRowKey("4"))
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "4", stopsDown: false) == ShareCard.wholeStopRowKey("4"))
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "4.5", stopsDown: false) == ShareCard.wholeStopRowKey("4"))
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "0", stopsDown: true) == ShareCard.wholeStopRowKey("0"))
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "2", stopsDown: true) == ShareCard.wholeStopRowKey("1"))
        #expect(ShareCard.wholeStopRowKey(ofChartKey: "18", stopsDown: true) == ShareCard.wholeStopRowKey("4"))
        for key in ApertureScale.thirds {
            let row = ShareCard.wholeStopRowKey(ofChartKey: key, stopsDown: false)
            #expect(row == ShareCard.wholeStopRowKey(ApertureScale.wholeStopKey(ofThirdKey: key)))
        }
    }
}
