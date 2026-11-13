// The dimensions and measures that ship. Each is one descriptor; to add one,
// declare it in its own file and list it in `builtIn`.

extension Dimension {
    public static let builtIn: [Dimension] = [
        .rawMake, .rawModel, .lens, .year, .country, .aperture,
        .brand, .camera, .phoneCamera, .lensName, .focalRange, .focalLength, .focalLength35,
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

    /// Capture year. Years before 1975 or after the current year are undated.
    public static let year = Dimension(
        id: "year", name: "Year",
        keyExpression: """
            CASE WHEN substr(m.capture_date, 1, 4) GLOB '[0-9][0-9][0-9][0-9]'
                  AND CAST(substr(m.capture_date, 1, 4) AS INTEGER)
                      BETWEEN 1975 AND CAST(strftime('%Y', 'now', 'localtime') AS INTEGER)
                 THEN substr(m.capture_date, 1, 4) END
            """,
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
