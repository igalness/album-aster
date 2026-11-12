import Foundation

// MARK: camera

extension CleanUp {
    /// Model strings that name the same camera another way: hardware codes,
    /// regional model numbers. Keyed by clean brand, then raw model (trimmed).
    static let modelAliases: [String: [String: String]] = [
        "Apple": [
            "iPhone11,8": "iPhone XR",
        ],
        "Sony": [
            "LT25i": "Xperia V",
            "D5803": "Xperia Z3 Compact",
        ],
        "Xiaomi": [
            "24090RA29G": "Redmi Note 14 Pro 5G",
            "Redmi Note 14 Pro 5G/24090RA29G": "Redmi Note 14 Pro 5G",
            "M2101K6G": "Redmi Note 10 Pro",
        ],
        "Motorola": [
            "MB526": "Defy+",
        ],
    ]

    /// Separates brand and camera in a camera group key.
    public static let cameraKeySeparator = " · "

    /// The camera name shown under its brand: the raw model without a
    /// repeated brand ("NIKON D610" → "D610"). `nil` for a missing model or
    /// one that is unreadable bytes rather than a name.
    public static func camera(make: String?, model: String?) -> String? {
        guard var model = nonBlank(model), isReadable(model) else { return nil }
        let brand = brand(make: make, model: model)
        if let brand, let alias = alias(brand: brand, model: model) { return alias }
        // Strip the brand, or the maker's first word, when the model repeats it.
        let candidates = [brand, nonBlank(make)?.split(separator: " ").first.map(String.init)].compactMap { $0 }
        for prefix in candidates {
            let upper = model.uppercased(), p = prefix.uppercased()
            if upper.hasPrefix(p + " ") || upper.hasPrefix(p + "-") && p.count > 2 {
                let stripped = model.dropFirst(p.count + 1).trimmingCharacters(in: .whitespaces)
                if !stripped.isEmpty { model = stripped }
                break
            }
        }
        return model
    }

    /// The group key for the cameras statistic: `Brand · Camera`, or just the
    /// camera when the brand is unknown. `nil` when there is no camera.
    public static func cameraKey(make: String?, model: String?) -> String? {
        guard let camera = camera(make: make, model: model) else { return nil }
        guard let brand = brand(make: make, model: model) else { return camera }
        return brand + cameraKeySeparator + camera
    }

    /// Splits a camera group key back into brand and camera name.
    public static func splitCameraKey(_ key: String) -> (brand: String?, camera: String) {
        guard let range = key.range(of: cameraKeySeparator) else { return (nil, key) }
        return (String(key[..<range.lowerBound]), String(key[range.upperBound...]))
    }

    private static func alias(brand: String, model: String) -> String? {
        guard let table = modelAliases[brand] else { return nil }
        if let exact = table[model] { return exact }
        // Hardware codes carry a software version: "iPhone11,8 - 12.1.4".
        if let code = model.split(separator: " ").first, let match = table[String(code)] { return match }
        return nil
    }

    /// A model is a name if it has no control characters and at least one
    /// ASCII letter or digit. Some phones write random bytes instead.
    static func isReadable(_ model: String) -> Bool {
        guard !model.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }
        return model.unicodeScalars.contains { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }
    }
}
