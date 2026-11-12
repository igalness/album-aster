import Foundation

// MARK: 35mm-equivalent focal length

extension CleanUp {
    /// Crop factors for cameras whose files may lack `FocalLengthIn35mmFilm`.
    /// Keyed by clean brand, then a regular expression on the clean camera
    /// name (anchored at both ends, case-insensitive); the first match wins.
    ///
    /// System cameras use their sensor format. Fixed-lens compacts use the
    /// maker's published zoom range (35mm equivalent ÷ actual). Single-lens
    /// phones use the ratio their own files record. Multi-lens phones are
    /// left out: one factor cannot fit all their lenses. Checked in M4-06
    /// against the Lensfun camera database and maker specifications; every
    /// factor found there is within 5%. Models found in neither are approximate.
    static let cropFactorRules: [String: [(pattern: String, factor: Double)]] = [
        "Nikon": [
            (#"D(3|4|5|6|600|610|700|750|780|800E?|810|850|3X|4S|DF)( .*)?"#, 1.0),
            (#"Z ?(5|6|7|8|9|f)( ?II|_2)?( .*)?"#, 1.0),
            (#"Zf"#, 1.0),
            (#"D\d{2,4}( .*)?"#, 1.5),
            (#"Z ?(50|30|fc)( .*)?"#, 1.5),
            (#"E4100"#, 6.03),
        ],
        "Canon": [
            (#"EOS (5D|6D|1D[ sS]|1D X|1Ds|-1D|-1Ds|R|RP|R3|R5|R6|R8)( .*)?|EOS-1D.*"#, 1.0),
            (#"EOS (\d{2,4}D|7D|M\d*|R7|R10|R50|R100|Rebel|Kiss)( .*)?"#, 1.6),
            (#"PowerShot A95|DIGITAL IXUS 500|PowerShot G[56]"#, 4.86),
            (#"PowerShot A620"#, 4.79),
            (#"PowerShot A520|PowerShot A700"#, 6.03),
            (#"PowerShot SX100 IS"#, 6.0),
            (#"DIGITAL IXUS 80 IS"#, 6.02), // Lensfun 6.02 (was 5.65)
        ],
        "Fujifilm": [
            (#"X-(T|S|E|H|Pro|A|M)\d+.*|X100.*|XF10|X-T\d+.*"#, 1.5),
            (#"GFX.*"#, 0.79),
            (#"FinePix2800ZOOM"#, 6.33),
        ],
        "Sony": [
            (#"ILCE-(7|9|1).*"#, 1.0),
            (#"ILCE-\d{4}.*|NEX-.*|ILCE-6.*"#, 1.5),
            (#"DSC-H10|DSC-T30"#, 6.0),
            (#"DSC-F828"#, 3.92),
            (#"Xperia Z3 Compact"#, 5.43),
        ],
        "Panasonic": [
            (#"DMC-FZ35"#, 5.63),
            (#"DMC-G.*|DC-G.*|DMC-GX.*|DC-GH.*"#, 2.0),
        ],
        "Olympus": [
            (#"E-M.*|E-P.*|E-PL.*"#, 2.0),
            // 5.8-17.4 mm = 35-105 mm (Olympus D-565 / D-560 specs; was 6.55)
            (#"X300,D565Z,C450Z|X250,D560Z,C350Z"#, 6.03),
            (#"SP510UZ|C765UZ|C740UZ"#, 6.03),
            (#"SP350"#, 4.75),
            (#"X-2,C-50Z"#, 4.87),
        ],
        "Apple": [
            (#"iPhone 4"#, 9.09),
        ],
        "Nokia": [
            (#"N82|N95"#, 6.25), // approximate: no published 35mm equivalent found (M4-06)
        ],
        "DJI": [
            (#"FC220"#, 5.5),
            (#"OT110|Osmo Pocket"#, 5.65),
        ],
    ]

    private static let compiledCropRules: [String: [(regex: NSRegularExpression, factor: Double)]] =
        cropFactorRules.mapValues { rules in
            rules.map { (try! NSRegularExpression(pattern: "^(?:" + $0.pattern + ")$", options: [.caseInsensitive]), $0.factor) }
        }

    /// The built-in crop factor for a camera, or `nil` when the table has none.
    public static func cropFactor(make: String?, model: String?) -> Double? {
        guard let brand = brand(make: make, model: model), let camera = camera(make: make, model: model),
              let rules = compiledCropRules[brand] else { return nil }
        let range = NSRange(camera.startIndex..., in: camera)
        return rules.first { $0.regex.firstMatch(in: camera, range: range) != nil }?.factor
    }

    /// The 35mm-equivalent focal length: the file's value when it has one,
    /// otherwise the focal length times the camera's crop factor.
    public static func focalLength35(make: String?, model: String?, focalLength: Double?, fileValue: Double?) -> Double? {
        if let fileValue, fileValue > 0 { return fileValue }
        guard let focalLength, focalLength > 0, let factor = cropFactor(make: make, model: model) else { return nil }
        return (focalLength * factor * 10).rounded() / 10
    }

    // MARK: prime markers

    /// The classic prime focal lengths, in 35mm-equivalent millimetres.
    public static let classicPrimes: [Double] = [24, 28, 35, 50, 85, 135]

    /// Where the classic primes fall on a lens's own scale (focal length as
    /// shot), for a lens used at `cropFactor`.
    public static func primeMarkers(cropFactor: Double) -> [(equivalent: Double, asShot: Double)] {
        classicPrimes.map { ($0, $0 / cropFactor) }
    }

    // MARK: focal buckets

    /// Lower edges of the focal-range buckets, in millimetres (35mm equivalent).
    static let focalBucketEdges: [(lower: Double, key: String)] = [
        (0, "<18"), (18, "18-23"), (24, "24-34"), (35, "35-49"), (50, "50-69"),
        (70, "70-104"), (105, "105-199"), (200, "200-399"), (400, "400+"),
    ]

    /// Bucket keys in focal order.
    public static var focalBuckets: [String] { focalBucketEdges.map(\.key) }

    /// The bucket a 35mm-equivalent focal length falls in. Buckets are
    /// half-open, so 49.5 mm is in 35-49 and 50 mm in 50-69.
    public static func focalBucket(_ focal35: Double) -> String {
        focalBucketEdges.last { focal35 >= $0.lower }!.key
    }

    /// The group key for one focal length as shot: whole millimetres, with
    /// one decimal below 10 mm where phone and compact lenses live.
    public static func focalLengthKey(_ focalLength: Double) -> String {
        if focalLength < 10 {
            let tenths = (focalLength * 10).rounded() / 10
            return tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
        }
        return String(Int(focalLength.rounded()))
    }
}
