import Foundation
import GRDB
import Synchronization

/// The clean-up rules as SQL functions, so dimensions can group on clean
/// values while the store keeps raw ones. Registered on every store connection.
enum CleanUpFunctions {
    /// Everything the rules derive from a make and model, worked out once per
    /// distinct pair: a library has a few hundred pairs and many thousand photos.
    struct CameraInfo: Sendable {
        let brand: String?
        let cameraKey: String?
        let deviceClass: DeviceClass
        let cropFactor: Double?
    }

    private struct Pair: Hashable { let make: String?, model: String? }
    private static let cache = Mutex<[Pair: CameraInfo]>([:])

    static func info(make: String?, model: String?) -> CameraInfo {
        let pair = Pair(make: make, model: model)
        if let hit = cache.withLock({ $0[pair] }) { return hit }
        let info = CameraInfo(
            brand: CleanUp.brand(make: make, model: model),
            cameraKey: CleanUp.cameraKey(make: make, model: model),
            deviceClass: CleanUp.deviceClass(make: make, model: model),
            cropFactor: CleanUp.cropFactor(make: make, model: model)
        )
        cache.withLock { $0[pair] = info }
        return info
    }

    private static func string(_ value: DatabaseValue) -> String? { String.fromDatabaseValue(value) }

    private static let lensCache = Mutex<[String: String]>([:])

    /// The clean lens name: an Apple phone lens as "iPhone 13 · main", any other as found.
    static func lensName(_ raw: String?) -> String? {
        guard let raw = CleanUp.nonBlank(raw) else { return nil }
        if let hit = lensCache.withLock({ $0[raw] }) { return hit }
        let name = CleanUp.phoneLensLabel(raw) ?? raw
        lensCache.withLock { $0[raw] = name }
        return name
    }
    private static func double(_ value: DatabaseValue) -> Double? { Double.fromDatabaseValue(value) }

    static let all: [DatabaseFunction] = [
        DatabaseFunction("aster_brand", argumentCount: 2, pure: true) { v in
            info(make: string(v[0]), model: string(v[1])).brand
        },
        DatabaseFunction("aster_camera", argumentCount: 2, pure: true) { v in
            info(make: string(v[0]), model: string(v[1])).cameraKey
        },
        DatabaseFunction("aster_is_phone", argumentCount: 2, pure: true) { v in
            info(make: string(v[0]), model: string(v[1])).deviceClass.isPhone
        },
        DatabaseFunction("aster_focal35", argumentCount: 4, pure: true) { v in
            if let file = double(v[3]), file > 0 { return file }
            guard let focal = double(v[2]), focal > 0,
                  let factor = info(make: string(v[0]), model: string(v[1])).cropFactor else { return nil }
            return (focal * factor * 10).rounded() / 10
        },
        DatabaseFunction("aster_focal_bucket", argumentCount: 1, pure: true) { v in
            guard let focal35 = double(v[0]), focal35 > 0 else { return nil }
            return CleanUp.focalBucket(focal35)
        },
        DatabaseFunction("aster_focal_length", argumentCount: 1, pure: true) { v in
            guard let focal = double(v[0]), focal > 0 else { return nil }
            return CleanUp.focalLengthKey(focal)
        },
        DatabaseFunction("aster_lens", argumentCount: 1, pure: true) { v in
            lensName(string(v[0]))
        },
        DatabaseFunction("aster_phone_camera", argumentCount: 4, pure: true) { v in
            CleanUp.phoneCamera(make: string(v[0]), model: string(v[1]), lens: string(v[2]), focalLength: double(v[3]))?.rawValue
        },
    ]

    static func register(in db: Database) {
        all.forEach { db.add(function: $0) }
    }
}
