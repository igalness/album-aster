import Foundation

/// How a statistic can be drawn. The app maps each to a registered chart kind.
public enum ChartStyle: String, Sendable, Hashable, CaseIterable {
    case pie
    case bar
}

/// One of the statistics on the strip: a definition (dimension, measure,
/// chart styles), not a view. The statistics screen is a list of these.
public struct Statistic: Sendable, Hashable, Identifiable {
    public enum BarDirection: Sendable, Hashable { case horizontal, vertical }

    public let id: String
    /// Position on the strip, from 1.
    public let number: Int
    /// The strip label: "Brands".
    public let title: String
    /// The headline under "Photos by": "Brand".
    public let headline: String
    public let dimension: Dimension
    public let measure: Measure
    /// Allowed styles, the default first. One style means no switch.
    public let charts: [ChartStyle]
    public let barDirection: BarDirection
    /// The totals line for items with no value: "Unknown camera".
    public let unknownLabel: String
    /// Plural noun for the folded row's second line: "All other cameras".
    public let itemNoun: String
    /// Fill every year between the first and last with a bar, even empty ones.
    public let fillsYearGaps: Bool

    public init(
        id: String, number: Int, title: String, headline: String, dimension: Dimension,
        measure: Measure = .itemCount, charts: [ChartStyle], barDirection: BarDirection,
        unknownLabel: String, itemNoun: String, fillsYearGaps: Bool = false
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.headline = headline
        self.dimension = dimension
        self.measure = measure
        self.charts = charts
        self.barDirection = barDirection
        self.unknownLabel = unknownLabel
        self.itemNoun = itemNoun
        self.fillsYearGaps = fillsYearGaps
    }

    public var defaultChart: ChartStyle { charts[0] }

    /// The dimension to group by. Focal lengths with no lens picked groups by
    /// 35mm equivalent, so phone and full-frame millimetres share one scale;
    /// with one lens picked, by focal length as shot.
    public func dimension(lens: String?) -> Dimension {
        if dimension.id == Dimension.focalLength.id, lens == nil { return .focalLength35 }
        return dimension
    }
    public var canSwitch: Bool { charts.count > 1 }

    /// The label shown for a group key.
    public func label(for key: String) -> String {
        if key == dimension.unknownKey { return unknownLabel }
        switch dimension.id {
        case Dimension.camera.id: return CleanUp.splitCameraKey(key).camera
        case Dimension.phoneCamera.id: return PhoneCamera(rawValue: key)?.displayName ?? key
        case Dimension.focalRange.id, Dimension.focalRangeFileOnly.id: return Self.focalRangeLabel(key)
        case Dimension.focalLength.id, Dimension.focalLength35.id: return "\(key) mm"
        case Dimension.lens.id, Dimension.lensName.id: return CleanUp.phoneLensLabel(key) ?? key
        default: return key
        }
    }

    static func focalRangeLabel(_ key: String) -> String {
        if key.hasPrefix("<") { return "Under \(key.dropFirst()) mm" }
        if key.hasSuffix("+") { return "\(key.dropLast()) mm and over" }
        return key.replacingOccurrences(of: "-", with: "–") + " mm"
    }
}

extension Statistic {
    /// The eight statistics of 1.0.0, in strip order.
    public static let standard: [Statistic] = [
        Statistic(id: "brands", number: 1, title: "Brands", headline: "Brand", dimension: .brand,
                  charts: [.pie, .bar], barDirection: .horizontal, unknownLabel: "Unknown brand", itemNoun: "brands"),
        Statistic(id: "cameras", number: 2, title: "Cameras", headline: "Camera", dimension: .camera,
                  charts: [.bar, .pie], barDirection: .horizontal, unknownLabel: "Unknown camera", itemNoun: "cameras"),
        Statistic(id: "phoneCameras", number: 3, title: "Phone cameras", headline: "Phone camera", dimension: .phoneCamera,
                  charts: [.pie, .bar], barDirection: .horizontal, unknownLabel: "Unknown phone camera", itemNoun: "phone cameras"),
        Statistic(id: "lenses", number: 4, title: "Lenses", headline: "Lens", dimension: .lensName,
                  charts: [.bar, .pie], barDirection: .horizontal, unknownLabel: "Unknown lens", itemNoun: "lenses"),
        Statistic(id: "focalRanges", number: 5, title: "Focal ranges", headline: "Focal range", dimension: .focalRange,
                  charts: [.bar, .pie], barDirection: .vertical, unknownLabel: "Unknown focal range", itemNoun: "ranges"),
        Statistic(id: "focalLengths", number: 6, title: "Focal lengths", headline: "Focal length", dimension: .focalLength,
                  charts: [.bar], barDirection: .vertical, unknownLabel: "Unknown focal length", itemNoun: "focal lengths"),
        Statistic(id: "years", number: 7, title: "Years", headline: "Year", dimension: .year,
                  charts: [.bar], barDirection: .vertical, unknownLabel: "Undated", itemNoun: "years", fillsYearGaps: true),
        Statistic(id: "countries", number: 8, title: "Countries", headline: "Country", dimension: .country,
                  charts: [.bar, .pie], barDirection: .horizontal, unknownLabel: "Unknown country", itemNoun: "countries"),
    ]
}

// MARK: summarising

/// One row of the list or one bar or slice of the chart.
public struct SummaryRow: Sendable, Hashable, Identifiable {
    /// The group key, or `SummaryRow.otherKey` for the folded row.
    public let key: String
    public let label: String
    public let value: Int
    /// Of the chart's total (items with a known value).
    public let share: Double
    public var isOther: Bool { key == Self.otherKey }
    public var id: String { key }

    public static let otherKey = "\u{0}other"
}

/// A statistic's numbers, ready to draw.
public struct StatisticSummary: Sendable, Hashable {
    /// Largest first: at most `listLimit` rows, then "Smaller items".
    public let listRows: [SummaryRow]
    /// In the chart's order: largest first, or key order for ordered dimensions.
    public let chartRows: [SummaryRow]
    /// Items with a known value: what the chart covers.
    public let total: Int
    /// Items counted under the unknown key.
    public let unknown: Int

    /// Slices in a pie, including "Other".
    public static let maxPieSlices = 8
    /// Rows in the list before the rest fold.
    public static let listLimit = 7

    public init(groups: [GroupCount], statistic: Statistic, chart: ChartStyle) {
        let known = groups.filter { !$0.isUnknown }
        let total = known.reduce(0) { $0 + Int($1.value) }
        self.total = total
        unknown = groups.filter(\.isUnknown).reduce(0) { $0 + Int($1.value) }

        func row(_ key: String, _ value: Int) -> SummaryRow {
            SummaryRow(
                key: key, label: key == SummaryRow.otherKey ? "Smaller items" : statistic.label(for: key),
                value: value, share: total > 0 ? Double(value) / Double(total) : 0
            )
        }
        let largestFirst = known.enumerated().sorted {
            $0.element.value != $1.element.value ? $0.element.value > $1.element.value : $0.offset < $1.offset
        }.map(\.element)
        func folded(_ sorted: [GroupCount], keep: Int) -> [SummaryRow] {
            guard sorted.count > keep else { return sorted.map { row($0.key, Int($0.value)) } }
            let rest = sorted.dropFirst(keep).reduce(0) { $0 + Int($1.value) }
            return sorted.prefix(keep).map { row($0.key, Int($0.value)) } + [row(SummaryRow.otherKey, rest)]
        }

        let topN = statistic.dimension.topN
        listRows = folded(largestFirst, keep: min(Self.listLimit, topN ?? Self.listLimit))

        switch chart {
        case .pie:
            chartRows = folded(largestFirst, keep: min(Self.maxPieSlices - 1, topN ?? Self.maxPieSlices - 1))
        case .bar where statistic.dimension.ordering == .countDescending:
            chartRows = folded(largestFirst, keep: topN ?? largestFirst.count)
        case .bar:
            var rows = known.map { row($0.key, Int($0.value)) }
            if statistic.fillsYearGaps, let first = rows.compactMap({ Int($0.key) }).min(), let last = rows.compactMap({ Int($0.key) }).max() {
                let present = Set(rows.map(\.key))
                rows += (first...last).map(String.init).filter { !present.contains($0) }.map { row($0, 0) }
                rows.sort { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
            }
            chartRows = rows
        }
    }
}
