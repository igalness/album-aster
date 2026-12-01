#if DEBUG
// Debug builds only.
import Foundation

/// The synthetic Lightroom library of AsterCore's tests (`Fixtures/Fixture.lrlibrary`,
/// 13 invented photos), carried here so an isolated run can have a scanned
/// Lightroom tile without reading anyone's library (M19-01): rescanning it in a
/// UI test, and checking that a drop never changes it. The catalog is the test
/// fixture's bytes, deflated; the account folder name is the fixture's too.
enum FixtureLightroom {
    /// Writes the library into `folder` (made if needed) and returns it.
    static func write(into folder: URL) throws -> URL {
        let library = folder.appending(path: "Lightroom Library.lrlibrary", directoryHint: .isDirectory)
        let account = library.appending(path: "0123456789abcdef0123456789abcdef", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        guard let deflated = Data(base64Encoded: catalog.joined()),
              let bytes = try? (deflated as NSData).decompressed(using: .zlib) as Data else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try bytes.write(to: account.appending(path: "Managed Catalog.mcat"))
        return library
    }

    /// `Managed Catalog.mcat`, 32768 bytes, raw DEFLATE, in base64.
    private static let catalog: [String] = [
        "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",
        "TKxM4kstjwqMr3bw==",
    ]
}
#endif
