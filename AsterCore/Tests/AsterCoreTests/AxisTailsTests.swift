import Testing
@testable import AsterCore

/// M6-05: a handful of odd values fold into one bar instead of
/// stretching the axis; the counts still add up.
@Suite struct AxisTailsTests {
    private var years: Statistic { Statistic.standard.first { $0.id == "years" }! }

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
}
