import Foundation

/// How a statistic can be drawn. The app maps each to a registered chart kind.
/// The raw values are what `chartStyle.<statistic id>` stores.
public enum ChartStyle: String, Sendable, Hashable, CaseIterable {
    case pie
    case bar
    /// M23-04: a grid of the statistic's bars by year (or month), a darker cell for more
    /// photos (`OverTimeSummary`). Its rows and list are the bar chart's.
    case overTime
}

/// One of the statistics on the strip: a definition (dimension, measure,
/// chart styles), not a view. The statistics screen is a list of these.
public struct Statistic: Sendable, Hashable, Identifiable {
    public enum BarDirection: Sendable, Hashable { case horizontal, vertical }

    public let id: String
    /// Position on the strip, from 1: its tab's number (M32-02: the four views of tab 04 are 4).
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
    /// M32-04: the list has a row for every value with photos, nothing folded (Apertures: one
    /// row per third of a stop).
    public let listsEveryValue: Bool

    public init(
        id: String, number: Int, title: String, headline: String, dimension: Dimension,
        measure: Measure = .itemCount, charts: [ChartStyle], barDirection: BarDirection,
        unknownLabel: String, itemNoun: String, fillsYearGaps: Bool = false, listsEveryValue: Bool = false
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
        self.listsEveryValue = listsEveryValue
    }

    public var defaultChart: ChartStyle { charts[0] }

    /// The dimension to group by. Focal lengths with no lens picked groups by
    /// 35mm equivalent, so phone and full-frame millimetres share one scale;
    /// with one lens picked, by focal length as shot. M32-04: Apertures with all lenses
    /// leaves phones and tablets out; with one lens picked it counts every photo with it, a
    /// phone's lens too; over time (`overTime`) its rows are whole stops.
    public func dimension(lens: String?, overTime: Bool = false) -> Dimension {
        if dimension.id == Dimension.focalLength.id, lens == nil { return .focalLength35 }
        if dimension.id == Dimension.apertureThird.id {
            switch (lens == nil, overTime) {
            case (true, false): return .apertureThird
            case (false, false): return .apertureThirdAllCameras
            case (true, true): return .apertureStop
            case (false, true): return .apertureStopAllCameras
            }
        }
        // M33-03: Stops down as Apertures: phones left out with all lenses; whole stops over time.
        if dimension.id == Dimension.stopsDown.id {
            switch (lens == nil, overTime) {
            case (true, false): return .stopsDown
            case (false, false): return .stopsDownAllCameras
            case (true, true): return .stopsDownStop
            case (false, true): return .stopsDownStopAllCameras
            }
        }
        return dimension
    }

    /// M32-03: the statistics with the lens picker; one picked lens is shared by them.
    public static let lensPickerIds: Set<String> = ["focalLengths", "apertures", "stopsDown"]
    public var hasLensPicker: Bool { Self.lensPickerIds.contains(id) }
    /// The same statistic grouped by another dimension, for summarising what
    /// `dimension(lens:)` returned.
    public func withDimension(_ dimension: Dimension) -> Statistic {
        Statistic(id: id, number: number, title: title, headline: headline, dimension: dimension, measure: measure,
                  charts: charts, barDirection: barDirection, unknownLabel: unknownLabel, itemNoun: itemNoun,
                  fillsYearGaps: fillsYearGaps, listsEveryValue: listsEveryValue)
    }

    public var canSwitch: Bool { charts.count > 1 }

    /// M23-04: the statistic can be drawn over time.
    public var hasOverTime: Bool { charts.contains(.overTime) }

    /// The kinds the chart switch offers, in the switch's order: Pie, Bars, Over time,
    /// only those the statistic has.
    public var switchKinds: [ChartStyle] { ChartStyle.allCases.filter(charts.contains) }

    /// M24-02: the kind after `style` in the switch's order, round again (View › Next Chart
    /// Kind, Command-E); `nil` where the statistic has one kind.
    public func nextChartKind(after style: ChartStyle) -> ChartStyle? {
        let kinds = switchKinds
        guard kinds.count > 1 else { return nil }
        let index = kinds.firstIndex(of: style) ?? kinds.count - 1
        return kinds[(index + 1) % kinds.count]
    }

    /// Years with a range of 24 months or fewer (M14-02): one bar per month,
    /// headed "Month".
    public func byMonth() -> Statistic {
        Statistic(id: id, number: number, title: title, headline: "Month", dimension: .month, measure: measure,
                  charts: charts, barDirection: barDirection, unknownLabel: unknownLabel, itemNoun: "months",
                  fillsYearGaps: fillsYearGaps)
    }

    /// The label shown for a group key.
    public func label(for key: String) -> String {
        if key == dimension.unknownKey { return unknownLabel }
        switch dimension.id {
        case Dimension.camera.id: return CleanUp.splitCameraKey(key).camera
        case Dimension.phoneCamera.id: return PhoneCamera(rawValue: key)?.displayName ?? key
        case Dimension.focalRange.id, Dimension.focalRangeFileOnly.id: return Self.focalRangeLabel(key)
        case Dimension.focalLength.id, Dimension.focalLength35.id: return "\(key) mm"
        case Dimension.lens.id, Dimension.lensName.id: return CleanUp.phoneLensLabel(key) ?? key
        case Dimension.month.id: return Month(key: key)?.shortLabel ?? key
        case _ where dimension.isAperture: return ApertureScale.label(key)
        case _ where dimension.isStopsDown: return StopsDown.label(key, wholeStops: dimension.isStopsDownByStop)
        case Dimension.stopsDownSplit.id: return key == ApertureScale.phoneKey ? "Phone" : StopsDown.label(key, wholeStops: true)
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
    /// The statistics, in the order the arrows walk them. M23-04: Over time on six of the eight
    /// of 1.0.0; not Years (its bars already run along time) nor Focal lengths (its own chart).
    /// M32-02: Lenses, Focal ranges, Focal lengths and Apertures are the views of one place on
    /// the strip, 04 Lenses, so they share its number; Years and Countries are 05 and 06.
    /// M32-04: Apertures, bars in thirds of a stop and Over time by whole stop, with the lens picker.
    public static let standard: [Statistic] = [
        Statistic(id: "brands", number: 1, title: "Brands", headline: "Brand", dimension: .brand,
                  charts: [.pie, .bar, .overTime], barDirection: .horizontal, unknownLabel: "Unknown brand", itemNoun: "brands"),
        Statistic(id: "cameras", number: 2, title: "Cameras", headline: "Camera", dimension: .camera,
                  charts: [.bar, .pie, .overTime], barDirection: .horizontal, unknownLabel: "Unknown camera", itemNoun: "cameras"),
        Statistic(id: "phoneCameras", number: 3, title: "Phone cameras", headline: "Phone camera", dimension: .phoneCamera,
                  charts: [.pie, .bar, .overTime], barDirection: .horizontal, unknownLabel: "Unknown phone camera", itemNoun: "phone cameras"),
        Statistic(id: "lenses", number: 4, title: "Lenses", headline: "Lens", dimension: .lensName,
                  charts: [.bar, .pie, .overTime], barDirection: .horizontal, unknownLabel: "Unknown lens", itemNoun: "lenses"),
        Statistic(id: "focalRanges", number: 4, title: "Focal ranges", headline: "Focal range", dimension: .focalRange,
                  charts: [.bar, .pie, .overTime], barDirection: .vertical, unknownLabel: "Unknown focal range", itemNoun: "ranges"),
        Statistic(id: "focalLengths", number: 4, title: "Focal lengths", headline: "Focal length", dimension: .focalLength,
                  charts: [.bar], barDirection: .vertical, unknownLabel: "Unknown focal length", itemNoun: "focal lengths"),
        Statistic(id: "apertures", number: 4, title: "Apertures", headline: "Aperture", dimension: .apertureThird,
                  charts: [.bar, .overTime], barDirection: .vertical, unknownLabel: "Unknown aperture", itemNoun: "apertures",
                  listsEveryValue: true),
        // M33-03: Stops down, the fifth view of 04 Lenses.
        Statistic(id: "stopsDown", number: 4, title: "Stops down", headline: "Stops down", dimension: .stopsDown,
                  charts: [.bar, .overTime], barDirection: .vertical, unknownLabel: "Unknown stops down", itemNoun: "stops",
                  listsEveryValue: true),
        Statistic(id: "years", number: 5, title: "Years", headline: "Year", dimension: .year,
                  charts: [.bar], barDirection: .vertical, unknownLabel: "Undated", itemNoun: "years", fillsYearGaps: true),
        Statistic(id: "countries", number: 6, title: "Countries", headline: "Country", dimension: .country,
                  charts: [.bar, .pie, .overTime], barDirection: .horizontal, unknownLabel: "Unknown country", itemNoun: "countries"),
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
    /// Years: every year before the axis starts (M6-05).
    public static let earlierKey = "\u{0}earlier"
    /// Focal lengths with all lenses: every length past the axis cap (M6-06).
    public static let longerKey = "\u{0}longer"
    /// Focal lengths with all lenses: every length before the axis floor (M7-01).
    public static let shorterKey = "\u{0}shorter"
}

// MARK: long tails

/// Rules that keep a handful of odd values from stretching an axis. The
/// folded values are counted in one bar, so the totals never change.
public enum AxisTails {
    /// The share of dated photos the years axis must hold (M6-05).
    public static let yearsShare = 0.995
    /// The share of photos the focal lengths axis must hold (M6-06).
    public static let focalShare = 0.99
    /// Tidy places to start or end the focal lengths axis, in millimetres.
    public static let tidyFocalLengths: [Double] = [
        8, 10, 12, 14, 16, 18, 20, 24, 28, 35, 50, 70, 85, 105, 135, 150, 200, 250, 300, 400, 500, 600, 800, 1000, 1200, 2000,
    ]


    /// The first year of the years axis, or `nil` to keep every year.
    ///
    /// The rule: take the earliest year from which on the years hold at least
    /// 99.5% of dated photos; then extend it back through every year that is
    /// next to one with photos, so a continuous run of real years is never
    /// cut. Only years separated from the rest by an empty year can fold.
    public static func firstYear(_ counts: [(year: Int, count: Int)]) -> Int? {
        let years = counts.filter { $0.count > 0 }.sorted { $0.year < $1.year }
        let total = years.reduce(0) { $0 + $1.count }
        guard total > 0 else { return nil }
        let allowed = Double(total) * (1 - yearsShare)
        var before = 0
        var start = years[0].year
        for entry in years {
            if Double(before + entry.count) > allowed { start = entry.year; break }
            before += entry.count
        }
        let present = Set(years.map(\.year))
        while present.contains(start - 1) { start -= 1 }
        return start > years[0].year ? start : nil
    }

    /// The last focal length of the axis, in millimetres, or `nil` to keep every one:
    /// the 99th percentile of photos, rounded up to a tidy value.
    public static func focalCap(_ counts: [(millimetres: Double, count: Int)]) -> Double? {
        let lengths = counts.filter { $0.count > 0 }.sorted { $0.millimetres < $1.millimetres }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0, let longest = lengths.last?.millimetres else { return nil }
        var running = 0
        var percentile = longest
        for entry in lengths {
            running += entry.count
            if Double(running) >= Double(total) * focalShare { percentile = entry.millimetres; break }
        }
        let cap = tidyFocalLengths.first { $0 >= percentile } ?? percentile
        return longest > cap ? cap : nil
    }

    /// The first focal length of the axis, in millimetres, or `nil` to keep every one:
    /// the 1st percentile of photos, rounded down to a tidy value (M7-01). On a
    /// logarithmic axis a few stray 2 mm values would otherwise take a third of the width.
    public static func focalFloor(_ counts: [(millimetres: Double, count: Int)]) -> Double? {
        let lengths = counts.filter { $0.count > 0 }.sorted { $0.millimetres < $1.millimetres }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0, let shortest = lengths.first?.millimetres else { return nil }
        var running = 0
        var percentile = shortest
        for entry in lengths {
            running += entry.count
            if Double(running) >= Double(total) * (1 - focalShare) { percentile = entry.millimetres; break }
        }
        guard let floor = tidyFocalLengths.last(where: { $0 <= percentile }) else { return nil }
        return shortest < floor ? floor : nil
    }

    /// `groups` with the long tail of years or focal lengths folded into one group.
    /// With a date range set, Years folds only what lies before the range's
    /// track (`timeAxis.start`), by year or by month, whatever the range holds.
    static func fold(_ groups: [GroupCount], statistic: Statistic, timeAxis: TimeAxis? = nil) -> [GroupCount] {
        let known = groups.filter { !$0.isUnknown }
        let unknown = groups.filter(\.isUnknown)
        // M32-04: what lies beyond f/1 counts in f/1's bar, which then says so; f/32 the same.
        if statistic.dimension.isAperture, !statistic.dimension.isApertureByStop {
            var merged = known
            for (beyond, end) in [(ApertureScale.widerKey, ApertureScale.thirds.first!), (ApertureScale.narrowerKey, ApertureScale.thirds.last!)] {
                guard let index = merged.firstIndex(where: { $0.key == beyond }) else { continue }
                let both = merged.filter { $0.key == beyond || $0.key == end }.reduce(0) { $0 + $1.value }
                merged[index] = GroupCount(key: beyond, value: both, isUnknown: false)
                merged.removeAll { $0.key == end }
            }
            return merged + unknown
        }
        if statistic.fillsYearGaps, let timeAxis {
            let before: (GroupCount) -> Bool = statistic.dimension.id == Dimension.month.id
                ? { Month(key: $0.key).map { $0 < timeAxis.start } ?? false }
                : { Int($0.key).map { $0 < timeAxis.start.year } ?? false }
            let earlier = known.filter(before)
            guard !earlier.isEmpty else { return groups }
            let folded = GroupCount(key: SummaryRow.earlierKey, value: earlier.reduce(0) { $0 + $1.value }, isUnknown: false)
            return [folded] + known.filter { !before($0) } + unknown
        }
        if statistic.fillsYearGaps {
            let counts = known.compactMap { group in Int(group.key).map { ($0, Int(group.value)) } }
            guard let first = firstYear(counts) else { return groups }
            let earlier = known.filter { Int($0.key).map { $0 < first } ?? false }
            let kept = known.filter { !(Int($0.key).map { $0 < first } ?? false) }
            let folded = GroupCount(key: SummaryRow.earlierKey, value: earlier.reduce(0) { $0 + $1.value }, isUnknown: false)
            return [folded] + kept + unknown
        }
        if statistic.dimension.id == Dimension.focalLength35.id {
            let counts = known.compactMap { group in Double(group.key).map { ($0, Int(group.value)) } }
            let floor = focalFloor(counts), cap = focalCap(counts)
            guard floor != nil || cap != nil else { return groups }
            let below = { (group: GroupCount) in floor.map { f in Double(group.key).map { $0 < f } ?? false } ?? false }
            let above = { (group: GroupCount) in cap.map { c in Double(group.key).map { $0 > c } ?? false } ?? false }
            let kept = known.filter { !below($0) && !above($0) }
            func folded(_ key: String, _ groups: [GroupCount]) -> [GroupCount] {
                groups.isEmpty ? [] : [GroupCount(key: key, value: groups.reduce(0) { $0 + $1.value }, isUnknown: false)]
            }
            return folded(SummaryRow.shorterKey, known.filter(below)) + kept + folded(SummaryRow.longerKey, known.filter(above)) + unknown
        }
        return groups
    }
}

/// A statistic's numbers, ready to draw.
public struct StatisticSummary: Sendable, Hashable {
    /// Largest first. A ranking folds where its chart does; anything else
    /// keeps `listLimit` rows, then "Smaller items".
    public let listRows: [SummaryRow]
    /// In the chart's order: largest first, or key order for ordered dimensions.
    public let chartRows: [SummaryRow]
    /// Items with a known value: what the chart covers.
    public let total: Int
    /// Items counted under the unknown key.
    public let unknown: Int
    /// M28-01: the list's rows as a share card takes them, folded as 1.3.0 folds the list, so
    /// a "Smaller items" of one item is kept: a card folds its own list by its own rule, and
    /// the no-fold-of-one rule is the screen's list only. Equal to `listRows` but there.
    public let cardListRows: [SummaryRow]
    /// M28-01: the items the list's "Smaller items" holds, largest first (the chart's order
    /// for equals), each as a row of its own with its share of `total`; at most `smallerLimit`.
    /// Empty when the list has no "Smaller items".
    public let smallerRows: [SummaryRow]
    /// How many items the list's "Smaller items" holds, those past `smallerLimit` included.
    public let smallerCount: Int
    /// What lies past the `smallerLimit` largest folded items: how many and their photos.
    public let smallerBeyond: Beyond?
    /// M32-04: items the dimension counts under its `leftOutKey`, left out of the chart, the
    /// list and the totals (Apertures with all lenses: phones and tablets), for the line under it.
    public let leftOut: Int

    /// The folded items past the ones listed when "Smaller items" is opened (M28-01):
    /// "AND 112 MORE · 340 PHOTOS".
    public struct Beyond: Sendable, Hashable {
        public let items: Int
        public let photos: Int
    }

    /// The most rows "Smaller items" opens into (M28-01).
    public static let smallerLimit = 200

    /// The list's "Smaller items" row, if it has one.
    public var smallerRow: SummaryRow? { listRows.last(where: \.isOther) }

    private static func label(_ key: String, _ statistic: Statistic) -> String {
        switch key {
        case SummaryRow.otherKey: "Smaller items"
        case SummaryRow.earlierKey: "Earlier"
        case SummaryRow.longerKey: "Longer"
        case SummaryRow.shorterKey: "Shorter"
        default: statistic.label(for: key)
        }
    }

    /// Slices in a pie, including "Other".
    public static let maxPieSlices = 8
    /// Rows in the list before the rest fold, for statistics drawn in key order.
    public static let listLimit = 7

    /// `timeAxis` is given for Years while a date range is set (M14-02); with
    /// none, Years folds and fills exactly as with no range.
    public init(groups: [GroupCount], statistic: Statistic, chart: ChartStyle, timeAxis: TimeAxis? = nil) {
        let leftOutKey = statistic.dimension.leftOutKey
        leftOut = groups.filter { $0.key == leftOutKey && !$0.isUnknown }.reduce(0) { $0 + Int($1.value) }
        // M33-03: Stops down's photos at ISO 3,200 or above count in their bar like any other.
        let unflagged = statistic.dimension.isStopsDown && !statistic.dimension.isStopsDownByStop ? StopsDown.foldHighISO(groups).groups : groups
        let groups = AxisTails.fold(unflagged.filter { $0.key != leftOutKey || $0.isUnknown }, statistic: statistic, timeAxis: timeAxis)
        let known = groups.filter { !$0.isUnknown }
        let total = known.reduce(0) { $0 + Int($1.value) }
        self.total = total
        unknown = groups.filter(\.isUnknown).reduce(0) { $0 + Int($1.value) }

        func row(_ key: String, _ value: Int) -> SummaryRow {
            SummaryRow(
                key: key, label: Self.label(key, statistic),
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
        /// M28-01: the list never folds a single item; where one would be folded, it is listed.
        func listFold(_ sorted: [GroupCount], keep: Int) -> [SummaryRow] {
            folded(sorted, keep: sorted.count == keep + 1 ? keep + 1 : keep)
        }

        let topN = statistic.dimension.topN
        // A folded tail ("Earlier", "Shorter", "Longer") always has its own row, after the largest and before the rest.
        let pinned = Set([SummaryRow.earlierKey, SummaryRow.shorterKey, SummaryRow.longerKey])
        let ranked = largestFirst.filter { !pinned.contains($0.key) }
        let tail = largestFirst.filter { pinned.contains($0.key) }
        // M32-04: a list of every value folds nothing.
        let keep = statistic.listsEveryValue ? ranked.count : min(Self.listLimit, topN ?? Self.listLimit) - tail.count
        func ordered(_ top: [SummaryRow]) -> [SummaryRow] {
            top.filter { !$0.isOther } + tail.map { row($0.key, Int($0.value)) } + top.filter(\.isOther)
        }
        let listed = ordered(listFold(ranked, keep: keep))
        let listedAsCard = ordered(folded(ranked, keep: keep))

        let chartRows: [SummaryRow]
        // M23-04: Over time draws the bar chart's rows, so it is summarised as bars.
        switch chart == .overTime ? .bar : chart {
        case .pie:
            chartRows = folded(largestFirst, keep: min(Self.maxPieSlices - 1, topN ?? Self.maxPieSlices - 1))
        case .bar where statistic.dimension.ordering == .countDescending:
            chartRows = folded(largestFirst, keep: topN ?? largestFirst.count)
        case .bar, .overTime:
            var rows = known.map { row($0.key, Int($0.value)) }
            if statistic.dimension.isAperture {
                // M32-04: every third (or whole stop) from the widest with photos to the narrowest, empty or not.
                let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
                rows = ApertureScale.chartKeys(present: Set(values.keys), wholeStops: statistic.dimension.isApertureByStop)
                    .map { values[$0] ?? row($0, 0) }
            } else if statistic.dimension.isStopsDown {
                // M33-03: every third (or whole stop) from wide open to the farthest with photos.
                let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
                rows = StopsDown.chartKeys(present: Set(values.keys), wholeStops: statistic.dimension.isStopsDownByStop)
                    .map { values[$0] ?? row($0, 0) }
            } else if statistic.fillsYearGaps, let months = timeAxis?.months {
                // Months: every month of the range, empty ones included, after Earlier.
                let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
                rows = rows.filter { $0.key == SummaryRow.earlierKey } + months.map { values[$0.key] ?? row($0.key, 0) }
            } else if statistic.fillsYearGaps, let first = rows.compactMap({ Int($0.key) }).min(), let last = rows.compactMap({ Int($0.key) }).max() {
                let present = Set(rows.map(\.key))
                rows += (first...last).map(String.init).filter { !present.contains($0) }.map { row($0, 0) }
                rows.sort { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
            }
            chartRows = rows
        }
        self.chartRows = chartRows
        // A ranking's list folds where its chart does (M14-03): the list scrolls,
        // so it no longer stops at seven. Timelines and focal buckets draw every
        // value, so their list keeps the seven largest and folds the rest.
        // M28-01: except that the list never folds a single item, which a chart may.
        let ranking = statistic.dimension.ordering == .countDescending
        let chartKept = chartRows.filter { !$0.isOther }.count
        let listRows = ranking
            ? (chartRows.last?.isOther == true && largestFirst.count == chartKept + 1
                ? chartRows.dropLast() + [row(largestFirst[chartKept].key, Int(largestFirst[chartKept].value))] : chartRows)
            : listed
        self.listRows = listRows
        cardListRows = ranking ? chartRows : listedAsCard
        // The items behind the list's "Smaller items", in the order they were ranked.
        let rest: [GroupCount] = listRows.last?.isOther == true
            ? Array((ranking ? largestFirst : ranked).dropFirst(listRows.filter { !$0.isOther && !pinned.contains($0.key) }.count))
            : []
        smallerCount = rest.count
        smallerRows = rest.prefix(Self.smallerLimit).map { row($0.key, Int($0.value)) }
        let beyond = rest.dropFirst(Self.smallerLimit)
        smallerBeyond = beyond.isEmpty ? nil : Beyond(items: beyond.count, photos: beyond.reduce(0) { $0 + Int($1.value) })
    }
}
