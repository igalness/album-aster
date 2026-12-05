import GRDB

/// M23-01: one camera's photos with one stored lens name and focal length, and what
/// the clean-up rules make of them. Counts and lens names only: no file name, path,
/// date or place.
public struct PhoneLensCount: Sendable, Hashable {
    /// The clean camera name: "iPhone 13".
    public let camera: String
    /// The lens name as stored; `nil` when the photo has none.
    public let lens: String?
    /// The focal length as stored, in millimetres.
    public let focalLength: Double?
    /// What `CleanUp.phoneCamera(make:model:lens:focalLength:)` gives: Phone cameras' class.
    public let phoneCamera: PhoneCamera?
    /// The clean lens name Cameras by Lens and Lenses show ("iPhone 13 · main"), from the name alone.
    public let lensLabel: String?
    public let photos: Int
}

extension MediaStore {
    /// For every camera whose clean name starts with `cameraPrefix`, its photos by stored
    /// lens name and focal length, largest first.
    public func phoneLensCensus(cameraPrefix: String) throws -> [PhoneLensCount] {
        let rows = try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT make_raw, model_raw, lens, focal_length, COUNT(*) AS n
                FROM media_item WHERE media_kind = ?
                GROUP BY make_raw, model_raw, lens, focal_length
                """, arguments: [MediaKind.photo.rawValue])
        }
        struct Key: Hashable { let camera: String, lens: String?, focalLength: Double? }
        var counts: [Key: Int] = [:]
        var classes: [Key: PhoneCamera?] = [:]
        for row in rows {
            let make: String? = row["make_raw"], model: String? = row["model_raw"]
            guard let camera = CleanUp.camera(make: make, model: model), camera.hasPrefix(cameraPrefix) else { continue }
            let key = Key(camera: camera, lens: row["lens"], focalLength: row["focal_length"])
            counts[key, default: 0] += row["n"] as Int
            classes[key] = CleanUp.phoneCamera(make: make, model: model, lens: key.lens, focalLength: key.focalLength)
        }
        return counts.map { key, photos in
            PhoneLensCount(camera: key.camera, lens: key.lens, focalLength: key.focalLength, phoneCamera: classes[key] ?? nil,
                           lensLabel: CleanUpFunctions.lensName(key.lens),
                           photos: photos)
        }
        .sorted { ($0.photos, $1.camera, $1.lens ?? "") > ($1.photos, $0.camera, $0.lens ?? "") }
    }
}
