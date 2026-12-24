import GRDB

// M36-04: what a lens's page counts, asked of the store once per lens and added up for any range.

/// The photos of one lens, counted by the month they were taken in and by each thing its page
/// shows, by the views' own keys (`Dimension`). A range's counts are sums of it, so while a range
/// is dragged the store is not asked again. For one set of sources; a write makes it out of date.
public struct LensPhotos: Sendable {
    public let lens: String
    let months: ByMonth, cameras: ByMonth, focalLengths: ByMonth, apertures: ByMonth
    /// Stops down; `nil` where the lens has no known maximum.
    let stops: ByMonth?
    let widest: WidestAperture?
    let kind: LensKind
    /// A prime's one focal length.
    let focal: OneFocalLength?
    /// Its oldest and newest use, by My gear's rule (`Statistics.dayUsed`).
    let firstUsed: Day?, lastUsed: Day?
    let known: KnownLenses

    /// Whether it still answers for `filters`, whatever their range.
    public func covers(_ lens: String, _ filters: FilterSet) -> Bool {
        lens == self.lens && known.covers(filters)
    }

    /// One dimension's counts by month.
    struct ByMonth: Sendable {
        struct Cell: Sendable {
            /// `capture_month` as stored; `nil` for a photo without a date.
            let month: String?
            let key: String
            let count: Int
        }
        let dimension: Dimension
        let cells: [Cell]

        /// `Statistics.groupedCounts` for the dimension with this range: the same groups in the
        /// same order.
        func groups(in range: DateRange?) -> [GroupCount] {
            let bounds = range?.condition().arguments
            var counts: [String: Int] = [:]
            for cell in cells {
                if let bounds {
                    guard let month = cell.month, month >= bounds[0], month <= bounds[1] else { continue }
                }
                counts[cell.key, default: 0] += cell.count
            }
            let groups = counts.map { (GroupCount(key: $0.key, value: Double($0.value), isUnknown: $0.key == dimension.unknownKey)) }
            return Statistics.fixedOrder(groups.sorted(by: comesFirst), dimension)
        }

        /// The order the grouped query asks SQLite for: the unknown group last, then the
        /// dimension's order, equals by key (SQLite compares text byte by byte).
        private func comesFirst(_ a: GroupCount, _ b: GroupCount) -> Bool {
            if a.isUnknown != b.isUnknown { return b.isUnknown }
            switch dimension.ordering {
            case .countDescending where a.value != b.value: return a.value > b.value
            case .numericAscending:
                let first = Double(a.key) ?? 0, second = Double(b.key) ?? 0
                if first != second { return first < second }
            default: break
            }
            return a.key.utf8.lexicographicallyPrecedes(b.key.utf8)
        }
    }
}

/// The lenses of a set of sources: the names the files give each, and how many photos a month
/// name one. The same for every lens's page, so it is counted once, ahead of the first.
public struct KnownLenses: Sendable {
    /// The sources and kinds it was counted for.
    let filters: FilterSet
    /// By clean name, the names as found.
    let names: [String: [String]]
    let months: LensPhotos.ByMonth

    /// Whether it still answers for `filters`, whatever their range and lens.
    public func covers(_ filters: FilterSet) -> Bool {
        filters.sourceIds == self.filters.sourceIds && filters.mediaKinds == self.filters.mediaKinds
    }
}

// Two queries of the page's own. With a lens in the filters, the views' count cleans the lens name
// of every photo in the store, about 50 ms on 88,000 photos, and a page would do that for each of
// its counts and each tick of a range drag. Here each distinct name is cleaned once and the lens's
// photos are picked out once; the keys are the dimensions' own expressions. Both read the whole
// table in its own order: going through the month index row by row takes half as long again.
extension Statistics {
    /// Counts the lenses of `filters`' sources; their range and lens are not used.
    public func knownLenses(filters: FilterSet) throws -> KnownLenses {
        let (conditions, arguments) = sqlConditions(filters, [.sources, .mediaKinds])
        let rows = try store.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.lens AS lens, m.capture_month AS month, COUNT(*) AS n FROM media_item m NOT INDEXED
                WHERE \((conditions + ["m.lens IS NOT NULL"]).joined(separator: " AND ")) GROUP BY lens, month
                """, arguments: StatementArguments(arguments))
        }
        var names: [String: [String]] = [:], cells: [LensPhotos.ByMonth.Cell] = []
        // The rows come lens by lens.
        var last: (name: String, clean: String?)?
        for row in rows {
            let name: String = row["lens"]
            if last?.name != name {
                last = (name, CleanUpFunctions.lensName(name))
                if let clean = last?.clean { names[clean, default: []].append(name) }
            }
            if last?.clean != nil { cells.append(.init(month: row["month"], key: "known", count: row["n"])) }
        }
        return KnownLenses(filters: FilterSet(sourceIds: filters.sourceIds, mediaKinds: filters.mediaKinds), names: names,
                           months: LensPhotos.ByMonth(dimension: .lensName, cells: cells))
    }

    /// Counts the photos of `lens` for the sources of `filters`; their range is not used. Stops
    /// between queries when its task is cancelled.
    ///
    /// - Parameters:
    ///   - known: the same sources' lenses, where they have been counted already.
    ///   - today: no day after it counts as a use.
    public func lensPhotos(_ lens: String, filters: FilterSet, known: KnownLenses? = nil, today: Day = .today()) throws -> LensPhotos {
        let known = try known ?? knownLenses(filters: filters)
        try Task.checkCancellation()
        let isPhone = CleanUp.isDeviceLens(lens)
        var widest: WidestAperture?
        if !isPhone {
            let samples = Set(try store.sources().filter { $0.kind == SampleSource.kind }.map(\.id))
            let isSample = filters.sourceIds.map { !$0.isEmpty && $0.isSubset(of: samples) } ?? false
            widest = try store.maximums.ensure(store).summary(scope: isSample ? .sample : .library, lens: lens)
                .map { WidestAperture(widest: $0.widest, narrowest: $0.narrowest, origin: $0.origin) }
        }
        func dimension(_ id: String) -> Dimension { Statistic.standard.first { $0.id == id }!.dimension(lens: lens) }
        let dimensions = [.month, .camera, dimension("focalLengths"), dimension("apertures")] + (widest == nil ? [] : [dimension("stopsDown")])
        let (conditions, conditionArguments) = sqlConditions(filters, [.sources, .mediaKinds])

        let names = known.names[lens] ?? []
        var arguments = StatementArguments(conditionArguments) + StatementArguments(names)
        var parts = dimensions.enumerated().map { index, dimension in
            arguments += [dimension.unknownKey]
            let inclusion = dimension.inclusion.map { "WHERE (\($0))" } ?? ""
            return """
                SELECT \(index) AS part, m.capture_month AS month, COALESCE(\(dimension.keyExpression), ?) AS key, COUNT(*) AS n
                FROM lens_photos m \(inclusion) GROUP BY month, key
                """
        }
        // Two parts more: its first and last use; and, for a prime alone, for its 35mm equivalent, the
        // ratios behind the crop factor Focal lengths uses (`cropFactor(forLens:)`), each distinct one once.
        let used = dimensions.count, ratios = dimensions.count + 1
        parts.append("SELECT \(used), MIN(day), MAX(day), COUNT(*) FROM (SELECT \(Self.dayUsed) AS day FROM lens_photos m)")
        arguments += [today.key]
        let named = isPhone ? nil : CleanUp.focalLength(fromLensName: lens)
        if !isPhone { parts.append("""
            SELECT \(ratios), IFNULL(make_raw, '') || '|' || IFNULL(model_raw, ''), aster_focal35(make_raw, model_raw, focal_length, focal_length_35) / focal_length, n FROM (
              SELECT make_raw, model_raw, focal_length, focal_length_35, COUNT(*) AS n FROM lens_photos WHERE focal_length > 0
              \(named == nil ? "AND (SELECT aster_focal_length(MIN(focal_length)) = aster_focal_length(MAX(focal_length)) FROM lens_photos WHERE focal_length > 0)" : "") GROUP BY 1, 2, 3, 4)
            """) }
        let sql = """
            WITH lens_photos AS MATERIALIZED (
                SELECT * FROM media_item m NOT INDEXED
                WHERE \((conditions + ["m.lens IN (\(databaseQuestionMarks(count: names.count)))"]).joined(separator: " AND ")))
            \(parts.joined(separator: "\nUNION ALL\n"))
            """
        var cells = Array(repeating: [LensPhotos.ByMonth.Cell](), count: dimensions.count)
        var firstUsed: Day?, lastUsed: Day?, factors: [String: [(factor: Double, count: Int)]] = [:]
        for row in try store.writer.read({ db in try Row.fetchAll(db, sql: sql, arguments: arguments) }) {
            let part: Int = row["part"]
            if part == used {
                firstUsed = (row["month"] as String?).flatMap(Day.init(key:))
                lastUsed = (row["key"] as String?).flatMap(Day.init(key:))
                continue
            }
            if part == ratios {
                if let factor: Double = row["key"] { factors[row["month"], default: []].append((factor, row["n"])) }
                continue
            }
            cells[part].append(.init(month: row["month"], key: row["key"], count: row["n"]))
        }
        let counted = zip(dimensions, cells).map { LensPhotos.ByMonth(dimension: $0, cells: $1) }

        // A phone's or tablet's own lens; a prime when its name gives one focal length, or one
        // holds every photo it has; else a zoom. Its kind is its own, not the range's.
        let lengths = Set(counted[2].cells.map(\.key)).subtracting([counted[2].dimension.unknownKey])
        let kind: LensKind = isPhone ? .phone : named != nil || lengths.count == 1 ? .prime : .zoom
        // The one length its photos have, else the one its name gives.
        let length = kind == .prime ? (lengths.count == 1 ? lengths.first.flatMap(Double.init) : nil) ?? named : nil
        let focal = length.map { length in
            // On cameras of different sensor sizes there is no one equivalent, nor for a camera that
            // cropped as many of its photos as not (M38-00b).
            let one = Self.oneSensorSize(factors.values.compactMap(Self.middles).flatMap { [$0.0, $0.1] }, at: length)
            let middles = one ? Self.middles(factors.values.flatMap { $0 }) : nil
            return OneFocalLength(length: length, equivalent: middles.map { ($0.0 + $0.1) / 2 * length })
        }
        return LensPhotos(lens: lens, months: counted[0], cameras: counted[1], focalLengths: counted[2], apertures: counted[3],
                          stops: widest == nil ? nil : counted[4], widest: widest, kind: kind,
                          focal: focal, firstUsed: firstUsed, lastUsed: lastUsed, known: known)
    }

    /// Whether crop factors, the middle ones of each camera, are one sensor size. A file gives its
    /// equivalent in whole millimetres, so two that round differently at `length`, or a camera's own
    /// factor (1.62) beside its format's (1.6), are the same size.
    private static func oneSensorSize(_ factors: [Double], at length: Double) -> Bool {
        guard let least = factors.min(), let most = factors.max() else { return true }
        return most - 0.5 / length <= (least + 0.5 / length) * 1.02
    }

    /// The two middle ones of `values`, each there `count` times: the median is halfway between
    /// them. The same one twice for an odd number.
    private static func middles(_ values: [(factor: Double, count: Int)]) -> (Double, Double)? {
        let sorted = values.sorted { $0.factor < $1.factor }, total = sorted.reduce(0) { $0 + $1.count }
        guard total > 0 else { return nil }
        func at(_ index: Int) -> Double {
            var passed = 0
            return sorted.first { passed += $0.count; return passed > index }!.factor
        }
        return (at((total - 1) / 2), at(total / 2))
    }
}
