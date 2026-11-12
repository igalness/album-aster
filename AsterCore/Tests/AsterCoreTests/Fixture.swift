import Foundation

/// Locations of the synthetic Lightroom fixture copied into the test bundle.
enum Fixture {
    static var directory: URL {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
    }

    static var library: URL {
        directory.appending(path: "Fixture.lrlibrary")
    }

    static var catalog: URL {
        library.appending(path: "0123456789abcdef0123456789abcdef/Managed Catalog.mcat")
    }

    static var expected: [String: Any] {
        let data = try! Data(contentsOf: directory.appending(path: "expected.json"))
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}
