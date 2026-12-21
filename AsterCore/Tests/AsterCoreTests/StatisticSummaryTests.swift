import Foundation
import Testing
@testable import AsterCore

@Suite struct StatisticSummaryTests {
    private func groups(_ pairs: [(String, Int)], unknown: Int = 0, unknownKey: String = "") -> [GroupCount] {
        pairs.map { GroupCount(key: $0.0, value: Double($0.1), isUnknown: false) }
            + (unknown > 0 ? [GroupCount(key: unknownKey, value: Double(unknown), isUnknown: true)] : [])
    }

    private var cameras: Statistic { Statistic.standard.first { $0.id == "cameras" }! }

    /// M32-02: nine statistics in the order the arrows walk them; the four views of 04 Lenses share its number.
    @Test func statisticsInStripOrder() {
        #expect(Statistic.standard.map(\.title) == [
            "Brands", "Cameras", "Phone cameras", "Lenses", "Focal ranges", "Focal lengths", "Apertures", "Stops down", "Years", "Countries",
        ])
        #expect(Statistic.standard.map(\.number) == [1, 2, 3, 4, 4, 4, 4, 4, 5, 6])
        let barOnly = Statistic.standard.filter { !$0.canSwitch }.map(\.id)
        #expect(barOnly == ["focalLengths", "years"])
        #expect(Statistic.standard.first { $0.id == "brands" }?.defaultChart == .pie)
        #expect(Statistic.standard.first { $0.id == "cameras" }?.defaultChart == .bar)
    }

    @Test func totalsLeaveTheUnknownOut() {
        let summary = StatisticSummary(groups: groups([("Nikon · D610", 30), ("Fujifilm · X-T5", 10)], unknown: 5), statistic: cameras, chart: .pie)
        #expect(summary.total == 40)
        #expect(summary.unknown == 5)
        #expect(summary.listRows.map(\.share) == [0.75, 0.25])
        #expect(summary.listRows.map(\.label) == ["D610", "X-T5"])
    }

    @Test func pieKeepsSevenAndFoldsTheRest() {
        let pairs = (1...12).map { ("Nikon · D\($0)", 100 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: cameras, chart: .pie)
        #expect(summary.chartRows.count == 8)
        #expect(summary.chartRows.last?.isOther == true)
        #expect(summary.chartRows.last?.value == (8...12).map { 100 - $0 }.reduce(0, +))
        #expect(summary.listRows.count == 8)
    }

    @Test func barsKeepTheDimensionsTopN() {
        let pairs = (1...20).map { ("Nikon · D\($0)", 100 - $0) }
        let summary = StatisticSummary(groups: groups(pairs), statistic: cameras, chart: .bar)
        #expect(summary.chartRows.count == 13)
        #expect(summary.chartRows.last?.label == "Smaller items")
        // M14-03: the list scrolls now, so it folds where the chart does.
        #expect(summary.listRows.count == 13)
    }

    /// M14-03: for every ranking, the list and the chart fold into "Smaller
    /// items" at the same place, in either chart style.
    @Test(arguments: ["brands", "cameras", "phoneCameras", "lenses", "countries"])
    func listAndChartFoldAtTheSamePlace(id: String) {
        let statistic = Statistic.standard.first { $0.id == id }!
        let pairs = (1...30).map { ("Nikon · Z\($0)", 1_000 - $0) }
        for chart in statistic.charts {
            let summary = StatisticSummary(groups: groups(pairs), statistic: statistic, chart: chart)
            #expect(summary.listRows.map(\.key) == summary.chartRows.map(\.key), "\(id) \(chart)")
        }
    }

    @Test func orderedDimensionsKeepKeyOrderAndYearsFillGaps() {
        let years = Statistic.standard.first { $0.id == "years" }!
        let summary = StatisticSummary(groups: groups([("2019", 5), ("2016", 2), ("2021", 9)], unknown: 1, unknownKey: "undated"), statistic: years, chart: .bar)
        #expect(summary.chartRows.map(\.key) == ["2016", "2017", "2018", "2019", "2020", "2021"])
        #expect(summary.chartRows.map(\.value) == [2, 0, 0, 5, 0, 9])
        #expect(summary.listRows.map(\.key) == ["2021", "2019", "2016"])
        #expect(summary.unknown == 1)
    }

    @Test func labels() {
        let ranges = Statistic.standard.first { $0.id == "focalRanges" }!
        #expect(ranges.label(for: "<18") == "Under 18 mm")
        #expect(ranges.label(for: "24-34") == "24–34 mm")
        #expect(ranges.label(for: "400+") == "400 mm and over")
        #expect(ranges.label(for: "unknown") == "Unknown focal range")
        #expect(Statistic.standard.first { $0.id == "phoneCameras" }!.label(for: "backUltraWide") == "Back ultra wide")
        #expect(Statistic.standard.first { $0.id == "focalLengths" }!.label(for: "24") == "24 mm")
    }

    @Test func lensBrandsComeFromTheCamerasThatUsedThem() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
        let brands = try Statistics(store: store).lensBrands()
        #expect(brands["TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"] == "Nikon")
        #expect(brands["XF23mmF1.4 R LM WR"] == "Fujifilm")
        #expect(brands["iPhone 13 · front"] == "Apple")
    }

    @Test func deviceClassFromACameraKey() {
        #expect(CleanUp.deviceClass(cameraKey: "Nikon · D610") == .dslr)
        #expect(CleanUp.deviceClass(cameraKey: "Apple · iPhone 13") == .phoneModern)
        #expect(CleanUp.deviceClass(cameraKey: "Sony · Xperia V") == .phoneModern)
    }
}

@Suite struct LensDetailTests {
    let store: MediaStore

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
    }

    @Test func cropFactorOfALensComesFromItsPhotos() throws {
        let statistics = Statistics(store: store)
        #expect(try statistics.cropFactor(forLens: "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N") == 1.0)
        // a13: 85 mm on the D500 recorded as 127 mm equivalent.
        #expect(try statistics.cropFactor(forLens: "85.0 mm f/1.8").map { ($0 * 100).rounded() / 100 } == 1.49)
        // a05 has no file value; the X-T5 crop factor fills it in.
        #expect(try statistics.cropFactor(forLens: "XF33mmF1.4 R LM WR") == 1.5)
        #expect(try statistics.cropFactor(forLens: "no such lens") == nil)
    }

    @Test func primeMarkersConvertToTheLensScale() {
        let markers = CleanUp.primeMarkers(cropFactor: 1.5)
        #expect(markers.map(\.equivalent) == [24, 28, 35, 50, 85, 135])
        #expect(markers.first { $0.equivalent == 35 }.map { ($0.asShot * 100).rounded() / 100 } == 23.33)
    }
}
