// aster-scan <path to .lrlibrary> [--lens "<lens name>"]
//
// Scans a Lightroom library into a throwaway in-memory store and prints raw
// statistics as JSON. Read-only: the catalog is copied to a temporary folder
// and only the copy is opened.

import AsterCore
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("aster-scan: \(message)\n".utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var lens: String?
if let flag = arguments.firstIndex(of: "--lens") {
    guard flag + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: aster-scan <path to .lrlibrary> [--lens \"<lens name>\"]\n".utf8))
        exit(2)
    }
    lens = arguments[flag + 1]
    arguments.removeSubrange(flag...flag + 1)
}
guard arguments.count == 1, let path = arguments.first, !path.hasPrefix("-") else {
    FileHandle.standardError.write(Data("usage: aster-scan <path to .lrlibrary> [--lens \"<lens name>\"]\n".utf8))
    exit(2)
}

let library = URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
let workingDirectory = FileManager.default.temporaryDirectory
    .appending(path: "aster-scan-\(UUID().uuidString)", directoryHint: .isDirectory)

do {
    try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: workingDirectory) }
    let report = try ScanReport.scan(library: library, workingDirectory: workingDirectory, lens: lens)
    FileHandle.standardOutput.write(try report.jsonData())
    FileHandle.standardOutput.write(Data("\n".utf8))
} catch LightroomError.noAccountFolder {
    fail("no Lightroom catalog found in \(library.path). Expected <account id>/Managed Catalog.mcat inside the library.")
} catch LightroomError.notACatalog {
    fail("\(library.path) does not contain a Lightroom catalog this tool can read.")
} catch LightroomError.unsupportedSchemaVersion(let version) {
    fail("catalog schema version \(version) is not supported (known: \(LightroomLibrary.supportedSchemaVersions.sorted().joined(separator: ", "))). Nothing was imported.")
} catch LightroomError.catalogChangedDuringCopy {
    fail("the catalog kept changing while it was being copied. Quit Lightroom or wait for it to finish syncing, then try again.")
} catch {
    fail("\(error)")
}
