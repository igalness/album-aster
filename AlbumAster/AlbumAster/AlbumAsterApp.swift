import AsterCore
import SwiftUI

@main
struct AlbumAsterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var appearance = Appearance()

    init() {
        Typography.registerFonts()
    }

    var body: some Scene {
        WindowGroup("Album Aster") {
            ContentView(library: delegate.library)
                .environment(appearance)
                .environment(\.accentColors, appearance.colors)
                .preferredColorScheme(.dark)
        }
        .commands {
            DebugCommands()
        }

        Window("Design Reference", id: DebugCommands.designReferenceWindow) {
            DesignReferenceView()
                .environment(\.accentColors, appearance.colors)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1100, minHeight: 700)
        }
    }
}

/// The Debug menu: design reference sheet.
struct DebugCommands: Commands {
    static let designReferenceWindow = "design-reference"
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Debug") {
            Button("Design Reference") { openWindow(id: Self.designReferenceWindow) }
                .keyboardShortcut("d", modifiers: [.command, .option])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var library = Library()

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Debug: the M3-04 Apple Photos measurement. Asks for access, measures, prints, quits.
            if CommandLine.arguments.contains("-measurePhotos") {
                Task.detached {
                    let access = await PhotoKitLibrary.requestAccess()
                    FileHandle.standardError.write(Data("Album Aster: Photos access \(access)\n".utf8))
                    if access == .full || access == .limited {
                        FileHandle.standardError.write(Data("Album Aster: measurement\n\(PhotoKitMeasurement.run())\nAlbum Aster: measurement done\n".utf8))
                    }
                    exit(0)
                }
                return
            }
            // Debug: scan Apple Photos at launch (pass one, then pass two).
            if CommandLine.arguments.contains("-scanApplePhotos") { library.scanApplePhotos() }
            // Debug: show an error state without causing it, e.g. -simulate photos-denied.
            if let index = CommandLine.arguments.firstIndex(of: "-simulate"), index + 1 < CommandLine.arguments.count {
                library.simulate(CommandLine.arguments[index + 1])
            }
            // Debug: rescan the remembered library at launch, to check the bookmark needs no dialog.
            if CommandLine.arguments.contains("-rescanLightroom") { library.scanLightroom() }
            guard ScreenRenderer.isRequested else { return }
            ScreenRenderer.run(accent: Appearance().colors) { [library] in
                await ScreenRenderer.reviewScreens(library: library)
            }
        }
    }

    /// A library opened with the app (Finder's Open With, or `open -a`).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if let url = urls.first { library.open(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
