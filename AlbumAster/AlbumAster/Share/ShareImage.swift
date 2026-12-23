import AppKit
import AsterCore
import SwiftUI
import UniformTypeIdentifiers

/// One share image, made when the sheet opens (M16-03): the card drawn once
/// as a 2400 × 1800 PNG. The preview shows exactly these pixels, and Copy,
/// Share and Drag all hand out the same data. Nothing is sent anywhere by the
/// app; sharing goes through macOS.
///
/// Share and Drag need a file. It is written only inside the app's own
/// container (its temporary folder), in "Share image", and that folder is
/// emptied when the next image is made, at launch and at quit. No save
/// dialog and no new entitlement.
@MainActor
struct ShareImage: Identifiable {
    let id = UUID()
    let png: Data
    let image: NSImage
    /// "Album Aster - Photos by Camera.png"
    let fileName: String
    /// The PNG in the app's temporary folder, for Share and Drag; `nil` if it could not be written.
    let fileURL: URL?

    /// Draws the card of the statistic showing, or of the lens whose page shows (M37-04), and
    /// writes the file Share and Drag hand out.
    static func make(model: StatisticsModel, accent: AccentColors) -> ShareImage? {
        let drawn: (png: Data?, name: String)?
        if model.lensPage != nil {
            drawn = model.lensCard().map { (LensCardView(card: $0).png(accent: accent), $0.fileName) }
        } else {
            drawn = ShareCardView(model: model, accent: accent).map { ($0.png(accent: accent), "Album Aster - Photos by \($0.card.headline).png") }
        }
        guard let png = drawn?.png, let name = drawn?.name, let image = NSImage(data: png) else { return nil }
        return ShareImage(png: png, image: image, fileName: name, fileURL: writeFile(png, named: name))
    }

    /// Copy: the PNG on the clipboard, ready to paste into a post or a chat.
    static func copy(_ png: Data, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
    }

    func copy(to pasteboard: NSPasteboard = .general) { Self.copy(png, to: pasteboard) }

    /// What a drag out of the preview carries: the file, which the Finder copies and a
    /// browser uploads; the PNG data itself if the file could not be written.
    func dragItem() -> NSItemProvider {
        if let fileURL, let provider = NSItemProvider(contentsOf: fileURL) {
            provider.suggestedName = fileName
            return provider
        }
        let provider = NSItemProvider(item: png as NSData, typeIdentifier: UTType.png.identifier)
        provider.suggestedName = fileName
        return provider
    }

    // MARK: the file, inside the app's container

    /// `tmp/Share image` in the app's container.
    nonisolated static var folder: URL {
        FileManager.default.temporaryDirectory.appending(path: "Share image", directoryHint: .isDirectory)
    }

    /// Replaces whatever an earlier image left with this one.
    private static func writeFile(_ png: Data, named name: String) -> URL? {
        cleanUp()
        let url = folder.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: url)
            return url
        } catch {
            FileHandle.standardError.write(Data("Album Aster: share image not written: \(error)\n".utf8))
            return nil
        }
    }

    /// Deletes every file a share image left. Not when the sheet closes: a share
    /// (AirDrop, Mail) can still be reading the file then.
    nonisolated static func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}
