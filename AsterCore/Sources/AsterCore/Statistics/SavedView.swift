import Foundation

// M25-01: saved views. A saved view is a bookmark, not a mode: a name and the choices that
// make up what is on screen, each by id. Opening one does exactly what making those choices
// by hand would do (the app applies it through the setters the controls use). It holds no
// source: it opens on whichever source is open.

/// A name and the choices on the statistics screen. Without a name, the screen's state.
public struct SavedView: Sendable, Hashable {
    /// The user's own words; empty for the state of a screen.
    public var name: String
    /// The statistic's id ("cameras").
    public let statistic: String
    /// The remembered kind (`chartStyle.<id>`), kept even while a split draws bars; `nil`
    /// when a stored view's kind could not be read.
    public let chartKind: ChartStyle?
    /// The split's id ("lensName"), or none.
    public let split: String?
    /// The date range as chosen, open ends open; `nil` is all time.
    public let range: DateRange?
    /// The lens picked on Focal lengths; never held for another statistic.
    public let lens: String?

    /// The one statistic with a lens picker.
    public static let lensStatistic = "focalLengths"

    public init(name: String = "", statistic: String, chartKind: ChartStyle?, split: String?, range: DateRange?, lens: String?) {
        self.name = name
        self.statistic = statistic
        self.chartKind = chartKind
        self.split = split
        self.range = range
        self.lens = statistic == Self.lensStatistic ? lens : nil
    }

    /// Whether the screen's state `state` is this view: every choice equal, the name aside.
    /// The lens counts only on Focal lengths, the one statistic that holds one.
    public func matches(_ state: SavedView) -> Bool {
        statistic == state.statistic && chartKind == state.chartKind && split == state.split && range == state.range
            && lens == state.lens
    }

    /// The name the sheet suggests for this state: "Brands", "Cameras by Lens", "Lenses over
    /// time", "Cameras by Lens · 2019 – 2023", "Focal lengths · XF 23mm F2". The range is
    /// written as the band writes it, open ends as the oldest and newest photo's month on
    /// `histogram`, and as years when it runs from a January to a December. Longer than
    /// `SavedViews.nameLimit`: the range goes first, then the split, then the end is cut.
    public func suggestedName(in histogram: MonthHistogram) -> String {
        let title = Statistic.standard.first { $0.id == statistic }?.title ?? statistic
        let splitName = split.flatMap(Split.init(id:))?.name
        // With a split on, the chart is bars: the split names it.
        let plain = chartKind == .overTime ? "\(title) over time" : title
        let named = splitName.map { "\(title) by \($0)" } ?? plain
        let rangeText = range.map { Self.rangeText($0, in: histogram) }
        let candidates = [[named, lens, rangeText], [named, lens], [plain, lens]]
            .map { $0.compactMap { $0 }.joined(separator: " · ") }
        let fitting = candidates.first { $0.count <= SavedViews.nameLimit } ?? candidates.last!
        return SavedViews.cleanName(fitting)
    }

    /// The sheet's line under the name (M25-03): what will be kept, in words. "Cameras · Pie ·
    /// All time", "Cameras · split by Lens · 2019 – 2023": the statistic, the remembered kind,
    /// the split, the lens, the range or "All time". M26-00d: with a split it names no kind,
    /// as the chart is bars then whatever kind is remembered; the view still holds the kind.
    public func keptLine(in histogram: MonthHistogram) -> String {
        let title = Statistic.standard.first { $0.id == statistic }?.title ?? statistic
        let kind = split != nil ? nil : chartKind.map { ["pie": "Pie", "bar": "Bars", "overTime": "Over time"][$0.rawValue] ?? $0.rawValue }
        let splitName = split.flatMap(Split.init(id:)).map { "split by \($0.name)" }
        let rangeText = range.map { Self.rangeText($0, in: histogram) } ?? "All time"
        return [title, kind, splitName, lens, rangeText].compactMap { $0 }.joined(separator: " · ")
    }

    /// "MAR 2019 – AUG 2021", "2019 – 2023" from a January to a December, "2021", "APR 2021".
    static func rangeText(_ range: DateRange, in histogram: MonthHistogram) -> String {
        let from = range.first ?? histogram.counts.keys.min()
        let to = range.last ?? histogram.end
        guard let from, let to else {
            if let from { return "from \(from.longLabel)" }
            return to.map { "to \($0.longLabel)" } ?? "All time"
        }
        if from.month == 1, to.month == 12 {
            return from.year == to.year ? String(from.year) : "\(from.year) – \(to.year)"
        }
        return from == to ? from.longLabel : "\(from.longLabel) – \(to.longLabel)"
    }
}

/// The saved views, in the order saved: at most 20, names unique ignoring capitals and
/// spaces at either end, up to 40 characters.
public struct SavedViews: Sendable, Hashable {
    public static let limit = 20
    public static let nameLimit = 40

    public private(set) var views: [SavedView]

    /// Views as stored, cleaned by the rules: names trimmed and cut, empty names and
    /// repeated names dropped (the first kept), at most twenty.
    public init(_ views: [SavedView] = []) {
        var kept: [SavedView] = []
        for var view in views where kept.count < Self.limit {
            view.name = Self.cleanName(view.name)
            guard !view.name.isEmpty, !kept.contains(where: { Self.key($0.name) == Self.key(view.name) }) else { continue }
            kept.append(view)
        }
        self.views = kept
    }

    /// Trimmed, cut at 40 characters, trimmed again.
    public static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(nameLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What makes two names the same name: capitals and spaces at either end aside.
    static func key(_ name: String) -> String { cleanName(name).lowercased() }

    public var isFull: Bool { views.count >= Self.limit }

    public func index(named name: String) -> Int? {
        let key = Self.key(name)
        return views.firstIndex { Self.key($0.name) == key }
    }

    public func contains(named name: String) -> Bool { index(named: name) != nil }

    public enum SaveResult: Sendable, Equatable {
        case added
        /// The name existed: that view is replaced in its place.
        case replaced
        /// An empty name, or a new name with twenty views saved.
        case refused
    }

    /// Saves `view` under `name`: a new name at the end, an existing one in its place.
    @discardableResult
    public mutating func save(_ view: SavedView, as name: String) -> SaveResult {
        var view = view
        view.name = Self.cleanName(name)
        guard !view.name.isEmpty else { return .refused }
        if let index = index(named: view.name) {
            views[index] = view
            return .replaced
        }
        guard !isFull else { return .refused }
        views.append(view)
        return .added
    }

    public mutating func remove(named name: String) {
        if let index = index(named: name) { views.remove(at: index) }
    }

    /// The first view the screen's state matches: the one ticked.
    public func matching(_ state: SavedView) -> SavedView? { views.first { $0.matches(state) } }
}

/// The saved views in the app's settings, as one value under `savedViews` (like
/// `DateRangeMemory`): not in the store, so Reset forgets them with the other settings.
public struct SavedViewMemory: @unchecked Sendable {
    public let defaults: UserDefaults
    public static let key = "savedViews"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The views as stored. Forgiving: a view of an unknown statistic is dropped; an unknown
    /// kind, split or lens is read as none for that part; data that cannot be read gives none.
    public func load() -> SavedViews {
        guard let data = defaults.data(forKey: Self.key),
              let items = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return SavedViews() }
        return SavedViews(items.compactMap { ($0 as? [String: Any]).flatMap(Self.view) })
    }

    public func save(_ views: SavedViews) {
        guard !views.views.isEmpty else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        let items = views.views.map(Self.item)
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys]) else { return }
        defaults.set(data, forKey: Self.key)
    }

    private static func item(_ view: SavedView) -> [String: String] {
        var item = ["name": view.name, "statistic": view.statistic]
        item["chartKind"] = view.chartKind?.rawValue
        item["split"] = view.split
        item["first"] = view.range?.first?.key
        item["last"] = view.range?.last?.key
        item["lens"] = view.lens
        return item
    }

    private static func view(_ item: [String: Any]) -> SavedView? {
        guard let name = item["name"] as? String, let statistic = item["statistic"] as? String,
              Statistic.standard.contains(where: { $0.id == statistic }) else { return nil }
        let kind = (item["chartKind"] as? String).flatMap(ChartStyle.init(rawValue:))
        let split = (item["split"] as? String).flatMap { Split(id: $0) != nil ? $0 : nil }
        return SavedView(name: name, statistic: statistic, chartKind: kind, split: split, range: range(item),
                         lens: item["lens"] as? String)
    }

    /// A month that cannot be read makes the range all time, rather than a range the user never chose.
    private static func range(_ item: [String: Any]) -> DateRange? {
        var ends: [Month?] = []
        for key in ["first", "last"] {
            guard let value = item[key] else { ends.append(nil); continue }
            guard let text = value as? String, let month = Month(key: text) else { return nil }
            ends.append(month)
        }
        guard ends[0] != nil || ends[1] != nil else { return nil }
        return DateRange(first: ends[0], last: ends[1])
    }
}
