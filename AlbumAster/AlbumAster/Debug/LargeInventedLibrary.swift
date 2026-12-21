#if DEBUG
// Debug builds only.
import AsterCore
import Foundation

/// An invented library the size of a large real one (M19-01): about 88,000
/// photos over three sources, phone-heavy in recent years, for timing
/// re-counts without anyone's own photos. Every run gives the same items.
/// The cameras, lenses and places are common ones; the proportions are made up.
struct LargeInventedSource: LibrarySource {
    static let kind = "inventedLarge"
    /// 0: a phone library, 1: a camera library, 2: a small mixed folder.
    let part: Int
    /// M33-05: each photo as a 1.5.0 scan reads it, with its maximum aperture (and for zooms
    /// with a range in their name, the lens specification); off, as 1.4.0 read it.
    var withMaximums = true

    var displayName: String { ["Invented phone library", "Invented camera library", "Invented folder"][part] }
    var location: String { "invented-large-\(part)" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let items = Self.items(part: part, withMaximums: withMaximums)
        for item in items { try emit(item) }
        return items.count
    }

    /// A camera and its lenses: (lens name or nil, as shot, 35mm equivalent, weight).
    struct Kit {
        let make: String
        let model: String
        let lenses: [(name: String?, focal: Double, focal35: Double?, weight: Int)]
        let from: Int
        let to: Int
        /// Share of its photos with a place.
        let gps: Double
    }

    static func iPhone(_ model: String, from: Int, to: Int, wide: Double, main: Double, tele: Double?) -> Kit {
        var lenses: [(String?, Double, Double?, Int)] = [
            ("\(model) back camera \(main)mm f/1.6", main, 26, 60),
            ("\(model) back dual wide camera \(wide)mm f/2.4", wide, 13, 14),
            ("\(model) front camera 2.71mm f/2.2", 2.71, 23, 12),
        ]
        if let tele { lenses.append(("\(model) back telephoto camera \(tele)mm f/2.8", tele, 77, 10)) }
        // Digital zoom on the main camera: the same lens, a longer equivalent.
        lenses.append(("\(model) back camera \(main)mm f/1.6", main, 52, 4))
        return Kit(make: "Apple", model: model, lenses: lenses, from: from, to: to, gps: 0.97)
    }

    static let phones: [Kit] = [
        iPhone("iPhone 6s", from: 2015, to: 2017, wide: 4.15, main: 4.15, tele: nil),
        iPhone("iPhone 7 Plus", from: 2016, to: 2018, wide: 3.99, main: 3.99, tele: 6.6),
        iPhone("iPhone X", from: 2017, to: 2019, wide: 4.0, main: 4.0, tele: 6.0),
        iPhone("iPhone 11 Pro", from: 2019, to: 2021, wide: 1.54, main: 4.25, tele: 6.0),
        iPhone("iPhone 13 Pro", from: 2021, to: 2023, wide: 1.57, main: 5.7, tele: 9.0),
        iPhone("iPhone 15 Pro", from: 2023, to: 2025, wide: 2.22, main: 6.86, tele: 9.0),
        Kit(make: "samsung", model: "SM-G991B", lenses: [(nil, 5.4, 26, 1)], from: 2021, to: 2025, gps: 0.9),
        Kit(make: "Google", model: "Pixel 7", lenses: [(nil, 6.81, 25, 1)], from: 2022, to: 2025, gps: 0.9),
    ]

    static let cameras: [Kit] = [
        Kit(make: "NIKON CORPORATION", model: "NIKON D90", lenses: [
            ("18.0-105.0 mm f/3.5-5.6", 18, nil, 30), ("18.0-105.0 mm f/3.5-5.6", 50, nil, 20), ("35.0 mm f/1.8", 35, nil, 30), (nil, 70, nil, 5),
        ], from: 2009, to: 2014, gps: 0.05),
        Kit(make: "NIKON CORPORATION", model: "NIKON D750", lenses: [
            ("24.0-120.0 mm f/4.0", 24, nil, 30), ("24.0-120.0 mm f/4.0", 70, nil, 20), ("50.0 mm f/1.8", 50, nil, 25), ("85.0 mm f/1.8", 85, nil, 15),
        ], from: 2014, to: 2019, gps: 0.1),
        Kit(make: "Canon", model: "Canon EOS 5D Mark III", lenses: [
            ("EF24-70mm f/2.8L II USM", 24, nil, 25), ("EF24-70mm f/2.8L II USM", 70, nil, 20), ("EF70-200mm f/2.8L IS II USM", 135, nil, 20),
            ("EF50mm f/1.4 USM", 50, nil, 20),
        ], from: 2012, to: 2018, gps: 0.0),
        Kit(make: "Canon", model: "Canon PowerShot G7 X Mark II", lenses: [(nil, 8.8, 24, 50), (nil, 36.8, 100, 20)], from: 2016, to: 2020, gps: 0.0),
        Kit(make: "FUJIFILM", model: "X-T3", lenses: [
            ("XF18-55mmF2.8-4 R LM OIS", 18, 27, 25), ("XF18-55mmF2.8-4 R LM OIS", 55, 83, 15), ("XF23mmF2 R WR", 23, 35, 25),
            ("XF35mmF1.4 R", 35, 53, 20), ("XF56mmF1.2 R", 56, 84, 10),
        ], from: 2018, to: 2023, gps: 0.3),
        Kit(make: "FUJIFILM", model: "X100V", lenses: [(nil, 23, 35, 1)], from: 2020, to: 2025, gps: 0.3),
        Kit(make: "FUJIFILM", model: "X-T5", lenses: [
            ("XF16-80mmF4 R OIS WR", 16, 24, 20), ("XF16-80mmF4 R OIS WR", 80, 120, 15), ("XF33mmF1.4 R LM WR", 33, 50, 30),
            ("XF70-300mmF4-5.6 R LM OIS WR", 200, 300, 10), ("XF23mmF2 R WR", 23, 35, 15),
        ], from: 2023, to: 2025, gps: 0.35),
        Kit(make: "SONY", model: "ILCE-7M3", lenses: [
            ("FE 24-105mm F4 G OSS", 24, nil, 25), ("FE 24-105mm F4 G OSS", 105, nil, 15), ("FE 35mm F1.8", 35, nil, 25),
            ("FE 85mm F1.8", 85, nil, 15), ("FE 16-35mm F4 ZA OSS", 16, nil, 10),
        ], from: 2018, to: 2024, gps: 0.05),
        Kit(make: "SONY", model: "DSC-RX100M3", lenses: [(nil, 8.8, 24, 50), (nil, 25.7, 70, 20)], from: 2014, to: 2019, gps: 0.0),
        Kit(make: "OLYMPUS IMAGING CORP.", model: "E-M10", lenses: [
            ("OLYMPUS M.14-42mm F3.5-5.6 II R", 14, 28, 30), ("OLYMPUS M.45mm F1.8", 45, 90, 20), ("OLYMPUS M.17mm F1.8", 17, 34, 20),
        ], from: 2014, to: 2018, gps: 0.0),
        Kit(make: "Panasonic", model: "DC-GX9", lenses: [("LUMIX G VARIO 12-32/F3.5-5.6", 12, 24, 30), ("LUMIX G 25/F1.7", 25, 50, 20)],
            from: 2018, to: 2021, gps: 0.0),
        Kit(make: "DJI", model: "FC3170", lenses: [(nil, 4.49, 24, 1)], from: 2020, to: 2025, gps: 1.0),
        Kit(make: "GoPro", model: "HERO9 Black", lenses: [(nil, 2.92, 16, 1)], from: 2021, to: 2024, gps: 0.4),
        Kit(make: "LEICA CAMERA AG", model: "LEICA Q2", lenses: [("SUMMILUX 1:1.7/28 ASPH.", 28, nil, 1)], from: 2022, to: 2025, gps: 0.2),
        Kit(make: "RICOH IMAGING COMPANY, LTD.", model: "RICOH GR III", lenses: [(nil, 18.3, 28, 1)], from: 2019, to: 2025, gps: 0.0),
    ]

    static let home = "Portugal"
    static let places = [
        "Spain", "France", "Italy", "Greece", "United Kingdom", "Iceland", "Japan", "United States of America", "Morocco", "Norway",
        "Netherlands", "Germany", "Switzerland", "Austria", "Croatia", "Turkey", "Thailand", "Vietnam", "Mexico", "Brazil", "Argentina",
        "Chile", "Peru", "Canada", "Ireland", "Denmark", "Sweden", "Finland", "Poland", "Czechia", "Hungary", "Slovenia", "Belgium",
        "Israel", "Jordan", "Egypt", "South Africa", "Kenya", "Australia", "New Zealand", "Indonesia", "South Korea", "India",
    ]

    /// Photos per year in each part: phones, cameras, the mixed folder.
    static func perYear(_ year: Int, part: Int) -> Int {
        let t = Double(year - 2009)
        switch part {
        case 0: return year < 2015 ? 0 : Int(950 + 545 * Double(year - 2015))          // 950 → 6,400 a year
        case 1: return Int(1_450 + 115 * t)                                              // 1,450 → 3,290
        default: return year < 2016 ? 0 : 450                                           // a few of everything
        }
    }

    struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) / 10_000 < p }
        mutating func pick<T>(_ items: [T], weights: [Int]) -> T {
            var roll = below(weights.reduce(0, +))
            for (item, weight) in zip(items, weights) {
                if roll < weight { return item }
                roll -= weight
            }
            return items[items.count - 1]
        }
    }

    /// M33-05: as a 1.5.0 scan reads them: the maximum the name gives at that focal length in
    /// two photos of three (else none, as some files have none), and a zoom's specification.
    static func maximumAttributes(lens: String?, focal: Double, index: Int) -> [String: AttributeValue] {
        let named = lens.flatMap(CleanUp.maximumAperture(fromLensName:))
        let range = lens.flatMap(CleanUp.focalRange(fromLensName:))
        let maximum = index % 3 == 2 ? nil : named.map { named in
            named.long.flatMap { long in range.map { pow(2, (2 * log2(named.wide) + (2 * log2(long) - 2 * log2(named.wide)) * min(max((focal - $0.min) / ($0.max - $0.min), 0), 1)) / 2) } } ?? named.wide
        }
        let specification = named.flatMap { named in range.flatMap { MaximumAperture.Specification([$0.min, $0.max, named.wide, named.long ?? named.wide]) } }
        return MaximumAperture.attributes(maximum: maximum, specification: specification)
    }

    /// M32-05: the f-numbers the cameras shoot at, a third of a stop apart and beyond.
    static let apertures: [Double] = [1.4, 1.8, 2, 2.2, 2.8, 3.2, 4, 4.5, 5.6, 6.3, 7.1, 8, 9, 11, 13, 16, 22]

    static func items(part: Int, withMaximums: Bool = true) -> [MediaItem] {
        var random = Generator(state: 0x88_000 + UInt64(part))
        var items: [MediaItem] = []
        let kits = part == 0 ? phones : part == 1 ? cameras : phones + cameras
        for year in 2009...2025 {
            let active = kits.filter { $0.from <= year && year <= $0.to }
            guard !active.isEmpty else { continue }
            // Newer kits are used more.
            let weights = active.map { 1 + year - $0.from }
            // A handful of trips a year, each with a share of the year's photos.
            var trips: [String] = []
            for _ in 0..<(2 + random.below(3)) { trips.append(places[random.below(places.count)]) }
            for _ in 0..<perYear(year, part: part) {
                let kit = random.pick(active, weights: weights)
                let lens = random.pick(kit.lenses, weights: kit.lenses.map(\.weight))
                var item = MediaItem(sourceItemId: "\(part)-\(items.count)", kind: .photo)
                item.makeRaw = kit.make
                item.modelRaw = kit.model
                item.lens = lens.name
                item.focalLength = lens.focal
                item.focalLength35 = lens.focal35
                // M32-05: an aperture for every photo, from its place in the list, so Apertures has
                // something to count; the random numbers drawn, and so every other statistic, are as before.
                item.aperture = kit.make == "Apple" ? 1.6 : Self.apertures[(items.count * 7) % Self.apertures.count]
                if withMaximums { item.attributes = Self.maximumAttributes(lens: lens.name, focal: lens.focal, index: items.count) }
                let month = 1 + random.below(12), day = 1 + random.below(28)
                item.captureDate = String(format: "%04d-%02d-%02dT%02d:%02d:00", year, month, day, 8 + random.below(13), random.below(60))
                if random.chance(kit.gps) {
                    item.countryName = random.chance(0.45) ? home : trips[random.below(trips.count)]
                }
                item.fileFormat = kit.make == "Apple" ? "HEIC" : "JPG"
                items.append(item)
            }
        }
        // Photos with no camera at all: scans and exports.
        for index in 0..<(part == 1 ? 900 : 300) {
            var item = MediaItem(sourceItemId: "\(part)-scan-\(index)", kind: .photo)
            item.captureDate = index % 3 == 0 ? nil : String(format: "%04d-06-15T12:00:00", 2009 + index % 17)
            item.fileFormat = "JPG"
            items.append(item)
        }
        return items
    }

    /// Imports the three parts into `store` unless they are there already. About 88,000 photos.
    static func addAll(to store: MediaStore) throws {
        let present = Set(try store.sources().map(\.location))
        for part in 0..<3 where !present.contains(LargeInventedSource(part: part).location) {
            _ = try store.importSource(LargeInventedSource(part: part))
        }
    }
}
#endif

#if DEBUG
/// M28-05: the three parts of the large invented library as one folder source, so the app shows
/// it as a folder tile (`-addLargeInventedFolder`, isolated runs only).
struct LargeInventedFolderSource: LibrarySource {
    static let kind = FolderSource.kind
    let location: String
    var displayName: String { "Invented large" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        var count = 0
        for part in 0..<3 {
            for item in LargeInventedSource.items(part: part) {
                var item = item
                item.sourceItemId = "\(part)-\(item.sourceItemId)"
                try emit(item)
                count += 1
            }
        }
        return count
    }
}
#endif

#if DEBUG
/// M21-00a: two invented cameras with long lens names, added to the large invented store
/// for renders only (never for timing), so the "mostly" line has names it must shorten.
struct LongLensNamesSource: LibrarySource {
    static let kind = "inventedLongLenses"
    var displayName: String { "Invented long lens names" }
    var location: String { "invented-long-lenses" }

    static let kits: [(make: String, model: String, lenses: [(String, Int)])] = [
        ("SONY", "ILCE-7RM5", [("FE 70-200mm F2.8 GM OSS II with 1.4x Teleconverter", 60), ("SIGMA 28-70mm F2.8 DG DN | Contemporary 021", 40)]),
        ("FUJIFILM", "X-H2", [("XF150-600mmF5.6-8 R LM OIS WR with XF2X TC WR Teleconverter", 55), ("XF16-55mmF2.8 R LM WR II", 45)]),
    ]

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        var count = 0
        for (index, kit) in Self.kits.enumerated() {
            for (lens, share) in kit.lenses {
                for n in 0..<(share * 120) {
                    var item = MediaItem(sourceItemId: "long-\(index)-\(lens.count)-\(n)", kind: .photo)
                    item.makeRaw = kit.make
                    item.modelRaw = kit.model
                    item.lens = lens
                    item.focalLength = 50
                    item.captureDate = String(format: "%04d-%02d-15T12:00:00", 2019 + n % 3, 1 + n % 12)
                    item.fileFormat = "JPG"
                    try emit(item)
                    count += 1
                }
            }
        }
        return count
    }
}

/// M25-05: every one of the nine focal ranges and photos with no focal length, for the
/// legend of the split by Focal range at its longest. Renders only.
struct NineFocalRangesSource: LibrarySource {
    static let kind = "inventedNineRanges"
    var displayName: String { "Invented nine ranges" }
    var location: String { "invented-nine-ranges" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let lengths: [Double?] = [12, 20, 28, 40, 60, 85, 150, 300, 500, nil]
        let bodies = [("Canon", "Canon EOS R6"), ("SONY", "ILCE-7M3"), ("NIKON CORPORATION", "NIKON Z 6")]
        for index in 0..<600 {
            var item = MediaItem(sourceItemId: "nine-\(index)", kind: .photo)
            item.captureDate = String(format: "%04d-%02d-01T10:00:00", 2018 + index % 6, 1 + index % 12)
            (item.makeRaw, item.modelRaw) = bodies[index % 3]
            item.focalLength = lengths[(index * 7 + index / 3) % lengths.count]
            item.focalLength35 = item.focalLength
            item.fileFormat = "JPG"
            try emit(item)
        }
        return 600
    }
}
#endif
