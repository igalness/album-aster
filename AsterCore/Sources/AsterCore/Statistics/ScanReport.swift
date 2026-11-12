import Foundation
import GRDB

/// The result of scanning one Lightroom library into a fresh in-memory store:
/// raw grouped counts and field coverage, keyed like `reference-stats.json`.
/// This is what `aster-scan` prints.
public struct ScanReport: Sendable {
    public let summary: LightroomReadSummary
    public let scanSeconds: Double
    public let groups: [String: [GroupCount]]
    public let coverage: [String: Int]

    /// Dimensions in the report and the JSON key each is written under.
    static let dimensionKeys: [(key: String, dimension: Dimension)] = [
        ("byRawModel", .rawModel),
        ("byRawMake", .rawMake),
        ("byLens", .lens),
        ("byYear", .year),
        ("byCountry", .country),
        ("byBrand", .brand),
        ("byCamera", .camera),
        ("byPhoneCamera", .phoneCamera),
        ("byFocalRange", .focalRange),
        ("focal35Buckets", .focalRangeFileOnly),
        ("byFocalLength", .focalLength),
    ]

    /// Photos with a value in each field. An empty or blank string is a
    /// missing value, the same as no value at all.
    static let coverageColumns: [(key: String, condition: String)] = [
        ("captureDate", "NULLIF(TRIM(m.capture_date), '') IS NOT NULL"),
        ("make", "NULLIF(TRIM(m.make_raw), '') IS NOT NULL"),
        ("model", "NULLIF(TRIM(m.model_raw), '') IS NOT NULL"),
        ("lens", "NULLIF(TRIM(m.lens), '') IS NOT NULL"),
        ("focalLength", "m.focal_length IS NOT NULL"),
        ("focal35", "m.focal_length_35 IS NOT NULL"),
        ("fNumber", "m.aperture IS NOT NULL"),
        ("iso", "m.iso IS NOT NULL"),
        ("location", "(m.latitude IS NOT NULL OR m.country_name IS NOT NULL)"),
    ]

    /// Photos in `store` with a value in each of `coverageColumns`.
    static func fieldCoverage(in store: MediaStore) throws -> [String: Int] {
        try store.writer.read { db in
            var coverage: [String: Int] = [:]
            for (key, condition) in coverageColumns {
                coverage[key] = try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM media_item m WHERE m.media_kind = 'photo' AND \(condition)"
                ) ?? 0
            }
            return coverage
        }
    }

    /// Scans `library` and reports it. With `lens`, the report also has the
    /// focal lengths of that one lens under `byFocalLengthForLens`.
    public static func scan(library: URL, workingDirectory: URL, lens: String? = nil) throws -> ScanReport {
        let start = ContinuousClock.now
        let store = try MediaStore.inMemory()
        let result = try store.importSource(LightroomSource(library: library, workingDirectory: workingDirectory))
        let statistics = Statistics(store: store)
        var groups: [String: [GroupCount]] = [:]
        for (key, dimension) in dimensionKeys {
            groups[key] = try statistics.groupedCounts(dimension)
        }
        if let lens {
            groups["byFocalLengthForLens"] = try statistics.groupedCounts(.focalLength, filters: FilterSet(lens: lens))
        }
        let coverage = try fieldCoverage(in: store)
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return ScanReport(summary: result.summary, scanSeconds: seconds, groups: groups, coverage: coverage)
    }

    public func jsonObject() -> [String: Any] {
        var object: [String: Any] = [
            "schemaVersion": summary.schemaVersion,
            "accountFolder": summary.accountFolder.lastPathComponent,
            "otherAccountFolders": summary.otherAccountFolders.map(\.lastPathComponent),
            "imageDocsNotDeleted": summary.images,
            "videoDocsNotDeleted": summary.videos,
            "deletedAssetsSkipped": summary.deletedAssetsSkipped,
            "otherAssetsSkipped": summary.otherAssetsSkipped,
            "nonAssetDocsSkipped": summary.nonAssetDocsSkipped,
            "decodeFailures": summary.decodeFailures.count,
            "fieldCoverage": coverage,
            "withFocal35": coverage["focal35"] ?? 0,
            "withLocation": coverage["location"] ?? 0,
            "countries": groups["byCountry"]?.filter { !$0.isUnknown }.count ?? 0,
            "scanSeconds": (scanSeconds * 1000).rounded() / 1000,
        ]
        for (key, list) in groups {
            object[key] = Dictionary(uniqueKeysWithValues: list.map { ($0.key, Int($0.value)) })
        }
        return object
    }

    /// Pretty-printed JSON with sorted keys, so two scans diff cleanly.
    public func jsonData() throws -> Data {
        try JSONSerialization.data(withJSONObject: jsonObject(), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
