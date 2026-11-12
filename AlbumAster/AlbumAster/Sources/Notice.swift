import AppKit
import Foundation

/// A message on the sources screen: what happened, in plain words, and what
/// the user can do about it. These are the error messages the spec requires.
struct Notice: Identifiable, Equatable {
    enum Action: Equatable {
        case scanAgain(sourceId: String)
        case resume(sourceId: String)
        case openPhotosSettings
    }

    let id: String
    let title: String
    let message: String
    var action: Action?

    var actionTitle: String? {
        switch action {
        case .scanAgain: "Scan again"
        case .resume: "Resume scan"
        case .openPhotosSettings: "Open System Settings"
        case nil: nil
        }
    }

    static func unknownLightroomFormat(_ version: String) -> Notice {
        Notice(
            id: "lightroom-format", title: "Unknown Lightroom format",
            message: "This library uses catalog format \(version), which this version of Album Aster cannot read yet. Nothing was imported, and the numbers from your last scan are unchanged."
        )
    }

    static func couldNotRead(_ name: String, sourceId: String, isFolder: Bool) -> Notice {
        Notice(
            id: "read-\(sourceId)", title: isFolder ? "Folder could not be read" : "Library could not be opened",
            message: isFolder
                ? "Album Aster could not read \(name). Check the folder is still there and its disk is connected, then scan again."
                : "Album Aster could not copy or open the \(name) library. Check there is free space on this Mac and that the library has not moved, then scan again. Nothing was changed.",
            action: .scanAgain(sourceId: sourceId)
        )
    }

    static func lightroomBusy(sourceId: String) -> Notice {
        Notice(
            id: "lightroom-busy", title: "Lightroom is busy",
            message: "Lightroom kept changing the library while Album Aster was copying it. Quit Lightroom or wait for it to finish syncing, then scan again.",
            action: .scanAgain(sourceId: sourceId)
        )
    }

    static let photosDenied = Notice(
        id: "photos-access", title: "No access to Photos",
        message: "Album Aster needs your permission to read the photo library. Turn it on in System Settings › Privacy & Security › Photos, then scan again.",
        action: .openPhotosSettings
    )

    static let photosLimited = Notice(
        id: "photos-access", title: "Limited access to Photos",
        message: "You let Album Aster see only the photos you selected, so the Apple Photos numbers cover those photos only. To include every photo, choose Full Access in System Settings › Privacy & Security › Photos.",
        action: .openPhotosSettings
    )

    static func interrupted(_ name: String, sourceId: String) -> Notice {
        Notice(
            id: "interrupted-\(sourceId)", title: "Scan interrupted",
            message: "The last scan of \(name) stopped before it finished, probably because Album Aster quit. The numbers from the scan before are unchanged.",
            action: .resume(sourceId: sourceId)
        )
    }

    static let photosSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!
}
