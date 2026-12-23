import Foundation
import GRDB

/// M33-03: how far each photo was stopped down from the widest its lens could open there,
/// counted in thirds (1.5.0, section 4): the third-stop step of the photo's aperture less
/// that of its lens's maximum at its focal length (`LensMaximums`). f/5.6 on an f/2.8 lens
/// is six thirds, "2". A photo recorded wider than the maximum cannot be: the correction
/// made the maximum that wide.
public enum StopsDown {
    /// Bars: "0" (wide open) to "17" in thirds, then "18" for six stops and more.
    public static let thirds = (0...18).map(String.init)
    /// Over time's rows and the split's values: wide open, 1, 2, 3, then "4" for four and more.
    public static let wholeStops = ["0", "1", "2", "3", "4"]
    /// Thirds counted as "6 and more" from here.
    public static let lastThird = 18
    /// Whole stops counted as "4 and more" from here.
    public static let lastWholeStop = 4
    /// The key's suffix for a photo at ISO 3,200 or above, for "stops left on the table". The
    /// summary folds it back into its bar.
    public static let highISOSuffix = "h"
    /// "Stops left on the table": at ISO 3,200 or above, and two stops (six thirds) or more down.
    public static let tableISO = 3200
    public static let tableThirds = 6

    /// The bar a photo counts in, from its thirds down.
    public static func thirdKey(_ thirds: Int) -> String { String(min(max(thirds, 0), lastThird)) }

    /// The whole stop of a count of thirds: within a third of a stop is wide open; 1⅔ is 2.
    public static func wholeStop(ofThirds thirds: Int) -> Int { min(Int((Double(max(thirds, 0)) / 3).rounded()), lastWholeStop) }

    /// The whole stop of a bar's key ("7" or "7h") as a key: "2".
    public static func wholeStopKey(ofThirdKey key: String) -> String {
        guard let thirds = Int(key.hasSuffix(highISOSuffix) ? String(key.dropLast()) : key) else { return key }
        return String(wholeStop(ofThirds: thirds))
    }

    /// "Wide open", "⅓", "⅔", "1", "1⅓" … "6 and more"; whole stops "Wide open", "1" … "4 and more".
    public static func label(_ key: String, wholeStops: Bool) -> String {
        guard let value = Int(key) else { return key }
        if value == 0 { return "Wide open" }
        if wholeStops { return value >= lastWholeStop ? "\(lastWholeStop) and more" : "\(value)" }
        if value >= lastThird { return "6 and more" }
        let whole = value / 3, part = ["", "⅓", "⅔"][value % 3]
        return whole == 0 ? part : "\(whole)\(part)"
    }

    /// Groups by bar with the high-ISO keys folded back in, and how many photos were at ISO
    /// 3,200 or above and two or more stops down: the line under the chart.
    public static func foldHighISO(_ groups: [GroupCount]) -> (groups: [GroupCount], onTheTable: Int) {
        var values: [String: Double] = [:], order: [String] = []
        var table = 0
        for group in groups {
            var key = group.key
            if !group.isUnknown, key.hasSuffix(highISOSuffix) {
                key = String(key.dropLast())
                if (Int(key) ?? 0) >= tableThirds { table += Int(group.value) }
            }
            if values[key] == nil { order.append(key) }
            values[key, default: 0] += group.value
        }
        let unknown = Set(groups.filter(\.isUnknown).map(\.key))
        return (order.map { GroupCount(key: $0, value: values[$0]!, isUnknown: unknown.contains($0)) }, table)
    }

    /// Thirds counted down as whole stops, for Over time's rows (phones and unknown kept).
    public static func byWholeStop(_ groups: [GroupCount]) -> [GroupCount] {
        var values: [String: Double] = [:], order: [String] = []
        for group in groups {
            let key = group.isUnknown ? group.key : wholeStopKey(ofThirdKey: group.key)
            if values[key] == nil { order.append(key) }
            values[key, default: 0] += group.value
        }
        let rank = Dictionary(uniqueKeysWithValues: wholeStops.enumerated().map { ($1, $0) })
        let unknown = Set(groups.filter(\.isUnknown).map(\.key))
        return order.sorted { a, b in
            if unknown.contains(a) != unknown.contains(b) { return unknown.contains(b) }
            return (rank[a] ?? wholeStops.count) < (rank[b] ?? wholeStops.count)
        }.map { GroupCount(key: $0, value: values[$0]!, isUnknown: unknown.contains($0)) }
    }

    /// The same for split counts by year or month: Over time's cells.
    public static func byWholeStop(_ counts: [SplitCount]) -> [SplitCount] {
        struct Pair: Hashable { let key: String, splitKey: String?, isUnknown: Bool }
        var values: [Pair: Int] = [:], order: [Pair] = []
        for count in counts {
            let pair = Pair(key: count.isUnknown ? count.key : wholeStopKey(ofThirdKey: count.key), splitKey: count.splitKey, isUnknown: count.isUnknown)
            if values[pair] == nil { order.append(pair) }
            values[pair, default: 0] += count.value
        }
        return order.map { SplitCount(key: $0.key, splitKey: $0.splitKey, value: values[$0]!, isUnknown: $0.isUnknown) }
    }

    /// Every bar from wide open to the farthest with photos, empty or not.
    static func chartKeys(present: Set<String>, wholeStops byStop: Bool) -> [String] {
        let scale = byStop ? wholeStops : thirds
        guard let last = scale.lastIndex(where: present.contains) else { return [] }
        return Array(scale[0...last])
    }
}

/// The SQL functions over one store's maxima, registered on each of its connections.
enum StopsDownFunctions {
    private static func string(_ value: DatabaseValue) -> String? { String.fromDatabaseValue(value) }
    private static func double(_ value: DatabaseValue) -> Double? { Double.fromDatabaseValue(value) }

    /// The photo's row, and its thirds down: `nil` with no aperture or no maximum.
    static func thirdsDown(_ v: [DatabaseValue], maximums: MaximumsHolder) -> (row: MaximumsHolder.RowInfo, thirds: Int?)? {
        guard let source = Int64.fromDatabaseValue(v[0]) else { return nil }
        let row = maximums.row(source: source, lens: string(v[1]), make: string(v[2]), model: string(v[3]), focalLength: double(v[4]))
        guard let maximum = row.maximumThird, let aperture = double(v[5]), let photo = ApertureScale.third(aperture) else { return (row, nil) }
        return (row, max(photo.index - maximum, 0))
    }

    static func register(in db: Database, maximums: MaximumsHolder) {
        // (source, lens, make, model, focal length, aperture, ISO, phones left out): the bar's
        // key, with the high-ISO suffix at ISO 3,200 or above; with the last argument 1, a
        // phone's or tablet's photo is `ApertureScale.phoneKey`, which the chart leaves out.
        db.add(function: DatabaseFunction("aster_stops_down", argumentCount: 8, pure: true) { v in
            guard let found = thirdsDown(v, maximums: maximums) else { return nil as String? }
            if found.row.isPhoneOrTablet, (Int.fromDatabaseValue(v[7]) ?? 0) == 1 { return ApertureScale.phoneKey }
            guard let thirds = found.thirds else { return nil }
            let high = (Int.fromDatabaseValue(v[6]) ?? 0) >= StopsDown.tableISO
            return StopsDown.thirdKey(thirds) + (high ? StopsDown.highISOSuffix : "")
        })
        // (source, lens, make, model, focal length, aperture, phones apart): the whole stop, for
        // the split; with the last argument 1, a phone's or tablet's photo is "phone".
        db.add(function: DatabaseFunction("aster_stops_down_stop", argumentCount: 7, pure: true) { v in
            guard let found = thirdsDown(v, maximums: maximums) else { return nil as String? }
            if found.row.isPhoneOrTablet, (Int.fromDatabaseValue(v[6]) ?? 0) == 1 { return ApertureScale.phoneKey }
            return found.thirds.map { String(StopsDown.wholeStop(ofThirds: $0)) }
        })
    }
}

extension Dimension {
    private static let stopsArguments = "m.source_id, m.lens, m.make_raw, m.model_raw, m.focal_length, m.aperture"
    /// M33-05: what a photo's stops down depends on, grouped in SQL before the key is worked out.
    private static let stopsInputs = """
        m.source_id AS i_source, m.lens AS i_lens, m.make_raw AS i_make, m.model_raw AS i_model, m.focal_length AS i_focal, \
        m.aperture AS i_aperture, CASE WHEN m.iso >= \(StopsDown.tableISO) THEN \(StopsDown.tableISO) ELSE 0 END AS i_iso
        """
    private static let stopsColumns = "i_source, i_lens, i_make, i_model, i_focal, i_aperture, i_iso"
    private static let stopsGrouped = "i_source, i_lens, i_make, i_model, i_focal, i_aperture"
    private static func groupedStops(_ phonesApart: Int) -> Grouped {
        Grouped(inputs: stopsInputs, columns: stopsColumns, key: "aster_stops_down(\(stopsGrouped), i_iso, \(phonesApart))")
    }
    private static func groupedStop(_ phonesApart: Int) -> Grouped {
        Grouped(inputs: stopsInputs, columns: stopsColumns, key: "aster_stops_down_stop(\(stopsGrouped), \(phonesApart))")
    }

    /// Stops down with all lenses: phones and tablets under the key the chart leaves out.
    public static let stopsDown = Dimension(
        id: "stopsDown", name: "Stops down",
        keyExpression: "aster_stops_down(\(stopsArguments), m.iso, 1)",
        unknownKey: "unknown", ordering: .fixed(StopsDown.thirds), leftOutKey: ApertureScale.phoneKey, grouped: groupedStops(1)
    )

    /// With one lens picked: every photo with it, a phone's too.
    public static let stopsDownAllCameras = Dimension(
        id: "stopsDownAllCameras", name: "Stops down",
        keyExpression: "aster_stops_down(\(stopsArguments), m.iso, 0)",
        unknownKey: "unknown", ordering: .fixed(StopsDown.thirds), grouped: groupedStops(0)
    )

    /// Over time's rows with all lenses, by whole stop (the summary's dimension; counted in thirds).
    public static let stopsDownStop = Dimension(
        id: "stopsDownStop", name: "Stops down",
        keyExpression: "aster_stops_down_stop(\(stopsArguments), 1)",
        unknownKey: "unknown", ordering: .fixed(StopsDown.wholeStops), leftOutKey: ApertureScale.phoneKey, grouped: groupedStop(1)
    )

    public static let stopsDownStopAllCameras = Dimension(
        id: "stopsDownStopAllCameras", name: "Stops down",
        keyExpression: "aster_stops_down_stop(\(stopsArguments), 0)",
        unknownKey: "unknown", ordering: .fixed(StopsDown.wholeStops), grouped: groupedStop(0)
    )

    /// M33-04: the split by Stops down, on Lenses and Years (M36-02: and Cameras): whole stops in order, then
    /// "Phone" (phones and tablets, in the grey of Other), then Unknown.
    public static let stopsDownSplit = Dimension(
        id: "stopsDownSplit", name: "Stops down",
        keyExpression: "aster_stops_down_stop(\(stopsArguments), 1)",
        unknownKey: "unknown", ordering: .fixed(StopsDown.wholeStops), grouped: groupedStop(1)
    )

    static let stopsDownIds: Set<String> = [stopsDown.id, stopsDownAllCameras.id, stopsDownStop.id, stopsDownStopAllCameras.id]
    /// One of Stops down's four dimensions (not the split).
    public var isStopsDown: Bool { Self.stopsDownIds.contains(id) }
    /// Stops down by whole stop: Over time's rows.
    public var isStopsDownByStop: Bool { id == Self.stopsDownStop.id || id == Self.stopsDownStopAllCameras.id }
    /// Counts on this dimension read the store's maxima: work them out first (`MaximumsHolder.ensure`).
    public var needsMaximums: Bool { isStopsDown || id == Self.stopsDownSplit.id }
}
