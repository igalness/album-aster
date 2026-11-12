import Foundation

/// The clean-up layer: turns raw values from the store into the names and
/// numbers the charts show. Raw values stay untouched in the store; these
/// rules run at query time (see `CleanUpFunctions`), so improving a rule
/// never needs a rescan.
public enum CleanUp {}

// MARK: brand

extension CleanUp {
    /// Maker strings that start with one of these words (case-insensitive)
    /// belong to that brand. Longer prefixes are listed before shorter ones
    /// that they start with ("SONY ERICSSON" before "SONY").
    static let brandPrefixes: [(prefix: String, brand: String)] = [
        ("NIKON", "Nikon"),
        ("CANON", "Canon"),
        ("FUJIFILM", "Fujifilm"),
        ("FUJI PHOTO FILM", "Fujifilm"),
        ("APPLE", "Apple"),
        ("PANASONIC", "Panasonic"),
        ("OLYMPUS", "Olympus"),
        ("OM DIGITAL SOLUTIONS", "OM System"),
        ("SONY ERICSSON", "Sony Ericsson"),
        ("SONY", "Sony"),
        ("NOKIA", "Nokia"),
        ("HMD GLOBAL", "Nokia"),
        ("DJI", "DJI"),
        ("XIAOMI", "Xiaomi"),
        ("MOTOROLA", "Motorola"),
        ("GOPRO", "GoPro"),
        ("HEWLETT-PACKARD", "HP"),
        ("HP", "HP"),
        ("EASTMAN KODAK", "Kodak"),
        ("KODAK", "Kodak"),
        ("SAMSUNG", "Samsung"),
        ("GOOGLE", "Google"),
        ("HUAWEI", "Huawei"),
        ("ONEPLUS", "OnePlus"),
        ("LG ELECTRONICS", "LG"),
        ("LGE", "LG"),
        ("LEICA", "Leica"),
        ("PENTAX", "Pentax"),
        ("RICOH", "Ricoh"),
        ("CASIO", "Casio"),
        ("KONICA MINOLTA", "Konica Minolta"),
        ("MINOLTA", "Minolta"),
        ("SIGMA", "Sigma"),
        ("HASSELBLAD", "Hasselblad"),
        ("INSTA360", "Insta360"),
        ("ARASHI VISION", "Insta360"),
        ("NORITSU", "Noritsu"),
    ]

    /// Words that only say "company" and are dropped from unknown maker names.
    static let corporateWords: Set<String> = [
        "CORPORATION", "CORP", "CORP.", "CO", "CO.", "CO.,LTD", "CO.,LTD.", "CO,.LTD.", "LTD", "LTD.",
        "INC", "INC.", "COMPANY", "IMAGING", "OPTICAL", "ELECTRONICS", "AG", "GMBH", "LIMITED",
    ]

    /// The clean brand for a raw maker string, or `nil` when there is none.
    /// A blank maker is unknown unless the model is an iPhone or iPad.
    public static func brand(make: String?, model: String?) -> String? {
        guard let make = nonBlank(make) else {
            if let model = nonBlank(model), model.hasPrefix("iPhone") || model.hasPrefix("iPad") { return "Apple" }
            return nil
        }
        let upper = make.uppercased()
        for (prefix, brand) in brandPrefixes where upper.hasPrefix(prefix) {
            // Whole words only: "HP" must not claim "HPX".
            let rest = upper.dropFirst(prefix.count)
            if rest.isEmpty || !(rest.first!.isLetter) { return brand }
        }
        return fallbackBrand(make)
    }

    /// An unknown maker: drop corporate words, and title-case shouting.
    private static func fallbackBrand(_ make: String) -> String? {
        let words = make.split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { !corporateWords.contains($0.uppercased()) }
        guard !words.isEmpty else { return make }
        let joined = words.joined(separator: " ")
        guard joined == joined.uppercased(), joined.contains(where: \.isLetter) else { return joined }
        return words.map { $0.prefix(1) + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    static func nonBlank(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
