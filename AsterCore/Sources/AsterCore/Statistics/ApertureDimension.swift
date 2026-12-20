import Foundation

/// M32-04: the standard scale of f-numbers in thirds of a stop, and the one clean-up function
/// from a stored f-number to its step on it (1.5.0, section 2).
///
/// A step is a third of a stop: f/1 is step 0, f/1.4 step 3, f/32 step 30, and step `i` is
/// exactly f/2^(i/6). A stored f-number goes to the nearest step in stops (half stops land on
/// a neighbour: f/1.7 on f/1.8, f/6.7 on f/6.3). Anything wider than f/1 counts at f/1, and
/// anything narrower than f/32 at f/32; those two say they are beyond. A step goes to its
/// nearest whole stop where a row or a colour must stand for a range: f/1.8 is in f/2, f/1.6
/// in f/1.4. Thirds never tie between two whole stops.
public enum ApertureScale {
    /// The steps as marked on lenses, widest first: f/1 to f/32.
    public static let thirds = ["1", "1.1", "1.2", "1.4", "1.6", "1.8", "2", "2.2", "2.5", "2.8", "3.2", "3.5", "4", "4.5",
                                "5", "5.6", "6.3", "7.1", "8", "9", "10", "11", "13", "14", "16", "18", "20", "22", "25", "29", "32"]
    /// The whole stops, widest first: every third step.
    public static let wholeStops = stride(from: 0, to: thirds.count, by: 3).map { thirds[$0] }

    /// The key of f/1's bar when it holds photos wider than f/1: "f/1 and wider".
    public static let widerKey = "<1"
    /// The key of f/32's bar when it holds photos narrower than f/32: "f/32 and narrower".
    public static let narrowerKey = ">32"
    /// With all lenses, the group phones and tablets are counted in, to be left out of the chart.
    public static let phoneKey = "phone"

    /// A step on the scale, and whether the f-number lay beyond the scale's end.
    public struct Third: Sendable, Hashable {
        public enum Beyond: Sendable, Hashable { case wider, narrower }
        /// 0 (f/1) to 30 (f/32).
        public let index: Int
        public let beyond: Beyond?

        public init(index: Int, beyond: Beyond?) {
            self.index = index
            self.beyond = beyond
        }
    }

    /// The step `fNumber` goes to; `nil` for no aperture (zero, negative or not a number).
    public static func third(_ fNumber: Double) -> Third? {
        guard fNumber.isFinite, fNumber > 0 else { return nil }
        if fNumber < 1 { return Third(index: 0, beyond: .wider) }
        if fNumber > 32 { return Third(index: thirds.count - 1, beyond: .narrower) }
        let index = Int((6 * log2(fNumber)).rounded())
        return Third(index: min(max(index, 0), thirds.count - 1), beyond: nil)
    }

    /// The whole stop a step goes to: 0 (f/1) to 10 (f/32).
    public static func wholeStop(ofThird index: Int) -> Int { Int((Double(index) / 3).rounded()) }

    /// The key of the bar `fNumber` counts in: "1.8", or `widerKey` and `narrowerKey` beyond the ends.
    public static func thirdKey(_ fNumber: Double) -> String? {
        guard let third = third(fNumber) else { return nil }
        switch third.beyond {
        case .wider: return widerKey
        case .narrower: return narrowerKey
        case nil: return thirds[third.index]
        }
    }

    /// The key of the whole stop `fNumber` counts in: "2" for f/1.8; f/1 and f/32 hold what lies beyond.
    public static func wholeStopKey(_ fNumber: Double) -> String? {
        third(fNumber).map { wholeStops[wholeStop(ofThird: $0.index)] }
    }

    /// "f/1.8"; "f/1 and wider" and "f/32 and narrower" for the ends that hold what lies beyond.
    public static func label(_ key: String) -> String {
        switch key {
        case widerKey: "f/1 and wider"
        case narrowerKey: "f/32 and narrower"
        default: "f/\(key)"
        }
    }

    /// Every bar from the widest step with photos to the narrowest, empty or not, in f-stop
    /// order (`present`: the keys with photos). F/1's place is `widerKey` when that holds
    /// photos, and f/32's `narrowerKey`. With whole stops, every whole stop between.
    static func chartKeys(present: Set<String>, wholeStops byStop: Bool) -> [String] {
        var scale = byStop ? wholeStops : thirds
        if present.contains(widerKey) { scale[0] = widerKey }
        if present.contains(narrowerKey) { scale[scale.count - 1] = narrowerKey }
        guard let first = scale.firstIndex(where: present.contains), let last = scale.lastIndex(where: present.contains) else { return [] }
        return Array(scale[first...last])
    }

    /// The order the store's groups come in: f/1 and what lies beyond it first.
    static let thirdsOrder = [widerKey] + thirds + [narrowerKey]

    /// The whole stop of a third's key: "2" for "1.8"; f/1 and f/32 for what lies beyond them.
    /// Any other key (unknown, phones) is kept.
    public static func wholeStopKey(ofThirdKey key: String) -> String {
        switch key {
        case widerKey: return wholeStops[0]
        case narrowerKey: return wholeStops[wholeStops.count - 1]
        default: return thirds.firstIndex(of: key).map { wholeStops[wholeStop(ofThird: $0)] } ?? key
        }
    }

    /// M32-05: groups counted in thirds, added up by whole stop, in f-stop order: Over time's
    /// rows from the bars' own counts, with no query of their own. Equal to counting by
    /// `Dimension.apertureStop` (or its all-cameras twin).
    public static func byWholeStop(_ groups: [GroupCount]) -> [GroupCount] {
        var values: [String: Double] = [:]
        var order: [String] = []
        for group in groups {
            let key = group.isUnknown ? group.key : wholeStopKey(ofThirdKey: group.key)
            if values[key] == nil { order.append(key) }
            values[key, default: 0] += group.value
        }
        let rank = Dictionary(uniqueKeysWithValues: wholeStops.enumerated().map { ($1, $0) })
        let unknown = Set(groups.filter(\.isUnknown).map(\.key))
        return order.enumerated().sorted { a, b in
            let ua = unknown.contains(a.element), ub = unknown.contains(b.element)
            if ua != ub { return ub }
            let ra = rank[a.element] ?? wholeStops.count, rb = rank[b.element] ?? wholeStops.count
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map { GroupCount(key: $0.element, value: values[$0.element]!, isUnknown: unknown.contains($0.element)) }
    }

    /// The same for split counts by year or month: Over time's cells from the thirds' counts.
    public static func byWholeStop(_ counts: [SplitCount]) -> [SplitCount] {
        struct Pair: Hashable { let key: String, splitKey: String?, isUnknown: Bool }
        var values: [Pair: Int] = [:]
        var order: [Pair] = []
        for count in counts {
            let pair = Pair(key: count.isUnknown ? count.key : wholeStopKey(ofThirdKey: count.key), splitKey: count.splitKey,
                                       isUnknown: count.isUnknown)
            if values[pair] == nil { order.append(pair) }
            values[pair, default: 0] += count.value
        }
        return order.map { SplitCount(key: $0.key, splitKey: $0.splitKey, value: values[$0]!, isUnknown: $0.isUnknown) }
    }
}

extension Dimension {
    /// The statistic's dimension with all lenses: the third-stop step of the stored `aperture`,
    /// in f-stop order; a phone's or tablet's photos counted under `ApertureScale.phoneKey`, which
    /// the chart leaves out (`leftOutKey`), so the line under it costs no second query.
    public static let apertureThird = Dimension(
        id: "apertureThird", name: "Aperture",
        keyExpression: "CASE WHEN aster_is_phone_or_tablet(m.make_raw, m.model_raw) THEN '\(ApertureScale.phoneKey)' ELSE aster_aperture_third(m.aperture) END",
        unknownKey: "unknown", ordering: .fixed(ApertureScale.thirdsOrder), leftOutKey: ApertureScale.phoneKey
    )

    /// With one lens picked: every photo with that lens, a phone's lens too.
    public static let apertureThirdAllCameras = Dimension(
        id: "apertureThirdAllCameras", name: "Aperture",
        keyExpression: "aster_aperture_third(m.aperture)",
        unknownKey: "unknown", ordering: .fixed(ApertureScale.thirdsOrder)
    )

    /// Over time's rows with all lenses: the whole stop, phones and tablets left out as above.
    public static let apertureStop = Dimension(
        id: "apertureStop", name: "Aperture",
        keyExpression: "CASE WHEN aster_is_phone_or_tablet(m.make_raw, m.model_raw) THEN '\(ApertureScale.phoneKey)' ELSE aster_aperture_stop(m.aperture) END",
        unknownKey: "unknown", ordering: .fixed(ApertureScale.wholeStops), leftOutKey: ApertureScale.phoneKey
    )

    /// Over time's rows with one lens picked.
    public static let apertureStopAllCameras = Dimension(
        id: "apertureStopAllCameras", name: "Aperture",
        keyExpression: "aster_aperture_stop(m.aperture)",
        unknownKey: "unknown", ordering: .fixed(ApertureScale.wholeStops)
    )

    /// The four Apertures dimensions.
    static let apertureIds: Set<String> = [apertureThird.id, apertureThirdAllCameras.id, apertureStop.id, apertureStopAllCameras.id]
    /// One of the four Apertures dimensions.
    public var isAperture: Bool { Self.apertureIds.contains(id) }
    /// Apertures by whole stop: Over time's rows.
    public var isApertureByStop: Bool { id == Self.apertureStop.id || id == Self.apertureStopAllCameras.id }
}
