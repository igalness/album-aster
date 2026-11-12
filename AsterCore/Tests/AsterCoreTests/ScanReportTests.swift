import Foundation
import Testing
@testable import AsterCore

@Suite struct ScanReportTests {
    private func fixtureReport() throws -> [String: Any] {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let json = try ScanReport.scan(library: Fixture.library, workingDirectory: temp.url).jsonData()
        return try JSONSerialization.jsonObject(with: json) as! [String: Any]
    }

    @Test func fixtureReportMatchesExpected() throws {
        let report = try fixtureReport()
        let expected = Fixture.expected
        #expect(report["schemaVersion"] as? String == "1.2")
        #expect(report["imageDocsNotDeleted"] as? Int == expected["imageItems"] as? Int)
        #expect(report["videoDocsNotDeleted"] as? Int == expected["videoItems"] as? Int)
        #expect(report["deletedAssetsSkipped"] as? Int == expected["deletedImagesSkipped"] as? Int)
        #expect(report["nonAssetDocsSkipped"] as? Int == expected["nonAssetDocsSkipped"] as? Int)
        for key in ["byRawModel", "byRawMake", "byYear"] {
            #expect(report[key] as? [String: Int] == expected[key] as? [String: Int], "\(key)")
        }
        #expect(report["byLens"] as? [String: Int] == expected["byLens"] as? [String: Int])
        #expect(report["byCountry"] as? [String: Int] == expected["byCountry"] as? [String: Int])
    }

    @Test func fixtureReportHasCoverageAndTiming() throws {
        let report = try fixtureReport()
        #expect(report["withLocation"] as? Int == 4)
        #expect(report["withFocal35"] as? Int == 8)
        #expect(report["countries"] as? Int == 3)
        let coverage = try #require(report["fieldCoverage"] as? [String: Int])
        #expect(coverage["captureDate"] == 11)
        #expect(coverage["make"] == 10)
        #expect(coverage["model"] == 10)
        #expect(coverage["lens"] == 8)
        #expect(coverage["focalLength"] == 10)
        #expect(coverage["focal35"] == 8)
        #expect(coverage["fNumber"] == 10)
        #expect(coverage["iso"] == 10)
        #expect(coverage["location"] == 4)
        #expect((report["scanSeconds"] as? Double ?? -1) >= 0)
        #expect(report["decodeFailures"] as? Int == 0)
        #expect(report["accountFolder"] as? String == "0123456789abcdef0123456789abcdef")
    }

    @Test func coverageTreatsEmptyStringsAsMissing() throws {
        let store = try MediaStore.inMemory()
        var blank = MediaItem(sourceItemId: "blank", kind: .photo)
        blank.captureDate = ""
        blank.makeRaw = " "
        blank.modelRaw = ""
        blank.lens = ""
        var full = MediaItem(sourceItemId: "full", kind: .photo)
        full.captureDate = "2020-01-01T00:00:00"
        full.makeRaw = "Apple"
        full.modelRaw = "iPhone 13"
        full.lens = "iPhone 13 front camera 2.71mm f/2.2"
        try store.importSource(ListSource(location: "l", items: [blank, full]))
        let coverage = try ScanReport.fieldCoverage(in: store)
        #expect(coverage["captureDate"] == 1)
        #expect(coverage["make"] == 1)
        #expect(coverage["model"] == 1)
        #expect(coverage["lens"] == 1)
    }

    @Test func reportHasCleanGroupsAndOneLensFocalLengths() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let tamron = "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"
        let report = try JSONSerialization.jsonObject(
            with: try ScanReport.scan(library: Fixture.library, workingDirectory: temp.url, lens: tamron).jsonData()
        ) as! [String: Any]
        #expect(report["byFocalLengthForLens"] as? [String: Int] == ["24": 1, "70": 1])
        #expect((report["byBrand"] as? [String: Int])?["Olympus"] == 2)
        #expect((report["focal35Buckets"] as? [String: Int])?["unknown"] == 3)
        for key in ["byCamera", "byPhoneCamera", "byFocalRange", "byFocalLength"] {
            #expect(report[key] is [String: Int], "\(key)")
        }
    }

    @Test func jsonIsStableAndSorted() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let report = try ScanReport.scan(library: Fixture.library, workingDirectory: temp.url)
        let text = String(decoding: try report.jsonData(), as: UTF8.self)
        let keys = ["accountFolder", "byCountry", "byLens", "byRawMake", "byRawModel", "byYear"]
        let positions = keys.map { text.range(of: "\"\($0)\"")!.lowerBound }
        #expect(positions == positions.sorted())
    }
}
