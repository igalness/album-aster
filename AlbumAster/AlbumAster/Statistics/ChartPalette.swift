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

    func colors(for rows: [SummaryRow], style: ChartStyle) -> [String: Color] {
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
