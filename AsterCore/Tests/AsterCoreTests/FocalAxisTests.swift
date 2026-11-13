import Foundation
import Testing
@testable import AsterCore

/// M7-01: focal lengths on a logarithmic millimetre axis, with tidy ticks.
@Suite struct FocalAxisTests {
    /// Lightroom's shape with all lenses: Shorter, 12 to 300 mm, Longer.
    private let lightroom = FocalAxis(lengths: [12, 13, 14, 24, 35, 50, 85, 135, 200, 300], shorter: true, longer: true)

    @Test func positionsAreLogarithmic() {
        let axis = FocalAxis(lengths: [10, 1_000])
        #expect(abs(axis.position(10)) < 1e-9)
        #expect(abs(axis.position(100) - 0.5) < 1e-9)
        #expect(abs(axis.position(1_000) - 1) < 1e-9)
        // Equal ratios take equal widths.
        #expect(abs((axis.position(48) - axis.position(24)) - (axis.position(200) - axis.position(100))) < 1e-9)
    }

    @Test func tailsSitJustOutsideTheRange() throws {
        let shorter = try #require(lightroom.shorterAt), longer = try #require(lightroom.longerAt)
        #expect(shorter < 12 && longer > 300)
        #expect(lightroom.position(shorter) == 0)
        #expect(abs(lightroom.position(longer) - 1) < 1e-9)
        #expect(FocalAxis(lengths: [24, 70]).shorterAt == nil)
        #expect(FocalAxis(lengths: [24, 70]).longerAt == nil)
    }

    @Test func fourteenToOneThirtyFiveTakesMostOfTheWidth() {
        // The old axis gave one equal slot per length: about 58% on Lightroom.
        #expect(lightroom.share(from: 14, to: 135) > 0.66)
        let sample = FocalAxis(lengths: [13, 24, 50, 84, 224], longer: true)
        #expect(sample.share(from: 14, to: 135) > 0.70)
    }

    @Test func ticksAreTidyInOrderAndApart() {
        let width = 700.0
        let ticks = lightroom.ticks(plotWidth: width)
        let tidy = Set(FocalAxis.tickTiers.flatMap { $0 })
        #expect(ticks.allSatisfy(tidy.contains))
        #expect(ticks == ticks.sorted())
        for wanted in [14.0, 24, 35, 50, 85, 135, 200, 300] { #expect(ticks.contains(wanted), "\(wanted)") }
        let positions = ticks.map { lightroom.position($0) * width }
        for (a, b) in zip(positions.sorted(), positions.sorted().dropFirst()) {
            #expect(b - a >= FocalAxis.minimumTickGap - 1e-9)
        }
    }

    @Test func aNarrowChartKeepsTheMainTicks() {
        let ticks = lightroom.ticks(plotWidth: 360)
        #expect(ticks.contains(24) && ticks.contains(50) && ticks.contains(135))
        #expect(!ticks.isEmpty)
    }

    @Test func oneZoomKeepsItsEnds() {
        let axis = FocalAxis(lengths: [18, 23, 27, 35, 41, 55])
        let ticks = axis.ticks(plotWidth: 700, ends: [18, 55])
        #expect(ticks.first == 18 && ticks.last == 55)
        #expect(ticks.contains(24) && ticks.contains(35))
        #expect(ticks == ticks.sorted())
    }

    @Test func aPrimeGetsARangeAroundIt() {
        let axis = FocalAxis(lengths: [23])
        #expect(axis.lower < 23 && axis.upper > 23)
        #expect(abs(axis.position(23) - 0.5) < 1e-9)
        #expect(axis.ticks(plotWidth: 700, ends: [23]) == [23])
    }

    @Test func phoneLengthsAsShotGetTicksToo() {
        let axis = FocalAxis(lengths: [1.5, 5.1])
        let ticks = axis.ticks(plotWidth: 700, ends: [1.5, 5.1])
        #expect(ticks.first == 1.5 && ticks.last == 5.1)
        #expect(ticks.contains(2) || ticks.contains(3))
    }
}
