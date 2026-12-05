import AsterCore
import SwiftUI

/// Colours for a chart's rows, by the rules in tokens.json and the spec:
/// - one colour per brand, the same in the brands, cameras and lenses charts;
///   a brand's second series is its lighter partner (the accent's is the 45% tint);
/// - elsewhere the largest series takes the accent and the rest the fixed neutrals;
/// - timelines and focal bars are one ink colour with the largest bar in the accent;
/// - "Smaller items" is always the palest neutral.
struct ChartPalette {
    let accent: AccentColors
    let statistic: Statistic
    let brandOrder: [String]
    let lensBrands: [String: String]

    private static let neutrals = Theme.chartNeutrals            // 111111 3D6BE6 8C887F 55524C 9DB4F2 CFCBC2
    private var bases: [RGB] { [accent.rgb, Self.neutrals[0], Self.neutrals[1], Self.neutrals[2]] }
    private var partners: [RGB] { [accent.tint, Self.neutrals[3], Self.neutrals[4], Self.neutrals[5]] }
    static let other = Theme.chartNeutrals[5]

    /// M23-05: the ramp of tokens.json for ordered values, lightest first: the accent at
    /// 25%, 50%, 75% and 100% over the panel colour. Over time's four fills.
    static func ramp(_ accent: AccentColors) -> [Color] {
        Theme.rampSteps.map { accent.rgb.mixed(with: RGB(hex: 0xF3F1EC), fraction: $0).color }
    }

    func colors(for rows: [SummaryRow], style: ChartStyle) -> [String: Color] {
        // M23-05: Over time's list rows are coloured as with Bars (until M24's strips).
        let style = style == .overTime ? .bar : style
        var result: [String: Color] = [:]
        let ordered = statistic.dimension.ordering != .countDescending
        if style == .bar && ordered {
            let largest = rows.max { $0.value < $1.value }?.key
            for row in rows { result[row.key] = (row.key == largest ? accent.rgb : Self.neutrals[0]).color }
        } else if let brandOf = brandLookup {
            var seen: [String: Int] = [:]
            for row in rows.sorted(by: { $0.value > $1.value }) where !row.isOther {
                let brand = brandOf(row.key)
                let rank = brand.flatMap { brandOrder.firstIndex(of: $0) } ?? brandOrder.count
                let series = seen[brand ?? "", default: 0]
                seen[brand ?? "", default: 0] += 1
                result[row.key] = color(rank: rank, series: series).color
            }
        } else {
            // The accent for the largest only; the rest cycle through the neutrals.
            let neutrals = Array(Self.neutrals.prefix(5))
            for (index, row) in rows.sorted(by: { $0.value > $1.value }).filter({ !$0.isOther }).enumerated() {
                result[row.key] = (index == 0 ? accent.rgb : neutrals[(index - 1) % neutrals.count]).color
            }
        }
        for row in rows where row.isOther { result[row.key] = Self.other.color }
        return result
    }

    /// The brand a row belongs to, for the statistics coloured by brand.
    private var brandLookup: ((String) -> String?)? {
        switch statistic.dimension.id {
        case Dimension.brand.id: { $0 }
        case Dimension.camera.id: { CleanUp.splitCameraKey($0).brand }
        case Dimension.lens.id, Dimension.lensName.id: { lensBrands[$0] }
        default: nil
        }
    }

    /// M19-04: a split's segment colours, by series id. Named series go by rank within
    /// the split (the accent, then #111111, #3D6BE6 and #9DB4F2), "Other" is the mid
    /// grey and "Unknown" the palest; all six are existing tokens. Ordered values (M25-04)
    /// take the ramp. A brand split
    /// knowingly sets aside a brand's own colour (spec-1.2.0, "Choices for Igal").
    func splitColors(_ split: SplitSummary?) -> [String: Color] {
        guard let split else { return [:] }
        return Dictionary(uniqueKeysWithValues: split.series.map { ($0.id, Self.splitColor($0.kind, accent: accent).color) })
    }

    /// M20-00: the text colour on each series' fill, by the rule for text on an accent
    /// fill (dark when the fill's luminance is above 0.3), for names inside segments.
    func splitTextColors(_ split: SplitSummary?) -> [String: Color] {
        guard let split else { return [:] }
        return Dictionary(uniqueKeysWithValues: split.series.map { series in
            (series.id, Self.splitColor(series.kind, accent: accent).luminance > 0.3 ? Theme.panelInk : Theme.ink)
        })
    }

    static func splitColor(_ kind: SplitSummary.Series.Kind, accent: AccentColors) -> RGB {
        switch kind {
        case .named(let rank): [accent.rgb, neutrals[0], neutrals[1], neutrals[4]][min(rank, 3)]
        // M25-04: an ordered value's fixed shade, the ramp spread evenly over its order from
        // the lightest step (25%, the shortest focal range) to the full accent (the longest).
        case .ordered(let step, let steps): accent.rgb.mixed(with: RGB(hex: 0xF3F1EC), fraction: orderedFraction(step: step, steps: steps))
        case .other: neutrals[2]
        case .unknown: neutrals[5]
        }
    }

    /// The ramp's share of the accent for step `step` of `steps`: 25% to 100%, evenly.
    static func orderedFraction(step: Int, steps: Int) -> Double {
        let lightest = Theme.rampSteps.first ?? 0.25, full = Theme.rampSteps.last ?? 1
        guard steps > 1 else { return full }
        return lightest + (full - lightest) * Double(min(max(step, 0), steps - 1)) / Double(steps - 1)
    }

    private func color(rank: Int, series: Int) -> RGB {
        if statistic.dimension.id == Dimension.brand.id {
            // Each brand is one series: the four brand colours, then the partners.
            let sequence = bases + partners.dropFirst()
            return sequence[min(rank, sequence.count - 1)]
        }
        guard rank < bases.count else { return [Self.neutrals[3], Self.neutrals[4]][series % 2] }
        return series.isMultiple(of: 2) ? bases[rank] : partners[rank]
    }
}
