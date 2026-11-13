import Foundation


/// An invented library of about 2,000 items, so Album Aster can show every
/// statistic before the user connects anything of their own.
///
/// Everything comes from the fixed recipe below and a seeded generator: no
/// files, no network, nothing bundled but this code, and every run gives
/// exactly the same items. The people, places and proportions are made up.
///
/// It also proves a new source needs nothing outside its own file.
public struct SampleSource: LibrarySource {
    public static let kind = "sample"

    public init() {}

    public var displayName: String { "Sample library" }
    public var location: String { "sample" }

    public func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let items = Self.items()
        for item in items { try emit(item) }
        return items.count
    }

    public func scan(expectedTotal: (Int) throws -> Void, _ emit: (MediaItem) throws -> Void) throws -> Int {
        let items = Self.items()
        try expectedTotal(items.count)
        for item in items { try emit(item) }
        return items.count
    }

    // MARK: the recipe

    /// A camera, its lenses and how often each focal length was used.
    struct Kit {
        let make: String
        let model: String
        /// Lens name (nil for a fixed-lens camera that writes none), the year it
        /// joined the bag, its weight among the kit's lenses, its aperture and
        /// its focal lengths as (as shot, 35mm equivalent, weight).
        let lenses: [(name: String?, from: Int, weight: Int, aperture: Double, focals: [(Double, Double, Int)])]
        let fileFormat: String
        let width: Int
        let height: Int
    }

    static let compact = Kit(
        make: "SONY", model: "DSC-RX100M3",
        lenses: [(nil, 2000, 1, 2.8, [(8.8, 24, 50), (10.4, 28, 10), (13.6, 37, 15), (18.5, 50, 10), (25.7, 70, 15)])],
        fileFormat: "JPG", width: 5472, height: 3648
    )

    static let travelZoom = Kit(
        make: "Canon", model: "Canon PowerShot SX740 HS",
        lenses: [(nil, 2000, 1, 4.0, [(4.3, 24, 40), (8.0, 45, 15), (15.0, 84, 15), (40.0, 224, 15), (100.0, 558, 10), (172.0, 960, 5)])],
        fileFormat: "JPG", width: 5184, height: 3888
    )

    /// The kit zoom first, then the two primes bought later.
    static let mirrorless = Kit(
        make: "FUJIFILM", model: "X-T3",
        lenses: [
            ("XF18-55mmF2.8-4 R LM OIS", 2019, 45, 4.0, [(18, 27, 35), (23, 35, 10), (27, 41, 8), (35, 53, 12), (41, 62, 5), (55, 83, 30)]),
            ("XF23mmF2 R WR", 2020, 35, 2.0, [(23, 35, 1)]),
            ("XF50mmF2 R WR", 2022, 20, 2.0, [(50, 76, 1)]),
        ],
        fileFormat: "RAF", width: 6240, height: 4160
    )

    /// One phone: back main, back ultra wide and front cameras.
    static let phone = Kit(
        make: "Apple", model: "iPhone 13",
        lenses: [
            ("iPhone 13 back dual wide camera 5.1mm f/1.6", 2021, 70, 1.6, [(5.1, 26, 1)]),
            ("iPhone 13 back dual wide camera 1.54mm f/2.4", 2021, 15, 2.4, [(1.54, 13, 1)]),
            ("iPhone 13 front camera 2.71mm f/2.2", 2021, 15, 2.2, [(2.71, 23, 1)]),
        ],
        fileFormat: "HEIC", width: 4032, height: 3024
    )

    /// Photos per year and camera, plus photos with no camera details (scans
    /// and exports) and videos.
    static let years: [(year: Int, compact: Int, travelZoom: Int, mirrorless: Int, phone: Int, noCamera: Int, videos: Int)] = [
        (2016, 130, 0, 0, 0, 7, 5),
        (2017, 150, 0, 0, 0, 7, 5),
        (2018, 80, 50, 0, 0, 7, 0),
        (2019, 30, 60, 90, 0, 7, 0),
        (2020, 0, 20, 80, 0, 7, 0),
        (2021, 0, 10, 100, 50, 7, 0),
        (2022, 0, 0, 120, 150, 7, 10),
        (2023, 0, 0, 100, 170, 7, 10),
        (2024, 0, 0, 90, 180, 7, 10),
        (2025, 0, 0, 70, 150, 7, 10),
    ]

    /// Home, and the trips of each year as shares of that year's items.
    static let home = ("PT", "Portugal")
    static let trips: [Int: [(code: String, name: String, share: Double)]] = [
        2016: [("ES", "Spain", 0.20), ("FR", "France", 0.15)],
        2017: [("IT", "Italy", 0.25), ("GR", "Greece", 0.15)],
        2018: [("IS", "Iceland", 0.30), ("GB", "United Kingdom", 0.10)],
        2019: [("JP", "Japan", 0.35)],
        2020: [("ES", "Spain", 0.10)],
        2021: [("FR", "France", 0.20)],
        2022: [("US", "United States of America", 0.30), ("MA", "Morocco", 0.10)],
        2023: [("NO", "Norway", 0.25), ("NL", "Netherlands", 0.10)],
        2024: [("IT", "Italy", 0.20), ("DE", "Germany", 0.10), ("JP", "Japan", 0.15)],
        2025: [("GR", "Greece", 0.20), ("ES", "Spain", 0.15)],
    ]

    /// Every item of the sample, in a stable order.
    static func items() -> [MediaItem] {
        var random = SeededGenerator(seed: 0xA57E_2026)
        var items: [MediaItem] = []
        var number = 0
        func nextName() -> Int { number += 1; return number }

        for row in years {
            var year: [MediaItem] = []
            for (kit, count) in [(compact, row.compact), (travelZoom, row.travelZoom), (mirrorless, row.mirrorless), (phone, row.phone)] {
                for _ in 0..<count { year.append(photo(kit, year: row.year, number: nextName(), random: &random)) }
            }
            for _ in 0..<row.noCamera {
                var item = MediaItem(sourceItemId: "", kind: .photo)
                item.fileName = String(format: "SCAN_%04d.JPG", nextName())
                item.fileFormat = "JPG"
                year.append(item)
            }
            for index in 0..<row.videos {
                // The phone films from 2022; before that the compact did.
                let kit = row.year >= 2022 ? phone : compact
                var item = MediaItem(sourceItemId: "", kind: .video)
                item.makeRaw = kit.make
                item.modelRaw = kit.model
                item.fileName = String(format: "MOV_%04d.MOV", nextName())
                item.fileFormat = "MOV"
                item.duration = Double(8 + (index * 7) % 50)
                item.frameRate = 30
                year.append(item)
            }

            // Dates through the year (the phone arrives in late September 2021).
            for index in year.indices {
                let firstDay = year[index].modelRaw == phone.model && row.year == 2021 ? 267 : 1
                year[index].captureDate = date(year: row.year, dayFrom: firstDay, random: &random)
            }
            // Places: the trips' shares of the year, home for the rest. A
            // camera without GPS leaves some photos with no place at all.
            shuffle(&year, random: &random)
            var start = 0
            for trip in trips[row.year] ?? [] {
                let count = Int((Double(year.count) * trip.share).rounded())
                for index in start..<min(year.count, start + count) { place(&year[index], trip.code, trip.name) }
                start += count
            }
            for index in start..<year.count { place(&year[index], home.0, home.1) }
            for index in year.indices where year[index].modelRaw != phone.model && index % 7 == 3 {
                year[index].countryCode = nil
                year[index].countryName = nil
            }

            year.sort { ($0.captureDate ?? "", $0.fileName ?? "") < ($1.captureDate ?? "", $1.fileName ?? "") }
            items += year
        }
        for index in items.indices { items[index].sourceItemId = String(format: "sample-%05d", index + 1) }
        return items
    }

    private static func photo(_ kit: Kit, year: Int, number: Int, random: inout SeededGenerator) -> MediaItem {
        let lenses = kit.lenses.filter { $0.from <= year }
        let lens = lenses[pick(lenses.map(\.weight), random: &random)]
        let focal = lens.focals[pick(lens.focals.map(\.2), random: &random)]
        var item = MediaItem(sourceItemId: "", kind: .photo)
        item.makeRaw = kit.make
        item.modelRaw = kit.model
        item.lens = lens.name
        item.focalLength = focal.0
        item.focalLength35 = focal.1
        item.aperture = lens.aperture
        item.exposureTime = [1.0 / 60, 1.0 / 125, 1.0 / 250, 1.0 / 500][random.next(below: 4)]
        item.iso = [100, 200, 400, 800, 1600][random.next(below: 5)]
        item.width = kit.width
        item.height = kit.height
        item.fileFormat = kit.fileFormat
        item.fileName = String(format: "DSC_%04d.%@", number, kit.fileFormat)
        return item
    }

    private static func place(_ item: inout MediaItem, _ code: String, _ name: String) {
        item.countryCode = code
        item.countryName = name
    }

    /// An index into `weights`, drawn in proportion to them.
    private static func pick(_ weights: [Int], random: inout SeededGenerator) -> Int {
        var roll = random.next(below: weights.reduce(0, +))
        for (index, weight) in weights.enumerated() {
            if roll < weight { return index }
            roll -= weight
        }
        return weights.count - 1
    }

    private static func date(year: Int, dayFrom: Int, random: inout SeededGenerator) -> String {
        let monthDays = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        var day = dayFrom + random.next(below: 365 - dayFrom + 1) - 1
        var month = 0
        while day >= monthDays[month] { day -= monthDays[month]; month += 1 }
        let hour = 7 + random.next(below: 14)
        let minute = random.next(below: 60)
        let second = random.next(below: 60)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", year, month + 1, day + 1, hour, minute, second)
    }

    /// Fisher–Yates with the seeded generator, so the order never depends on the standard library.
    private static func shuffle(_ items: inout [MediaItem], random: inout SeededGenerator) {
        guard items.count > 1 else { return }
        for index in stride(from: items.count - 1, to: 0, by: -1) {
            items.swapAt(index, random.next(below: index + 1))
        }
    }
}

/// SplitMix64: small, fast and the same on every platform and Swift version.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 ..< bound.
    mutating func next(below bound: Int) -> Int { Int(next() % UInt64(bound)) }
}
