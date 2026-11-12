extension Dimension {
    /// F-number as shot, rounded to one decimal and written like `f/2.8`.
    /// Groups on the `aperture` column every importer already fills.
    public static let aperture = Dimension(
        id: "aperture", name: "Aperture",
        keyExpression: "CASE WHEN m.aperture > 0 THEN printf('f/%g', round(m.aperture, 1)) END",
        unknownKey: "unknown", ordering: .countDescending, topN: 12
    )
}
