import Testing
@testable import AsterCore

/// M6-05 and M6-06: a handful of odd values fold into one bar instead of
/// stretching the axis; the counts still add up.
@Suite struct AxisTailsTests {
    private var years: Statistic { Statistic.standard.first { $0.id == "years" }! }
    private var focalLengths: Statistic { Statistic.standard.first { $0.id == "focalLengths" }! }

    private func groups(_ pairs: [(String, Int)], unknown: Int = 0, unknownKey: String = "") -> [GroupCount] {
        pairs.map { GroupCount(key: $0.0, value: Double($0.1), isUnknown: false) }
            + (unknown > 0 ? [GroupCount(key: unknownKey, value: Double(unknown), isUnknown: true)] : [])
    }

    // MARK: years

    @Test func bogusEarlyYearsFoldIntoEarlier() {
        let pairs = [("1982", 4), ("1999", 1)] + (2005...2025).map { (String($0), 500) }
        let summary = StatisticSummary(groups: groups(pairs, unknown: 7), statistic: years, chart: .bar)
        #expect(summary.chartRows.first?.key == SummaryRow.earlierKey)
        #expect(summary.chartRows.first?.label == "Earlier")
        #expect(summary.chartRows.first?.value == 5)
        #expect(summary.chartRows[1].key == "2005")
        #expect(summary.chartRows.count == 1 + 21)
        #expect(summary.chartRows.map(\.value).reduce(0, +) == 5 + 21 * 500)
        #expect(summary.total == 5 + 21 * 500)
        #expect(summary.unknown == 7)
        // Earlier has its own list row, before the folded rest; the list adds up too.
        #expect(summary.listRows.count == 8)
        #expect(summary.listRows[6].key == SummaryRow.earlierKey)
        #expect(summary.listRows[7].isOther)
        #expect(summary.listRows.map(\.value).reduce(0, +) == summary.total)
    }

    @Test func aContinuousRunOfRealYearsIsNeverCut() {
        // 2003 holds under 0.5% but sits next to 2004: it is a real year.
        let pairs = [("2003", 3)] + (2004...2025).map { (String($0), 500) }
        #expect(AxisTails.firstYear(pairs.map { (Int($0.0)!, $0.1) }) == nil)
        let summary = StatisticSummary(groups: groups(pairs), statistic: years, chart: .bar)
        #expect(summary.chartRows.first?.key == "2003")
    }

    @Test func aLargeEarlyBlockStays() {
        // Film scans from the nineties: 3% of photos, kept on the axis with the gap filled.
        let pairs = [("1994", 300), ("1995", 300)] + (2010...2025).map { (String($0), 1_000) }
        #expect(AxisTails.firstYear(pairs.map { (Int($0.0)!, $0.1) }) == nil)
    }

    @Test func earlierMayExtendBackThroughAShortRun() {
        // Cut falls in 2010, which joins 2009 and 2008: the axis starts at 2008.
        let counts = [(1980, 2), (2008, 1), (2009, 1)] + (2010...2020).map { ($0, 100) }
        #expect(AxisTails.firstYear(counts) == 2008)
    }

    // MARK: focal lengths

    @Test func focalCapIsTheTidyNinetyNinthPercentile() {
        // 1,000 photos: 990 at 135 mm or shorter, then a long tail.
        let counts: [(Double, Int)] = [(24, 400), (50, 400), (135, 190), (300, 4), (450, 3), (600, 3)]
        #expect(AxisTails.focalCap(counts) == 135)
        // The percentile itself is untidy: 120 rounds up to 135.
        #expect(AxisTails.focalCap([(24, 980), (120, 15), (400, 5)]) == 135)
        // Nothing past the cap: nothing to fold.
        #expect(AxisTails.focalCap([(24, 50), (50, 50)]) == nil)
    }

    @Test func focalFloorIsTheTidyFirstPercentile() {
        // Lightroom's shape (M7-01): a few stray 2 and 3 mm values, real ultra wides from 11 mm.
        let counts: [(Double, Int)] = [(2, 1), (3, 24), (11, 13), (12, 887), (13, 677), (14, 2_770), (24, 5_000), (50, 1_000)]
        #expect(AxisTails.focalFloor(counts) == 12)
        // The percentile itself is untidy: 13 rounds down to 12, and nothing is shorter.
        #expect(AxisTails.focalFloor([(13, 100), (24, 900)]) == nil)
        #expect(AxisTails.focalFloor([(13, 100), (24, 900), (4, 1)]) == 12)
    }

    @Test func shortFocalLengthsFoldIntoShorter() {
        let pairs = [("3", 2), ("12", 300), ("24", 400), ("50", 298)]
        let summary = StatisticSummary(groups: groups(pairs), statistic: focalLengths.withDimension(.focalLength35), chart: .bar)
        #expect(summary.chartRows.map(\.key) == [SummaryRow.shorterKey, "12", "24", "50"])
        #expect(summary.chartRows.first?.label == "Shorter")
        #expect(summary.chartRows.first?.value == 2)
        #expect(summary.total == 1_000)
        // Shorter has its own list row, like Longer.
        #expect(summary.listRows.contains { $0.key == SummaryRow.shorterKey })
        #expect(summary.listRows.map(\.value).reduce(0, +) == summary.total)
    }

    @Test func longFocalLengthsFoldIntoLonger() {
        let pairs = [("24", 400), ("50", 400), ("135", 190), ("300", 4), ("450", 3), ("600", 3)]
        let summary = StatisticSummary(groups: groups(pairs, unknown: 9, unknownKey: "unknown"), statistic: focalLengths.withDimension(.focalLength35), chart: .bar)
        #expect(summary.chartRows.map(\.key) == ["24", "50", "135", SummaryRow.longerKey])
        #expect(summary.chartRows.last?.label == "Longer")
        #expect(summary.chartRows.last?.value == 10)
        #expect(summary.total == 1_000)
        #expect(summary.unknown == 9)
    }

    @Test func oneLensKeepsEveryFocalLength() {
        let pairs = [("24", 400), ("50", 400), ("135", 190), ("300", 4), ("450", 3), ("600", 3)]
        let summary = StatisticSummary(groups: groups(pairs), statistic: focalLengths, chart: .bar)
        #expect(summary.chartRows.count == 6)
    }

    @Test func sampleLibraryFolds() throws {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(SampleSource()).sourceId
        let statistic = focalLengths.withDimension(.focalLength35)
        let groups = try Statistics(store: store).groupedCounts(.focalLength35, filters: FilterSet(sourceIds: [id]))
        let summary = StatisticSummary(groups: groups, statistic: statistic, chart: .bar)
        #expect(summary.chartRows.last?.key == SummaryRow.longerKey)
        #expect(summary.chartRows.map(\.value).reduce(0, +) == summary.total)
        // M7-01: the superzoom's long end is rare, so the axis ends at 250 mm, not 600.
        let counts = groups.filter { !$0.isUnknown }.compactMap { group in Double(group.key).map { ($0, Int(group.value)) } }
        #expect(AxisTails.focalCap(counts) == 250)
        #expect(AxisTails.focalFloor(counts) == nil)
    }
}
