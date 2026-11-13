import Foundation

/// Focal lengths on a true millimetre scale (M7-01): logarithmic, so equal
/// ratios take equal widths (24 to 48 mm as wide as 100 to 200 mm), with the
/// folded Shorter and Longer bars just outside the range and tidy ticks.
public struct FocalAxis: Sendable, Hashable {
    /// How far outside the range the Shorter and Longer bars sit, as a ratio.
    public static let tailGap = 1.08
    /// The narrowest range, as a ratio, so a single focal length still gets an axis.
    static let minimumSpan = 1.6
    /// The least room between two tick labels, in points.
    public static let minimumTickGap = 34.0

    /// Tidy tick lengths, most important first. A tick from a later tier is
    /// added only where it has room, so the sequence always reads in steps a
    /// photographer knows (14, 24, 35, 50, 85, 135, 200, 300).
    public static let tickTiers: [[Double]] = [
        [14, 24, 35, 50, 85, 135, 200, 300, 400, 600, 1_000],
        [10, 12, 18, 28, 70, 105, 150, 250, 500, 800, 1_200, 2_000],
        [1, 1.5, 2, 3, 4, 5, 6, 8, 16, 20],
    ]

    /// The left and right edges, in millimetres.
    public let lower: Double
    public let upper: Double
    /// Where the Shorter and Longer bars sit, when the statistic has them.
    public let shorterAt: Double?
    public let longerAt: Double?
    /// The shortest and longest lengths on the axis itself.
    public let first: Double
    public let last: Double

    /// An axis over `lengths` (millimetres), with room for the folded tails.
    public init(lengths: [Double], shorter: Bool = false, longer: Bool = false) {
        let positive = lengths.filter { $0 > 0 }
        var low = positive.min() ?? 24, high = positive.max() ?? 24
        first = low
        last = high
        if high / low < Self.minimumSpan {
            let middle = (low * high).squareRoot(), half = Self.minimumSpan.squareRoot()
            low = middle / half
            high = middle * half
        }
        shorterAt = shorter ? low / Self.tailGap : nil
        longerAt = longer ? high * Self.tailGap : nil
        lower = shorterAt ?? low
        upper = longerAt ?? high
    }

    /// Where `millimetres` falls, from 0 at the left edge to 1 at the right.
    public func position(_ millimetres: Double) -> Double {
        (log(millimetres) - log(lower)) / (log(upper) - log(lower))
    }

    /// The share of the width between two lengths.
    public func share(from: Double, to: Double) -> Double { position(to) - position(from) }

    /// Tick lengths for a plot `plotWidth` points wide: `ends` first (a lens's
    /// shortest and longest), then each tier where its labels have room. The
    /// Shorter and Longer bars are labelled on a line of their own below.
    public func ticks(plotWidth: Double, ends: [Double] = []) -> [Double] {
        var kept: [Double] = []
        func fits(_ length: Double) -> Bool {
            guard length >= first * 0.999, length <= last * 1.001 else { return false }
            let x = position(length) * plotWidth
            return kept.map { position($0) * plotWidth }.allSatisfy { abs($0 - x) >= Self.minimumTickGap }
        }
        for end in ends where fits(end) { kept.append(end) }
        // A prime or a short zoom reads best with its own lengths only.
        if !ends.isEmpty, last / first < Self.minimumSpan { return kept.sorted() }
        for tier in Self.tickTiers {
            for length in tier where fits(length) { kept.append(length) }
        }
        return kept.sorted()
    }
}
