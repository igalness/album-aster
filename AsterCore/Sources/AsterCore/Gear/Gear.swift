import Foundation
import GRDB

// M28-03: My gear. The cameras and lenses found in a source, with when each was last used;
// the ones the user ticks as still owned; and from those one suggestion, "Take out today".
// A tick is the user's own data: it lives in the app's settings (`OwnedGearMemory`), never in
// the store, and no statistics query reads it.

/// A camera or a lens.
public enum GearKind: String, Sendable, Hashable, CaseIterable {
    case camera
    case lens
}

/// "I still own this": one camera or lens, by kind and by the clean name its statistic groups
/// it by (a camera's key "Fujifilm · X-T5", a lens's "XF23mmF2 R WR"). Belongs to the gear, not
/// to a source: a camera ticked under one source is ticked under every source that has it.
public struct GearMark: Sendable, Hashable {
    public let kind: GearKind
    public let name: String

    public init(kind: GearKind, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// The set of marks: everything the user has ticked.
public struct OwnedGear: Sendable, Hashable {
    public internal(set) var marks: Set<GearMark> = []
    /// What the stored value held that this version does not read: each mark's fields beyond its
    /// kind and name, and whole entries it cannot read, as JSON. Written back as they were.
    var fields: [GearMark: String] = [:]
    var unreadable: [String] = []

    public init() {}

    public func contains(_ mark: GearMark) -> Bool { marks.contains(mark) }

    /// Ticks or unticks `mark`. Unticking drops it with its own fields.
    public mutating func set(_ mark: GearMark, owned: Bool) {
        if owned {
            marks.insert(mark)
        } else {
            marks.remove(mark)
            fields[mark] = nil
        }
    }
}

/// The marks in the app's settings under `ownedGear`, as one value, like `SavedViewMemory`:
/// data in, data out. Forgiving: data that cannot be read gives no marks; an entry of a kind
/// this version does not know, and fields it does not know, are kept and written back.
public struct OwnedGearMemory: @unchecked Sendable {
    public let defaults: UserDefaults
    public static let key = "ownedGear"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> OwnedGear {
        var owned = OwnedGear()
        guard let data = defaults.data(forKey: Self.key),
              let items = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return owned }
        for item in items {
            guard let entry = item as? [String: Any], let kind = (entry["kind"] as? String).flatMap(GearKind.init(rawValue:)),
                  let name = entry["name"] as? String else {
                if let text = Self.json(item) { owned.unreadable.append(text) }
                continue
            }
            let mark = GearMark(kind: kind, name: name)
            owned.marks.insert(mark)
            let rest = entry.filter { $0.key != "kind" && $0.key != "name" }
            if !rest.isEmpty { owned.fields[mark] = Self.json(rest) }
        }
        return owned
    }

    public func save(_ owned: OwnedGear) {
        var items: [Any] = owned.unreadable.compactMap(Self.object)
        let marks = owned.marks.sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
        for mark in marks {
            var entry = owned.fields[mark].flatMap(Self.object) as? [String: Any] ?? [:]
            entry["kind"] = mark.kind.rawValue
            entry["name"] = mark.name
            items.append(entry)
        }
        guard !items.isEmpty else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys]) else { return }
        defaults.set(data, forKey: Self.key)
    }

    private static func json(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject([object]),
              let data = try? JSONSerialization.data(withJSONObject: [object], options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func object(_ text: String) -> Any? {
        ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any])?.first
    }
}

// MARK: days

/// A calendar day, as a capture date's first ten characters give it: "2019-04-02".
public struct Day: Sendable, Hashable, Comparable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// "2019-04-02"; `nil` for anything that is not a real day.
    public init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard key.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), day >= 1, day <= Self.length(of: month, in: year) else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Today in the user's calendar.
    public static func today(_ date: Date = Date(), calendar: Calendar = .current) -> Day {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return Day(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// Whole days from `earlier` to this day.
    public func days(since earlier: Day) -> Int { ordinal - earlier.ordinal }

    /// Whole calendar months from `earlier` to this day: the first of the month counts once the
    /// same day of the month is reached (the last day of a shorter month stands for a later one).
    public func months(since earlier: Day) -> Int {
        var months = (year - earlier.year) * 12 + (month - earlier.month)
        let reached = day >= min(earlier.day, Self.length(of: month, in: year))
        if !reached { months -= 1 }
        return max(0, months)
    }

    /// Days since 1 March of year 0 in the proleptic Gregorian calendar.
    private var ordinal: Int {
        let y = month <= 2 ? year - 1 : year
        let m = month <= 2 ? month + 9 : month - 3
        return 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1
    }

    static func length(of month: Int, in year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }
}

/// When gear was last used, in words: TODAY, YESTERDAY, N DAYS AGO (2 to 30), N MONTHS AGO
/// (1 to 23), then the year alone; NO DATE for gear with no dated photo. Drawn in capitals.
public enum LastUsed: Sendable, Hashable {
    case today
    case yesterday
    case days(Int)
    case months(Int)
    case year(Int)
    case noDate

    /// `last` against `today`; a day after today (never given by the query) reads as today.
    public init(_ last: Day?, today: Day) {
        guard let last else { self = .noDate; return }
        let days = today.days(since: last)
        switch days {
        case ...0: self = .today
        case 1: self = .yesterday
        case 2...30: self = .days(days)
        default:
            let months = max(1, today.months(since: last))
            self = months <= 23 ? .months(months) : .year(last.year)
        }
    }

    public var text: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .days(let n): "\(n) days ago"
        case .months(let n): n == 1 ? "1 month ago" : "\(n) months ago"
        case .year(let year): String(year)
        case .noDate: "No date"
        }
    }

    /// For VoiceOver: "last used 14 months ago", "no dated photo".
    public var spoken: String {
        switch self {
        case .noDate: "no dated photo"
        case .year(let year): "last used in \(year)"
        default: "last used \(text.lowercased())"
        }
    }

    /// M29-00f: the panel's line, "Last used 14 months ago"; a year reads "Last used in 2017",
    /// as VoiceOver says it (the list's column keeps the year alone). Drawn in capitals.
    public var panelText: String {
        let words = spoken
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

// MARK: the query

/// One camera or lens in a source: its photos, and its oldest and newest dated day.
public struct GearUse: Sendable, Hashable {
    public let kind: GearKind
    /// The clean name its statistic groups it by.
    public let name: String
    public let photos: Int
    /// `nil` when none of its photos has a day, before today and from 1975.
    public let first: Day?
    public let last: Day?
}

extension Statistics {
    /// The day a photo was taken, as a use of its gear (M37-00b: one rule for My gear and a lens's
    /// page): a capture date's first ten characters, a real day from 1975 to today; else NULL.
    /// One argument: today's `Day.key`.
    static let dayUsed = """
        CASE WHEN substr(m.capture_date, 1, 10) GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND substr(m.capture_date, 1, 10) BETWEEN '1975-01-01' AND ?
             THEN substr(m.capture_date, 1, 10) END
        """

    /// The one query My gear adds (M28-03): for the camera dimension and for the lens dimension,
    /// per clean name, the number of photos and the oldest and newest dated day, for `filters`
    /// with its date range (and lens) taken off. The same clean-up expressions, media kinds and
    /// sources as the statistics. A day is a capture date's first ten characters, a real day from
    /// 1975 to `today`: undated photos and days after today count as photos, not towards the days.
    public func gearUse(filters: FilterSet, today: Day) throws -> [GearUse] {
        try store.writer.read { db in
            try [(GearKind.camera, Dimension.camera), (.lens, Dimension.lensName)].flatMap { kind, dimension in
                try gearRows(db, kind: kind, dimension: dimension, filters: filters, today: today)
            }
        }
    }

    private func gearRows(_ db: Database, kind: GearKind, dimension: Dimension, filters: FilterSet, today: Day) throws -> [GearUse] {
        var (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds])
        if let inclusion = dimension.inclusion { conditions.append("(\(inclusion))") }
        let sql = """
            SELECT key, COUNT(*) AS photos, MIN(day) AS first, MAX(day) AS last FROM (
              SELECT \(dimension.keyExpression) AS key, \(Self.dayUsed) AS day
              FROM media_item m
              \(conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "))
            )
            WHERE key IS NOT NULL
            GROUP BY key
            """
        return try Row.fetchAll(db, sql: sql, arguments: StatementArguments([today.key] + arguments)).map { row in
            GearUse(kind: kind, name: row["key"], photos: row["photos"],
                    first: (row["first"] as String?).flatMap(Day.init(key:)), last: (row["last"] as String?).flatMap(Day.init(key:)))
        }
    }
}

// MARK: the list

/// The gear list of a source (M28-03): every camera and every lens its statistics name, a
/// phone's or tablet's own lenses left out, with the user's ticks; and the pick for today.
/// Everything the screen shows, in the core: the view only draws it.
public struct GearList: Sendable, Hashable {
    /// One camera or lens.
    public struct Row: Sendable, Hashable, Identifiable {
        public let kind: GearKind
        /// The clean name: what a tick is kept by.
        public let name: String
        /// As its list names it: "X-T5" (no brand), "XF23mmF2 R WR".
        public let label: String
        public let photos: Int
        public let first: Day?
        public let last: Day?
        public let ticked: Bool
        /// A phone or tablet (from the camera's device class): ticked, never picked.
        public let isPhoneOrTablet: Bool

        public var id: String { "\(kind.rawValue)\u{0}\(name)" }
        public var mark: GearMark { GearMark(kind: kind, name: name) }
        /// "since 2019": the year of its oldest dated photo.
        public var firstYear: Int? { first?.year }
        public func lastUsed(today: Day) -> LastUsed { LastUsed(last, today: today) }

        /// The second line the Cameras list gives a camera, "Fujifilm · mirrorless"; for a lens,
        /// `nil`: the Lenses list's "On Fujifilm cameras" comes from the lens brands the screen has.
        public var secondLine: String? {
            guard kind == .camera else { return nil }
            let deviceClass = CleanUp.deviceClass(cameraKey: name)
            return [CleanUp.splitCameraKey(name).brand, deviceClass == .unknown ? nil : deviceClass.displayName]
                .compactMap { $0 }.joined(separator: " · ")
        }

        /// M29-00f: the line its list gives it under its name, on the list and the panel alike: a
        /// camera's `secondLine`; a lens's "On Fujifilm cameras", from `Statistics.lensBrands`
        /// (`nil` for a lens with no brand there).
        public func secondLine(lensBrand: String?) -> String? {
            kind == .camera ? secondLine : lensBrand.map { "On \($0) cameras" }
        }
    }

    /// The most rows a view lists (M29-00d: Cameras, Lenses); then a line says how many more.
    public static let groupLimit = 500

    /// The Cameras view: every camera, most photos first (equals by the name shown), at most `groupLimit`.
    public let cameras: [Row]
    /// The Lenses view: every lens but a phone's or tablet's own, as cameras.
    public let lenses: [Row]
    /// Past `groupLimit`: how many more cameras and lenses.
    public let camerasBeyond: Int
    public let lensesBeyond: Int
    /// Mine: ticked gear found here, cameras and lenses together, longest unused first, undated last.
    public let mine: [Row]
    /// Every ticked mark, found here or not: for "None of your gear has photos in this source".
    private let anyTicked: Bool
    private let rows: [String: Row]

    public init(uses: [GearUse], owned: OwnedGear) {
        var all: [Row] = []
        for use in uses where use.photos > 0 {
            if use.kind == .lens, CleanUp.isDeviceLens(use.name) { continue }
            let mark = GearMark(kind: use.kind, name: use.name)
            let label = use.kind == .camera ? CleanUp.splitCameraKey(use.name).camera : (CleanUp.phoneLensLabel(use.name) ?? use.name)
            let deviceClass = use.kind == .camera ? CleanUp.deviceClass(cameraKey: use.name) : .unknown
            all.append(Row(kind: use.kind, name: use.name, label: label, photos: use.photos, first: use.first, last: use.last,
                           ticked: owned.contains(mark), isPhoneOrTablet: deviceClass.isPhone || deviceClass == .tablet))
        }
        let mostPhotos = all.sorted { $0.photos != $1.photos ? $0.photos > $1.photos : Self.byName($0, $1) }
        let cameras = mostPhotos.filter { $0.kind == .camera }, lenses = mostPhotos.filter { $0.kind == .lens }
        self.cameras = Array(cameras.prefix(Self.groupLimit))
        self.lenses = Array(lenses.prefix(Self.groupLimit))
        camerasBeyond = max(0, cameras.count - Self.groupLimit)
        lensesBeyond = max(0, lenses.count - Self.groupLimit)
        mine = all.filter(\.ticked).sorted(by: Self.longestUnusedFirst)
        anyTicked = !owned.marks.isEmpty
        rows = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Equal by the name shown, ignoring case, then by the clean name.
    static func byName(_ a: Row, _ b: Row) -> Bool {
        let x = a.label.lowercased(), y = b.label.lowercased()
        if x != y { return Array(x.utf8).lexicographicallyPrecedes(y.utf8) }
        return Array(a.name.utf8).lexicographicallyPrecedes(b.name.utf8)
    }

    /// Oldest last use first; equal days, fewer photos first, then by name; undated last.
    static func longestUnusedFirst(_ a: Row, _ b: Row) -> Bool {
        switch (a.last, b.last) {
        case (nil, nil): return byName(a, b)
        case (nil, _): return false
        case (_, nil): return true
        case let (x?, y?):
            if x != y { return x < y }
            if a.photos != b.photos { return a.photos < b.photos }
            return byName(a, b)
        }
    }

    /// The source has no camera or lens at all: the screen's usual empty state.
    public var isEmpty: Bool { cameras.isEmpty && lenses.isEmpty }

    /// The screen opens on Mine when something is ticked, else on Cameras (M29-00d).
    public var opensOnMine: Bool { anyTicked }

    /// A row of this list, by its mark.
    public func row(_ mark: GearMark) -> Row? { rows[Row(kind: mark.kind, name: mark.name, label: "", photos: 0, first: nil, last: nil,
                                                         ticked: false, isPhoneOrTablet: false).id] }

    /// A row by its id, for a view that keeps an order of ids while ticks change.
    public func row(id: String) -> Row? { rows[id] }

    /// The gear that can be picked: ticked, found here, dated, last used 30 days ago or more,
    /// not a phone or tablet; oldest last use first, then fewer photos, then by name.
    public func candidates(today: Day) -> [Row] {
        mine.filter { row in
            guard !row.isPhoneOrTablet, let last = row.last else { return false }
            return today.days(since: last) >= TakeOut.restDays
        }
    }

    /// "Take out today": the pick, or why there is none.
    public func takeOut(today: Day) -> TakeOut {
        guard !isEmpty else { return .noCameraDetails }
        guard anyTicked else { return .nothingTicked }
        guard !mine.isEmpty else { return .noneFound }
        let candidates = candidates(today: today)
        guard candidates.isEmpty else { return .pick(TakeOut.Pick(candidates: candidates)) }
        return mine.allSatisfy(\.isPhoneOrTablet) ? .onlyPhonesAndTablets : .allUsedRecently
    }
}

/// The panel of My gear: a pick for today, or the case with none, each with its own line.
public enum TakeOut: Sendable, Hashable {
    /// The candidates, today's pick first.
    case pick(Pick)
    /// Nothing ticked at all.
    case nothingTicked
    /// Ticked gear here, none of it a candidate: all of it used in the last 30 days.
    case allUsedRecently
    /// Ticked gear here, all of it phones or tablets.
    case onlyPhonesAndTablets
    /// Ticks, but none of the ticked gear has photos in this source.
    case noneFound
    /// The source has no camera details at all: the screen's usual empty state.
    case noCameraDetails

    /// Gear used fewer days ago than this is never suggested.
    public static let restDays = 30

    /// The candidates in order, and Another's steps through them. The step itself is the
    /// view's: it is not remembered, and opening the tab starts at the first.
    public struct Pick: Sendable, Hashable {
        public let candidates: [GearList.Row]
        /// Today's pick: the first.
        public var today: GearList.Row { candidates[0] }
        /// The candidate at `step`, coming round to the first after the last.
        public func candidate(at step: Int) -> GearList.Row { candidates[((step % candidates.count) + candidates.count) % candidates.count] }
        /// The step Another goes to.
        public func next(after step: Int) -> Int { (step + 1) % candidates.count }
        /// M29-04: Another as VoiceOver reads it, "Another, 2 of 6".
        public func another(at step: Int) -> String { "Another, \(position(at: step))" }
        /// "2 of 6", drawn in capitals.
        public func position(at step: Int) -> String {
            "\(((step % candidates.count) + candidates.count) % candidates.count + 1) of \(candidates.count)"
        }
    }

    /// M30-00b: Another's step whenever the ticks change (a tick, an untick, the pick unticked):
    /// the pick is the first candidate by the ranking again, and Another starts over at "1 of N".
    public static let stepAfterTicksChange = 0

    /// M29-03: Another's step in `new`, the candidates after a count lands with the same ticks (a
    /// rescan, a refresh during a scan), given the candidate `old` showed at `step`: the same gear
    /// wherever the new order puts it; if it was used and is no longer a candidate, the next one
    /// Another would have shown that still is, coming round; with no pick before, the first.
    /// Not for a change of ticks: that starts over (`stepAfterTicksChange`).
    public static func step(from old: Pick?, at step: Int, to new: Pick) -> Int {
        guard let old else { return 0 }
        let index = Dictionary(new.candidates.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for offset in 0..<old.candidates.count {
            if let found = index[old.candidate(at: step + offset).id] { return found }
        }
        return 0
    }

    /// The panel's line where there is no pick, word for word; `nil` for a pick and for the
    /// empty state, which the screen draws as every screen does.
    public var message: String? {
        switch self {
        case .nothingTicked: "Tick the cameras and lenses you still own. A pick for today appears here."
        case .allUsedRecently: "Nothing is gathering dust. Everything you own was used in the last 30 days."
        case .onlyPhonesAndTablets: "Phones and tablets are never picked. Tick a camera or a lens."
        case .noneFound: "None of your gear has photos in this source."
        case .pick, .noCameraDetails: nil
        }
    }
}

// MARK: the panel's years and "mostly" (M29-01)

/// What the take-out panel adds to a pick (M29-01), for every gear of a source at once, from
/// three split counts the screen's splits already make, at all time (no range, no lens):
/// Cameras by Lens (each camera's lenses, each lens's cameras), Cameras by Year and Lenses by
/// Year (each gear's photos a year). No new query.
public struct GearPanelCounts: Sendable, Hashable {
    /// Photos by partner, per gear: a camera's lenses, a lens's cameras; known partners only.
    let partners: [GearMark: [String: Int]]
    /// Photos with a partner known or not, per gear: what a share is of.
    let totals: [GearMark: Int]
    /// Photos a year, per gear (years Years counts: 1975 to this year).
    let years: [GearMark: [Int: Int]]
    /// The newest year the source has: where every years row ends. `nil` with nothing dated.
    public let newestYear: Int?

    public init(cameraByLens: [SplitCount], cameraByYear: [SplitCount], lensByYear: [SplitCount]) {
        var partners: [GearMark: [String: Int]] = [:]
        var totals: [GearMark: Int] = [:]
        for count in cameraByLens where count.value > 0 {
            let lens = count.splitKey.flatMap { $0.isEmpty ? nil : $0 }
            if !count.isUnknown {
                let camera = GearMark(kind: .camera, name: count.key)
                totals[camera, default: 0] += count.value
                if let lens { partners[camera, default: [:]][lens, default: 0] += count.value }
            }
            if let lens {
                let mark = GearMark(kind: .lens, name: lens)
                totals[mark, default: 0] += count.value
                if !count.isUnknown { partners[mark, default: [:]][count.key, default: 0] += count.value }
            }
        }
        var years: [GearMark: [Int: Int]] = [:]
        var newest: Int?
        for (kind, counts) in [(GearKind.camera, cameraByYear), (.lens, lensByYear)] {
            for count in counts where count.value > 0 {
                guard let year = count.splitKey.flatMap(Int.init) else { continue }
                newest = max(newest ?? year, year)
                if !count.isUnknown { years[GearMark(kind: kind, name: count.key), default: [:]][year, default: 0] += count.value }
            }
        }
        self.partners = partners
        self.totals = totals
        self.years = years
        newestYear = newest
    }

    /// The filters the panel counts with: the source's sources and media kinds, at all time.
    public static func filters(_ filters: FilterSet) -> FilterSet {
        var all = filters
        all.dateRange = nil
        all.lens = nil
        return all
    }
}

extension Statistics {
    /// M29-01: the panel's counts for `filters`' sources and media kinds, at all time.
    public func gearPanelCounts(filters: FilterSet) throws -> GearPanelCounts {
        let all = GearPanelCounts.filters(filters)
        return GearPanelCounts(cameraByLens: try splitCounts(.camera, by: .lensName, filters: all),
                               cameraByYear: try splitCounts(.camera, by: .year, filters: all),
                               lensByYear: try splitCounts(.lensName, by: .year, filters: all))
    }

    /// The same counts as `gearPanelCounts`, stopped when its task is cancelled (a count ahead).
    public func cancellableGearPanelCounts(filters: FilterSet) async throws -> GearPanelCounts {
        let all = GearPanelCounts.filters(filters)
        let byLens = try await cancellableSplitCounts(.camera, by: .lensName, filters: all)
        let cameraYears = try await cancellableSplitCounts(.camera, by: .year, filters: all)
        let lensYears = try await cancellableSplitCounts(.lensName, by: .year, filters: all)
        return GearPanelCounts(cameraByLens: byLens, cameraByYear: cameraYears, lensByYear: lensYears)
    }
}

/// The panel's years row (M29-01): a cell a year, from the gear's first year to the newest year
/// the source has, each its photos that year, on the row's own scale as Over time draws a cell.
public struct GearYears: Sendable, Hashable {
    public let first: Int
    public let last: Int
    /// Photos a year, `first` to `last`.
    public let counts: [Int]
    /// Each cell's fill, 0 (none: a dot) to `OverTimeSummary.fills`, scaled within the row.
    public let levels: [Int]

    /// `nil` for gear with no dated photo, or a source with no dated year after its first.
    public init?(row: GearList.Row, counts panel: GearPanelCounts) {
        guard let first = row.firstYear, let last = panel.newestYear, first <= last else { return nil }
        let perYear = panel.years[row.mark] ?? [:]
        let counts = (first...last).map { perYear[$0] ?? 0 }
        let filled = counts.filter { $0 > 0 }
        self.first = first
        self.last = last
        self.counts = counts
        levels = counts.map { OverTimeSummary.level($0, smallest: filled.min() ?? 0, largest: filled.max() ?? 0) }
    }

    public var years: [Int] { Array(first...last) }
}

/// The gear a camera or lens was used with most (M29-01): "mostly with XF23mmF2 R WR".
public struct GearPartner: Sendable, Hashable {
    /// What the partner is: a lens for a camera, a camera for a lens.
    public let kind: GearKind
    /// Its clean name.
    public let key: String
    /// As the line names it: a lens as it is, a camera with its brand, "Fujifilm X-T5".
    public let label: String
    public let photos: Int
    /// Of the gear's photos.
    public let share: Double

    public var text: String { kind == .lens ? "mostly with \(label)" : "mostly on \(label)" }
}

extension GearList.Row {
    /// "2,310 photos since 2019"; "12 photos" with no dated photo.
    public var photosSince: String {
        let photos = photos == 1 ? "1 photo" : "\(photos.formatted()) photos"
        return firstYear.map { "\(photos) since \(String($0))" } ?? photos
    }

    /// M29-04: what VoiceOver reads for its row: "X-T5, camera, Fujifilm · mirrorless, 2,310
    /// photos, last used 14 months ago", then ", today's pick" for the pick showing. Ticked or
    /// not is its value (`tickedValue`).
    public func spoken(lensBrand: String?, today: Day, isPick: Bool) -> String {
        [label, kind == .camera ? "camera" : "lens", secondLine(lensBrand: lensBrand), photos == 1 ? "1 photo" : "\(photos.formatted()) photos",
         lastUsed(today: today).spoken, isPick ? "today's pick" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    public var tickedValue: String { ticked ? "ticked" : "not ticked" }

    /// The panel's facts line: "2,310 photos since 2019 · mostly with XF23mmF2 R WR".
    public func facts(mostly: GearPartner?) -> String {
        [photosSince, mostly?.text].compactMap { $0 }.joined(separator: " · ")
    }

    /// Its partner by the rule 1.2.0's "mostly" line uses: the largest known value, ties in byte
    /// order. `nil` when no partner is known, or for a camera whose largest is a phone's or
    /// tablet's own lens.
    public func mostly(in counts: GearPanelCounts) -> GearPartner? {
        guard let cells = counts.partners[mark], let total = counts.totals[mark], total > 0 else { return nil }
        guard let largest = cells.filter({ $0.value > 0 }).sorted(by: {
            $0.value != $1.value ? $0.value > $1.value : Array($0.key.utf8).lexicographicallyPrecedes($1.key.utf8)
        }).first else { return nil }
        if kind == .camera, CleanUp.isDeviceLens(largest.key) { return nil }
        let label: String
        if kind == .camera {
            label = largest.key
        } else {
            let parts = CleanUp.splitCameraKey(largest.key)
            label = [parts.brand, parts.camera].compactMap { $0 }.joined(separator: " ")
        }
        return GearPartner(kind: kind == .camera ? .lens : .camera, key: largest.key, label: label, photos: largest.value,
                           share: Double(largest.value) / Double(total))
    }
}
