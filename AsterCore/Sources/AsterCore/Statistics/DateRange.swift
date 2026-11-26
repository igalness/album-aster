import Foundation

/// A calendar month. Stored and compared as its key, "2019-03".
public struct Month: Sendable, Hashable, Comparable, Strideable, Codable, CustomStringConvertible {
    /// Months since January of year 0.
    public let index: Int

    public init(year: Int, month: Int) {
        index = year * 12 + (month - 1)
    }

    private init(index: Int) { self.index = index }

    /// "2019-03"; `nil` for anything else.
    public init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard key.count == 7, parts.count == 2, parts[0].count == 4, let year = Int(parts[0]), let month = Int(parts[1]),
              (1...12).contains(month) else { return nil }
        self.init(year: year, month: month)
    }

    public var year: Int { index / 12 }
    /// 1 to 12.
    public var month: Int { index % 12 + 1 }
    public var key: String { String(format: "%04d-%02d", year, month) }
    public var description: String { key }

    private static let short = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    private static let long = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                               "October", "November", "December"]

    /// "MAR 19": a month's bar on Years.
    public var shortLabel: String { "\(Self.short[month - 1]) \(String(format: "%02d", year % 100))" }
    /// "MAR 2019": the range's label line.
    public var longLabel: String { "\(Self.short[month - 1]) \(year)" }
    /// "March 2019", for VoiceOver.
    public var spokenLabel: String { "\(Self.long[month - 1]) \(year)" }

    public static func < (a: Month, b: Month) -> Bool { a.index < b.index }
    public func advanced(by n: Int) -> Month { Month(index: index + n) }
    public func distance(to other: Month) -> Int { other.index - index }

    public init(from decoder: any Decoder) throws {
        let key = try decoder.singleValueContainer().decode(String.self)
        guard let month = Month(key: key) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a month: \(key)"))
        }
        self = month
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

/// The date range on the statistics screen (M14-02): whole months, from a
/// first to a last, each end optional. An open start also takes the photos
/// Years folds into "Earlier"; an open end reaches the newest photo, however
/// new. Undated photos are outside every range. "All time" is no range at all
/// (`FilterSet.dateRange == nil`), which has no date condition.
public struct DateRange: Sendable, Hashable, Codable {
    /// `nil`: from the very start, Earlier included.
    public var first: Month?
    /// `nil`: to the newest photo.
    public var last: Month?

    public init(first: Month?, last: Month?) {
        self.first = first
        self.last = last
    }

    /// The range moved onto `track`: a month off the track is clamped to it,
    /// an end at the track's end becomes open, and a range covering the whole
    /// track is all time (`nil`). The first month is the very start only when
    /// nothing lies before the track.
    public func clamped(to track: MonthHistogram) -> DateRange? {
        guard let start = track.start, let end = track.end else { return nil }
        var range = self
        if let first = range.first {
            let month = min(max(first, start), end)
            range.first = month == start && track.earlier == 0 ? nil : month
        }
        if let last = range.last {
            let month = min(max(last, start), end)
            range.last = month == end ? nil : month
        }
        if let first = range.first, let last = range.last, last < first { range.last = first }
        return range.first == nil && range.last == nil ? nil : range
    }

    /// The months the range covers on `track`, open ends filled in (an open
    /// start from the track's first month). `nil` when the track is empty.
    public func resolved(in track: MonthHistogram) -> ClosedRange<Month>? {
        guard let start = track.start, let end = track.end else { return nil }
        let from = min(max(first ?? start, start), end)
        let to = max(min(last ?? end, end), from)
        return from...to
    }

    /// Years shows one bar per month for a range of this many months or fewer.
    public static let monthsLimit = 24

    /// Whether Years draws months for this range on `track`.
    public func showsMonths(in track: MonthHistogram) -> Bool {
        guard clamped(to: track) != nil, let months = resolved(in: track) else { return false }
        return months.count <= Self.monthsLimit
    }

    /// The SQL condition for the range over `media_item` (aliased `m`), and its arguments.
    func condition() -> (sql: String, arguments: [String]) {
        var parts = ["\(Dimension.monthKeyExpression) IS NOT NULL"]
        var arguments: [String] = []
        if let first {
            parts.append("\(Dimension.monthKeyExpression) >= ?")
            arguments.append(first.key)
        }
        if let last {
            parts.append("\(Dimension.monthKeyExpression) <= ?")
            arguments.append(last.key)
        }
        return ("(" + parts.joined(separator: " AND ") + ")", arguments)
    }
}

/// Photos per month for the range's track (M14-02): from January of the first
/// year on the Years axis to the month of the newest dated photo.
public struct MonthHistogram: Sendable, Hashable {
    /// Dated photos per month, those before the track included.
    public let counts: [Month: Int]
    /// January of the first year on the Years axis; `nil` with no dated photos.
    public let start: Month?
    /// The newest dated photo's month.
    public let end: Month?
    /// Dated photos before the track: Years' "Earlier".
    public let earlier: Int
    /// Photos with no usable date.
    public let undated: Int

    public init(counts: [Month: Int], start: Month?, end: Month?, earlier: Int, undated: Int) {
        self.counts = counts
        self.start = start
        self.end = end
        self.earlier = earlier
        self.undated = undated
    }

    /// Every month on the track, empty ones included.
    public var months: [Month] {
        guard let start, let end, start <= end else { return [] }
        return Array(start...end)
    }

    public func count(_ month: Month) -> Int { counts[month] ?? 0 }

    public var isEmpty: Bool { start == nil }
}

/// How Years lays out its bars when a date range is set (M14-02).
public struct TimeAxis: Sendable, Hashable {
    /// The track's first month: anything before it is "Earlier", whatever the range.
    public let start: Month
    /// Months view: every month to draw, empty ones included. `nil` draws years.
    public let months: ClosedRange<Month>?

    public init(start: Month, months: ClosedRange<Month>? = nil) {
        self.start = start
        self.months = months
    }
}
