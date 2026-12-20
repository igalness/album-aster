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

    /// One phone photo's inputs to the phone camera rule.
    private struct PhoneInput: Hashable { let make: String?, model: String?, lens: String?, focalLength: Double? }
    private static let phoneCameraCache = Mutex<[PhoneInput: PhoneCamera?]>([:])
    /// How often the rule itself ran, per model: for checking it runs once per input.
    private static let phoneCameraRuns = Mutex<[String: Int]>([:])

    /// Which camera of a phone took the photo (`CleanUp.phoneCamera`), worked
    /// out once per distinct input (M19-01). A library has a few hundred
    /// distinct inputs and tens of thousands of phone photos; the rule in full
    /// on every row made Phone cameras four times slower to re-count than the
    /// other statistics.
    static func phoneCamera(make: String?, model: String?, lens: String?, focalLength: Double?) -> PhoneCamera? {
        let input = PhoneInput(make: make, model: model, lens: lens, focalLength: focalLength)
        if let hit = phoneCameraCache.withLock({ $0[input] }) { return hit }
        // Not a phone: no need to read the lens. The make and model are worked out once already.
        let camera = info(make: make, model: model).deviceClass.isPhone
            ? CleanUp.phoneCamera(make: make, model: model, lens: lens, focalLength: focalLength) : nil
        phoneCameraCache.withLock { $0[input] = .some(camera) }
        phoneCameraRuns.withLock { $0[model ?? "", default: 0] += 1 }
        return camera
    }

    /// How often the phone camera rule ran for `model` (tests).
    static func phoneCameraWorkedOut(model: String) -> Int { phoneCameraRuns.withLock { $0[model] ?? 0 } }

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
        // M32-04: a phone or a tablet, whose photos Apertures leaves out with all lenses.
        DatabaseFunction("aster_is_phone_or_tablet", argumentCount: 2, pure: true) { v in
            let deviceClass = info(make: string(v[0]), model: string(v[1])).deviceClass
            return deviceClass.isPhone || deviceClass == .tablet
        },
        // M32-04: the stored f-number's step in thirds of a stop, and its whole stop.
        DatabaseFunction("aster_aperture_third", argumentCount: 1, pure: true) { v in
            double(v[0]).flatMap(ApertureScale.thirdKey)
        },
        DatabaseFunction("aster_aperture_stop", argumentCount: 1, pure: true) { v in
            double(v[0]).flatMap(ApertureScale.wholeStopKey)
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
            phoneCamera(make: string(v[0]), model: string(v[1]), lens: string(v[2]), focalLength: double(v[3]))?.rawValue
        },
    ]

    static func register(in db: Database) {
        all.forEach { db.add(function: $0) }
    }
}
