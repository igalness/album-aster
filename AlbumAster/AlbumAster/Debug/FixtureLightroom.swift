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
        "mdSWSx4UmV798=",
    ]
}
#endif
