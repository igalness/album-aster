// Dimensions over clean values. Each groups on a clean-up SQL function
// (`CleanUpFunctions`), so the store keeps raw values and a better rule
// needs no rescan.

extension Dimension {
    /// Clean brand: "NIKON CORPORATION" and "NIKON" are both Nikon.
    public static let brand = Dimension(
        id: "brand", name: "Brand", keyExpression: "aster_brand(m.make_raw, m.model_raw)",
        unknownKey: "", ordering: .countDescending, topN: 6
    )

    /// Clean camera, keyed `Brand · Camera` (see `CleanUp.splitCameraKey`).
    public static let camera = Dimension(
        id: "camera", name: "Camera", keyExpression: "aster_camera(m.make_raw, m.model_raw)",
        unknownKey: "", ordering: .countDescending, topN: 12
    )

    /// Lens as found, except Apple phone lenses, which read "iPhone 13 · main"
    /// so two strings for one physical lens are one group.
    public static let lensName = Dimension(
        id: "lensName", name: "Lens", keyExpression: "aster_lens(m.lens)",
        unknownKey: "", ordering: .countDescending, topN: 15
    )

    /// Which camera of a phone: front, or back ultra wide, main or telephoto.
    /// Photos not taken with a phone are left out entirely.
    public static let phoneCamera = Dimension(
        id: "phoneCamera", name: "Phone camera",
        keyExpression: "aster_phone_camera(m.make_raw, m.model_raw, m.lens, m.focal_length)",
        unknownKey: "unknown", ordering: .countDescending,
        inclusion: "aster_is_phone(m.make_raw, m.model_raw)"
    )

    /// 35mm-equivalent focal range: the file's value, else derived with the
    /// camera's crop factor. Buckets stay in focal order.
    public static let focalRange = Dimension(
        id: "focalRange", name: "Focal range",
        keyExpression: "aster_focal_bucket(aster_focal35(m.make_raw, m.model_raw, m.focal_length, m.focal_length_35))",
        unknownKey: "unknown", ordering: .fixed(CleanUp.focalBuckets)
    )

    /// Focal ranges from the files' own 35mm-equivalent values only, with no
    /// crop-factor derivation. Used to check against the reference scan.
    public static let focalRangeFileOnly = Dimension(
        id: "focalRangeFileOnly", name: "Focal range (file values)",
        keyExpression: "aster_focal_bucket(m.focal_length_35)",
        unknownKey: "unknown", ordering: .fixed(CleanUp.focalBuckets)
    )

    /// Focal length as shot, one group per millimetre, in focal order.
    public static let focalLength = Dimension(
        id: "focalLength", name: "Focal length", keyExpression: "aster_focal_length(m.focal_length)",
        unknownKey: "unknown", ordering: .numericAscending
    )

    /// 35mm-equivalent focal length, one group per millimetre, in focal order:
    /// the file's value, else derived with the camera's crop factor.
    public static let focalLength35 = Dimension(
        id: "focalLength35", name: "Focal length, 35mm equivalent",
        keyExpression: "aster_focal_length(aster_focal35(m.make_raw, m.model_raw, m.focal_length, m.focal_length_35))",
        unknownKey: "unknown", ordering: .numericAscending
    )
}
