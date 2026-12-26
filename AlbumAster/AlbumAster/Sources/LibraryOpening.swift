import AppKit
import AsterCore
import SwiftUI

/// M40-03: the library, or why its store could not be opened. The app used to crash at every
/// launch then, with no way out.
@MainActor @Observable
final class LibraryOpening {
    enum Problem: Equatable {
        /// The store's file is damaged: a new one can take its place.
        case damaged
        /// It could not be reached or written: no free space, or no permission.
        case unreachable
    }

    private(set) var library: Library?
    private(set) var problem: Problem?

    init() { open() }

    func open() {
        do {
            library = try Library()
            problem = nil
        } catch {
            problem = StoreFile.isDamaged(error) ? .damaged : .unreachable
            FileHandle.standardError.write(Data("Album Aster: the store could not be opened: \(error)\n".utf8))
        }
    }

    /// Puts the damaged file aside, deleting nothing, and opens a new, empty store.
    func startAgain() {
        do {
            try StoreFile.setAside(path: Library.storePath)
            open()
        } catch {
            problem = .unreachable
            FileHandle.standardError.write(Data("Album Aster: the damaged store could not be set aside: \(error)\n".utf8))
        }
    }
}

/// The window: the app, or the message that its store could not be opened.
struct MainView: View {
    let opening: LibraryOpening

    var body: some View {
        if let library = opening.library {
            ContentView(library: library)
        } else {
            StoreProblemView(problem: opening.problem ?? .unreachable, startAgain: opening.startAgain, tryAgain: opening.open)
        }
    }
}

struct StoreProblemView: View {
    let problem: LibraryOpening.Problem
    let startAgain: () -> Void
    let tryAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(problem == .damaged ? "Scan data is damaged" : "Cannot open scan data").displayText(56)
                .accessibilityIdentifier("storeProblem.title")
            Text(problem == .damaged
                 ? "Album Aster cannot read the file that keeps your scan results. Your photos and libraries are not affected. Start again to scan your sources once more; the damaged file is kept beside the new one."
                 : "Album Aster cannot open the file that keeps your scan results. Your photos and libraries are not affected. Check there is free space on this Mac, then try again.")
                .font(Typography.body(16)).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("storeProblem.message")
            HStack(spacing: 12) {
                if problem == .damaged {
                    TileButton("Start again", style: .accent, action: startAgain)
                } else {
                    TileButton("Try again", style: .accent, action: tryAgain)
                }
                TileButton("Quit", style: .outline) { NSApp.terminate(nil) }
            }
            .frame(width: 320)
        }
        .frame(maxWidth: 620, alignment: .leading)
        .frame(minWidth: ContentView.minimumSize.width, maxWidth: .infinity, minHeight: ContentView.minimumSize.height, maxHeight: .infinity)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }
}
