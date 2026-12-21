import Foundation

// The dimensions and measures that ship. Each is one descriptor; to add one,
// declare it in its own file and list it in `builtIn`.

extension Dimension {
    public static let builtIn: [Dimension] = [
        .rawMake, .rawModel, .lens, .year, .month, .country,
        .brand, .camera, .phoneCamera, .lensName, .focalRange, .focalLength, .focalLength35,
        .apertureThird, .apertureThirdAllCameras, .apertureStop, .apertureStopAllCameras,
        .stopsDown, .stopsDownAllCameras, .stopsDownStop, .stopsDownStopAllCameras, .stopsDownSplit,
    ]

    /// Maker string exactly as found. `brand` is the clean version.
    public static let rawMake = Dimension(
        id: "rawMake", name: "Make (raw)", keyExpression: "m.make_raw",
        unknownKey: "", ordering: .countDescending
    )

    /// Model string exactly as found.
    public static let rawModel = Dimension(
        id: "rawModel", name: "Camera model (raw)", keyExpression: "m.model_raw",
        unknownKey: "", ordering: .countDescending, topN: 12
    )

    public static let lens = Dimension(
        id: "lens", name: "Lens", keyExpression: "m.lens",
        unknownKey: "", ordering: .countDescending, topN: 15
    )

    /// A capture date with a usable year: 1975 to the current year.
    static let isDated = """
        substr(m.capture_date, 1, 4) GLOB '[0-9][0-9][0-9][0-9]'
              AND CAST(substr(m.capture_date, 1, 4) AS INTEGER)
                  BETWEEN 1975 AND CAST(strftime('%Y', 'now', 'localtime') AS INTEGER)
        """

    /// Capture year. Years before 1975 or after the current year are undated.
    public static let year = Dimension(
        id: "year", name: "Year",
        keyExpression: "CASE WHEN \(isDated) THEN substr(m.capture_date, 1, 4) END",
        unknownKey: "undated", ordering: .keyAscending
    )

    /// The last month a photo can be dated in: December of the current year,
    /// as the Years statistic counts it.
    static var lastDatedMonth: String { "\(Calendar.current.component(.year, from: Date()))-12" }

    /// The capture month as "2019-03", NULL when undated (M14-02), from the
    /// stored `capture_month` (M14-03): a dated photo whose month cannot be
    /// read counts in January, so every photo with a year has a month and
    /// the two dimensions agree.
    static var monthKeyExpression: String {
        "(CASE WHEN m.capture_month <= '\(lastDatedMonth)' THEN m.capture_month END)"
    }

    /// Capture month, for Years with a range of 24 months or fewer (M14-02).
    public static let month = Dimension(
        id: "month", name: "Month", keyExpression: monthKeyExpression,
        unknownKey: "undated", ordering: .keyAscending
    )

    public static let country = Dimension(
        id: "country", name: "Country", keyExpression: "m.country_name",
        unknownKey: "unknown", ordering: .countDescending, topN: 12
    )
}

extension Measure {
    public static let builtIn: [Measure] = [.itemCount]

    public static let itemCount = Measure(id: "itemCount", name: "Number of items", aggregate: "COUNT(*)")
}
