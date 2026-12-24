import Foundation

// M36-03: the page of one lens (1.6.0). `LensPage` is what the screen draws for one lens and one
// date range; inside it, `ItemPage` holds the parts a page of any one item has, so that a camera
// page can follow with the same parts. Everything comes from the counts the views use, with the
// same keys, asked together of the lens's photos (`LensPhotos`).

/// One of a page's small charts: its bars in the chart's order.
public struct PageCount: Sendable, Hashable {
    public let rows: [SummaryRow]
    /// The bar with the most photos, the first of equals; `nil` with no photo to show. Never
    /// the bar that folds the rest.
    public let largest: SummaryRow?
    /// Photos with a value: what the chart covers.
    public let total: Int
    /// Photos with none.
    public let unknown: Int
    /// How many different values the bars hold, the ones folded into the last bar too.
    public let values: Int

    public init(rows: [SummaryRow], total: Int, unknown: Int, values: Int? = nil) {
        self.values = values ?? rows.count
        self.rows = rows
        self.total = total
        self.unknown = unknown
        largest = rows.filter { !$0.isOther && $0.value > 0 }.reduce(nil) { best, row in
            best.map { row.value > $0.value ? row : $0 } ?? row
        }
    }

    init(_ summary: StatisticSummary) {
        self.init(rows: summary.chartRows, total: summary.total, unknown: summary.unknown)
    }

    /// The `keep` largest groups, then one bar with the rest.
    init(largest groups: [GroupCount], keep: Int, others: String, statistic: Statistic) {
        let known = groups.filter { !$0.isUnknown }
        let total = known.reduce(0) { $0 + Int($1.value) }
        func row(_ key: String, _ label: String, _ value: Int) -> SummaryRow {
            SummaryRow(key: key, label: label, value: value, share: total > 0 ? Double(value) / Double(total) : 0)
        }
        // The groups come largest first, equals by key.
        var rows = known.prefix(keep).map { row($0.key, statistic.label(for: $0.key), Int($0.value)) }
        let rest = known.dropFirst(keep).reduce(0) { $0 + Int($1.value) }
        if rest > 0 { rows.append(row(SummaryRow.otherKey, others, rest)) }
        self.init(rows: rows, total: total, unknown: groups.filter(\.isUnknown).reduce(0) { $0 + Int($1.value) }, values: known.count)
    }
}

/// The parts of a page about one item: a lens now, a camera later.
public struct ItemPage: Sendable, Hashable {
    /// The clean name its statistic groups it by, and the name shown.
    public let key: String
    public let label: String
    /// Its photos in the range, and the range's photos that name an item of its kind.
    public let photos: Int
    public let known: Int
    /// Its oldest and newest dated month, whatever the range: "First used" is a fact about the
    /// item, by My gear's rule (days after today do not count).
    public let firstUsed: Month?
    public let lastUsed: Month?
    /// Years' columns, or months in a range of 24 months or fewer.
    public let timeline: PageCount
    public let byMonth: Bool
    /// What it was used with: a lens's cameras, the four most used and "Others".
    public let companions: PageCount
    public let focalLengths: PageCount
    public let apertures: PageCount

    /// A prime only: its one focal length.
    public var focal: OneFocalLength?
    /// Lens only: how wide it opens; `nil` for a phone's lens, and where nothing says.
    public var widest: WidestAperture?
    /// Lens only: photos at ISO 3,200 or above, two or more stops down; `nil` where `widest` is.
    public var stopsLeft: Int?

    /// Of the photos that name an item of its kind.
    public var share: Double { known > 0 ? Double(photos) / Double(known) : 0 }

    /// What it was used with most, and that one's share of the item's photos.
    public struct MostlyWith: Sendable, Hashable {
        public let label: String
        public let value: Int
        public let share: Double
    }

    public var mostlyWith: MostlyWith? {
        guard let most = companions.largest, photos > 0 else { return nil }
        return MostlyWith(label: most.label, value: most.value, share: Double(most.value) / Double(photos))
    }

    /// The bar of `apertures` at the item's maximum; `nil` where it was never shot there.
    public var maximumKey: String? {
        guard let widest, let key = ApertureScale.thirdKey(widest.widest) else { return nil }
        let found = apertures.rows.contains { $0.key == key } ? key
            // F/1's bar when it also holds wider photos.
            : key == ApertureScale.thirds[0] ? ApertureScale.widerKey : key
        return apertures.rows.contains { $0.key == found && $0.value > 0 } ? found : nil
    }
}

/// The one focal length of a prime, in millimetres, and its 35mm equivalent where it is known: by
/// the median of its photos' crop factors, as Focal lengths draws a picked lens's axis. `nil` too
/// when its cameras have different sensor sizes.
public struct OneFocalLength: Sendable, Hashable {
    public let length: Double
    public let equivalent: Double?

    public init(length: Double, equivalent: Double?) {
        self.length = length
        self.equivalent = equivalent
    }
}

/// How wide a lens opens, and where that came from; two ends for a zoom whose maximum changes.
public struct WidestAperture: Sendable, Hashable {
    public let widest: Double
    public let narrowest: Double
    public let origin: LensMaximums.Origin
    /// The lens picker's rule: a difference that would show in one decimal.
    public var varies: Bool { abs(narrowest - widest) >= 0.05 }
}

/// Which arrangement a lens's page takes.
public enum LensKind: String, Sendable, Hashable, CaseIterable {
    case zoom, prime, phone
}

/// The page of one lens for one date range.
public struct LensPage: Sendable, Hashable {
    /// The lens by its clean name.
    public let lens: String
    /// `nil` for all time.
    public let range: DateRange?
    public let kind: LensKind
    public let item: ItemPage

    /// Cameras before "Others".
    public static let cameras = 4
}

extension Statistics {
    /// The page of `lens` for the sources and the range of `filters`; `track` is the range's
    /// track.
    public func lensPage(_ lens: String, filters: FilterSet, track: MonthHistogram, today: Day = .today()) throws -> LensPage {
        try lensPhotos(lens, filters: filters, today: today).page(range: filters.dateRange, track: track)
    }
}

extension LensPhotos {
    /// The lens's page for a range on `track`.
    public func page(range: DateRange?, track: MonthHistogram) -> LensPage {
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        // Years or months, from the lens's months.
        let byMonth = range?.showsMonths(in: track) ?? false
        let years = byMonth ? statistic("years").byMonth() : statistic("years")
        let axis = track.start.flatMap { start in range.map { TimeAxis(start: start, months: byMonth ? $0.resolved(in: track) : nil) } }
        let timeline = StatisticSummary(groups: Self.timeline(months.groups(in: range), byMonth: byMonth), statistic: years, chart: .bar, timeAxis: axis)
        func month(_ day: Day?) -> Month? { day.map { Month(year: $0.year, month: $0.month) } }
        func summary(_ id: String, _ counted: ByMonth) -> PageCount {
            PageCount(StatisticSummary(groups: counted.groups(in: range), statistic: statistic(id).withDimension(counted.dimension), chart: .bar))
        }
        return LensPage(lens: lens, range: range, kind: kind, item: ItemPage(
            key: lens, label: statistic("lenses").label(for: lens),
            photos: timeline.total + timeline.unknown, known: known.months.groups(in: range).reduce(0) { $0 + Int($1.value) },
            firstUsed: month(firstUsed), lastUsed: month(lastUsed),
            timeline: PageCount(timeline), byMonth: byMonth,
            companions: PageCount(largest: cameras.groups(in: range), keep: LensPage.cameras, others: "Others", statistic: statistic("cameras")),
            focalLengths: summary("focalLengths", focalLengths), apertures: summary("apertures", apertures),
            focal: focal, widest: widest, stopsLeft: stops.map { StopsDown.foldHighISO($0.groups(in: range)).onTheTable }))
    }

    /// Counts by month as Years' groups: added up by year, unless `byMonth`.
    private static func timeline(_ months: [GroupCount], byMonth: Bool) -> [GroupCount] {
        guard !byMonth else { return months }
        var groups: [GroupCount] = []
        for month in months {
            let key = month.isUnknown ? month.key : String(month.key.prefix(4))
            if let last = groups.last, last.key == key {
                groups[groups.count - 1] = GroupCount(key: key, value: last.value + month.value, isUnknown: month.isUnknown)
            } else {
                groups.append(GroupCount(key: key, value: month.value, isUnknown: month.isUnknown))
            }
        }
        return groups
    }
}

extension CleanUp {
    /// M36-03: the one focal length a lens's name gives: "XF23mmF2", "50.0 mm f/1.8", "25/F1.7",
    /// "1:1.7/28". `nil` for a zoom's name, and for one that gives none or more than one.
    public static func focalLength(fromLensName name: String) -> Double? {
        guard focalRange(fromLensName: name) == nil else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        for pattern in singleFocals {
            let found = Set(pattern.matches(in: name, range: range).compactMap { Range($0.range(at: 1), in: name).flatMap { Double(name[$0]) } })
            if found.count > 1 { return nil }
            if let focal = found.first, focal >= 1 { return focal }
        }
        return nil
    }
    private static let singleFocals = [
        #"(?<![\d.])(\d{1,4}(?:\.\d)?)\s?mm"#,
        #"(?<![\d.])(\d{1,4}(?:\.\d)?)\s?/\s?F\d"#,
        #"1:\d(?:\.\d{1,2})?/(\d{1,4})(?![\d.]|\s?[-–]\s?\d)"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
}
