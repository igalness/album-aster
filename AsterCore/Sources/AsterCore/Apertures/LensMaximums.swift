import Foundation
import GRDB
import Synchronization

/// M33-02: one maximum aperture per lens and focal length (1.5.0, section 3), worked out
/// once after a scan and when a store opens, never per photo on a count. With no schema
/// change it lives in memory, held by the store (`MediaStore.maximums`), and counting reads
/// it through `aster_stops_down`.
///
/// For each lens (by its clean name; where no lens is named, a fixed-lens camera stands in
/// for its lens) and focal length:
/// 1. **From the files:** the maximum aperture its photos record there; where they disagree,
///    the most common value. Where only the lens specification is known: its value for a
///    prime; for a zoom, the two ends joined by a straight line in stops.
/// 2. **From the lens's name**, where the files gave nothing (`CleanUp.maximumAperture`).
///    A zoom's two ends are joined the same way, over the focal lengths its name gives, or
///    else the shortest and longest it was used at.
/// 3. **The widest aperture ever recorded** with that lens at that focal length.
///
/// Then one correction: a photo recorded wider than the result wins (it becomes the widest shot).
/// Lenses are judged across every source in the store but the sample, which is judged on its own.
public struct LensMaximums: Sendable, Hashable {
    /// Where a maximum came from, for the list's small type.
    public enum Origin: String, Sendable, Hashable, CaseIterable {
        case file, name, widestShot

        /// "FROM THE FILE", "FROM ITS NAME", "WIDEST SHOT" (drawn in capitals).
        public var words: String {
            switch self {
            case .file: "from the file"
            case .name: "from its name"
            case .widestShot: "widest shot"
            }
        }
    }

    public struct Maximum: Sendable, Hashable {
        /// The f-number, as worked out (not rounded to a third).
        public let fNumber: Double
        public let origin: Origin
        /// Its step on the scale (`ApertureScale.third`), which stops down are counted from.
        public var third: Int { ApertureScale.third(fNumber)?.index ?? 0 }
    }

    /// The sample library, or every other source.
    public enum Scope: Sendable, Hashable { case sample, library }

    /// A lens, or the fixed-lens camera standing in for it: "camera:Sony · DSC-RX100M3".
    public struct LensKey: Sendable, Hashable {
        public let scope: Scope
        public let name: String
    }

    /// By lens, then focal length in tenths of a millimetre (-1 for none).
    let table: [LensKey: [Int: Maximum]]
    /// Each lens's photos with an aperture, by where its maximum came from: for the list.
    let origins: [LensKey: [Origin: Int]]

    public static let empty = LensMaximums(table: [:], origins: [:])

    /// The key a camera standing in for its lens is listed under.
    public static func cameraLensName(_ cameraKey: String) -> String { "camera:" + cameraKey }

    /// The maximum for a photo, `nil` where there is none (no lens and an interchangeable body).
    public func maximum(scope: Scope, lens: String?, make: String?, model: String?, focalLength: Double?) -> Maximum? {
        guard let name = Self.lensName(lens: lens, make: make, model: model) else { return nil }
        return table[LensKey(scope: scope, name: name)]?[Self.focalKey(focalLength)]
    }

    /// A lens's maxima over its focal lengths, widest and narrowest, and where most of its
    /// photos' maxima came from: "MAX f/2.8–4 · FROM ITS NAME". `nil` for a lens with none.
    public func summary(scope: Scope, lens: String) -> (widest: Double, narrowest: Double, origin: Origin)? {
        let key = LensKey(scope: scope, name: lens)
        guard let maxima = table[key]?.values, !maxima.isEmpty else { return nil }
        let origin = origins[key]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }?.key
            ?? maxima.first!.origin
        return (maxima.map(\.fNumber).min()!, maxima.map(\.fNumber).max()!, origin)
    }

    // MARK: the rules

    /// The lens a photo is counted under: its clean lens name; else a fixed-lens camera.
    static func lensName(lens: String?, make: String?, model: String?) -> String? {
        if let name = CleanUpFunctions.lensName(lens) { return name }
        guard let camera = CleanUpFunctions.info(make: make, model: model).cameraKey, CleanUp.hasFixedLens(cameraKey: camera) else { return nil }
        return cameraLensName(camera)
    }

    static func focalKey(_ focal: Double?) -> Int {
        guard let focal, focal > 0 else { return -1 }
        return Int((focal * 10).rounded())
    }

    /// What one group of photos (one lens at one focal length) holds.
    struct Group {
        var photos = 0
        var widest: Double?
        var fileMaxima: [Double: Int] = [:]
    }

    /// One row of the scan: a lens's photos at one focal length with one recorded maximum.
    public struct Photos: Sendable {
        public var scope: Scope
        public var lens: String?
        public var make: String?
        public var model: String?
        public var focalLength: Double?
        public var aperture: Double?
        public var fileMaximum: Double?
        public var specification: String?
        public var count: Int

        public init(scope: Scope, lens: String?, make: String?, model: String?, focalLength: Double?, aperture: Double?,
                    fileMaximum: Double?, specification: String?, count: Int) {
            self.scope = scope
            self.lens = lens
            self.make = make
            self.model = model
            self.focalLength = focalLength
            self.aperture = aperture
            self.fileMaximum = fileMaximum
            self.specification = specification
            self.count = count
        }
    }

    /// The maxima from photos as grouped by the store (`workOut(store:)`), or as tests give them.
    public static func workOut(_ rows: [Photos]) -> LensMaximums {
        var groups: [LensKey: [Int: Group]] = [:]
        var specifications: [LensKey: [String: Int]] = [:]
        var focals: [LensKey: (min: Double, max: Double)] = [:]
        for row in rows {
            guard let name = lensName(lens: row.lens, make: row.make, model: row.model) else { continue }
            let key = LensKey(scope: row.scope, name: name)
            var group = groups[key]?[focalKey(row.focalLength)] ?? Group()
            group.photos += row.count
            if let aperture = row.aperture, aperture > 0 { group.widest = min(group.widest ?? aperture, aperture) }
            if let maximum = row.fileMaximum, maximum > 0 { group.fileMaxima[maximum, default: 0] += row.count }
            groups[key, default: [:]][focalKey(row.focalLength)] = group
            if let specification = row.specification { specifications[key, default: [:]][specification, default: 0] += row.count }
            if let focal = row.focalLength, focal > 0 {
                let known = focals[key]
                focals[key] = (min(known?.min ?? focal, focal), max(known?.max ?? focal, focal))
            }
        }
        var table: [LensKey: [Int: Maximum]] = [:]
        var origins: [LensKey: [Origin: Int]] = [:]
        for (key, byFocal) in groups {
            let specification = specifications[key]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
                .flatMap { MaximumAperture.Specification(text: $0.key) }
            let named = key.name.hasPrefix("camera:") ? nil : CleanUp.maximumAperture(fromLensName: key.name)
            let range = CleanUp.focalRange(fromLensName: key.name) ?? focals[key]
            for (focal, group) in byFocal {
                let length = focal >= 0 ? Double(focal) / 10 : nil
                var result: Maximum?
                // 1. From the files: the most common recorded maximum, the wider of equals.
                if let common = group.fileMaxima.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key {
                    result = Maximum(fNumber: common, origin: .file)
                } else if let specification {
                    let f = specification.isPrime ? specification.wide
                        : along(length, from: specification.shortest, to: specification.longest, wide: specification.wide, long: specification.long)
                    result = Maximum(fNumber: f, origin: .file)
                } else if let named {
                    // 2. From its name.
                    let f = named.long.map { long in range.map { along(length, from: $0.min, to: $0.max, wide: named.wide, long: long) } ?? named.wide }
                        ?? named.wide
                    result = Maximum(fNumber: f, origin: .name)
                } else if let widest = group.widest {
                    // 3. The widest aperture recorded there.
                    result = Maximum(fNumber: widest, origin: .widestShot)
                }
                // The correction: a photo recorded wider than the result wins.
                if let current = result, let widest = group.widest,
                   let recorded = ApertureScale.third(widest)?.index, recorded < current.third {
                    result = Maximum(fNumber: widest, origin: .widestShot)
                }
                guard let result else { continue }
                table[key, default: [:]][focal] = result
                origins[key, default: [:]][result.origin, default: 0] += group.photos
            }
        }
        return LensMaximums(table: table, origins: origins)
    }

    /// A zoom's maximum at `focal`: its two ends joined by a straight line in stops, along its
    /// focal lengths; the wide end where the focal length is not known.
    static func along(_ focal: Double?, from shortest: Double, to longest: Double, wide: Double, long: Double) -> Double {
        guard let focal, longest > shortest else { return wide }
        let t = min(max((focal - shortest) / (longest - shortest), 0), 1)
        let stops = 2 * log2(wide) + (2 * log2(long) - 2 * log2(wide)) * t
        return pow(2, stops / 2)
    }

    // MARK: from the store

    /// The photos the rules need, grouped in SQL: lens, camera, focal length, aperture, the
    /// file's maximum and the lens specification, with how many photos share them.
    public static func workOut(store: MediaStore) throws -> LensMaximums {
        let sampleIds = Set(try store.sources().filter { $0.kind == SampleSource.kind }.map(\.id))
        let rows = try store.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.source_id AS source, m.lens AS lens, m.make_raw AS make, m.model_raw AS model,
                       m.focal_length AS focal, m.aperture AS aperture, f.value AS maximum, s.value AS specification, COUNT(*) AS n
                FROM media_item m
                LEFT JOIN item_attribute f ON f.item_id = m.id AND f.key = ?
                LEFT JOIN item_attribute s ON s.item_id = m.id AND s.key = ?
                WHERE m.media_kind = 'photo'
                GROUP BY source, lens, make, model, focal, aperture, maximum, specification
                """, arguments: [MaximumAperture.fileKey, MaximumAperture.specificationKey])
        }
        return workOut(rows.map { row in
            let source: Int64 = row["source"]
            return Photos(scope: sampleIds.contains(source) ? .sample : .library, lens: row["lens"], make: row["make"], model: row["model"],
                          focalLength: row["focal"], aperture: row["aperture"], fileMaximum: row["maximum"],
                          specification: row["specification"], count: row["n"])
        })
    }
}

/// The store's maxima, worked out when they are first needed and again after any write
/// (an import, a header pass batch, a removed source), and the sample's source ids, which
/// `aster_stops_down` needs to judge the sample on its own.
public final class MaximumsHolder: Sendable {
    private struct State {
        var maximums = LensMaximums.empty
        var sampleIds: Set<Int64> = []
        var computed = -1
        var generation = 0
        /// M33-05: what each distinct source, lens, camera and focal length gives, so a count
        /// works each out once rather than once per photo; emptied with the maxima.
        var rows: [RowKey: RowInfo] = [:]
    }

    struct RowKey: Hashable {
        let source: Int64
        let lens: String?
        let make: String?
        let model: String?
        let focal: Double?
    }

    /// A photo's camera is a phone or a tablet; its lens's maximum's step, if it has one.
    struct RowInfo {
        let isPhoneOrTablet: Bool
        let maximumThird: Int?
    }
    private let state = Mutex(State())

    /// A write happened: the maxima are worked out again before the next count that needs them.
    func changed() { state.withLock { $0.generation += 1 } }

    /// The maxima for the store as it is now, worked out if a write happened since.
    @discardableResult
    public func ensure(_ store: MediaStore) throws -> LensMaximums {
        let (generation, computed, current) = state.withLock { ($0.generation, $0.computed, $0.maximums) }
        guard generation != computed else { return current }
        let maximums = try LensMaximums.workOut(store: store)
        let sampleIds = Set(try store.sources().filter { $0.kind == SampleSource.kind }.map(\.id))
        state.withLock {
            $0.maximums = maximums
            $0.sampleIds = sampleIds
            $0.computed = generation
            $0.rows = [:]
        }
        return maximums
    }

    /// What was worked out last, without working anything out.
    public var current: LensMaximums { state.withLock { $0.maximums } }

    /// A photo's maximum, by its lens, camera and focal length.
    func maximum(source: Int64, lens: String?, make: String?, model: String?, focalLength: Double?) -> LensMaximums.Maximum? {
        state.withLock { state in
            state.maximums.maximum(scope: state.sampleIds.contains(source) ? .sample : .library, lens: lens, make: make, model: model,
                                   focalLength: focalLength)
        }
    }

    /// What `aster_stops_down` needs of a photo, worked out once per distinct source, lens,
    /// camera and focal length, in one lock.
    func row(source: Int64, lens: String?, make: String?, model: String?, focalLength: Double?) -> RowInfo {
        let key = RowKey(source: source, lens: lens, make: make, model: model, focal: focalLength)
        return state.withLock { state in
            if let known = state.rows[key] { return known }
            let deviceClass = CleanUpFunctions.info(make: make, model: model).deviceClass
            let maximum = state.maximums.maximum(scope: state.sampleIds.contains(source) ? .sample : .library, lens: lens, make: make,
                                                 model: model, focalLength: focalLength)
            let info = RowInfo(isPhoneOrTablet: deviceClass.isPhone || deviceClass == .tablet, maximumThird: maximum?.third)
            state.rows[key] = info
            return info
        }
    }
}

extension CleanUp {
    /// M33-02: well-known fixed-lens cameras whose class (by the rules in `deviceRules`) is one
    /// that usually takes lenses: makers' public model names, by brand and the start of the
    /// clean camera name.
    static let fixedLensModels: [(brand: String, prefix: String)] = [
        ("Fujifilm", "X100"), ("Leica", "Q"), ("Leica", "X"), ("Leica", "D-LUX"), ("Leica", "C-LUX"), ("Sigma", "DP"), ("Sigma", "dp"),
    ]

    /// M33-02: a camera whose lens is part of it, so it stands in for its lens where none is
    /// named: by its class (compacts, superzooms, phones, tablets, drones, action cameras), and
    /// the fixed-lens models of classes that usually take lenses.
    public static func hasFixedLens(cameraKey: String) -> Bool {
        let parts = splitCameraKey(cameraKey)
        switch deviceClass(make: parts.brand, model: parts.camera) {
        case .compact, .superzoom, .phoneModern, .phoneHomeButton, .phoneClassic, .tablet, .drone, .actionCamera: return true
        case .dslr, .mirrorless, .rangefinder, .unknown:
            return fixedLensModels.contains { $0.brand == parts.brand && parts.camera.hasPrefix($0.prefix) }
        }
    }

    /// A zoom's focal lengths written in its name: "18-55mm", "24.0-70.0 mm", "12-32/F3.5".
    public static func focalRange(fromLensName name: String) -> (min: Double, max: Double)? {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = zoomFocals.firstMatch(in: name, range: range),
              let a = Range(match.range(at: 1), in: name).flatMap({ Double(name[$0]) }),
              let b = Range(match.range(at: 2), in: name).flatMap({ Double(name[$0]) }), b > a, a >= 1 else { return nil }
        return (a, b)
    }
    private static let zoomFocals = try! NSRegularExpression(pattern: #"(?<![\d.])(\d{1,4}(?:\.\d)?)\s?[-–]\s?(\d{1,4}(?:\.\d)?)\s?(?:mm|/)"#,
                                                             options: [.caseInsensitive])
}
