import AsterCore
import SwiftUI

@main
struct AlbumAsterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var appearance = Appearance(defaults: LaunchEnvironment.defaults)

    init() {
        #if DEBUG
        // M23-01: a read-only count on the app's own store, before anything opens it.
        AppDelegate.countPhoneLensesIfAsked()
        // M28-00: the same for My gear and "Smaller items": numbers only.
        AppDelegate.countGearIfAsked()
        // M32-00: apertures, lenses and the Lightroom catalog's keys: numbers only.
        ApertureCensus.runIfAsked()
        #endif
        // M14-01: before anything opens the store.
        SingleInstanceGuard.enforce()
        Typography.registerFonts()
    }

    private var mainWindow: some Scene {
        WindowGroup("Album Aster") {
            MainView(opening: delegate.opening)
                .environment(appearance)
                .environment(\.accentColors, appearance.colors)
                .preferredColorScheme(.dark)
        }
        .defaultSize(ContentView.defaultSize)
        .commands {
            ViewCommands()
            UpdateCommands()
        }
    }

    #if DEBUG
    var body: some Scene {
        mainWindow.commands { DebugCommands() }

        Window("Design Reference", id: DebugCommands.designReferenceWindow) {
            DesignReferenceView()
                .environment(\.accentColors, appearance.colors)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1100, minHeight: 700)
        }
    }
    #else
    var body: some Scene { mainWindow }
    #endif
}

/// Album Aster › Check for Updates…, under About (M23-03), in the Direct build only:
/// it opens the website in the user's browser. The App Store build has no such item.
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if let page = Distribution.current.updatesPage {
                Button("Check for Updates…") { NSWorkspace.shared.open(page) }
            }
        }
    }
}

/// Where the app keeps its settings. Runs launched with `-isolated` (the UI tests and
/// every check and script) use a throwaway defaults suite, emptied at launch, together
/// with a throwaway store, never what the user has scanned. M33-00b: in every build, so
/// the Release and Direct builds' own checks never open the real store either; the
/// Debug-only launch options stay Debug only.
enum LaunchEnvironment {
    static let isolatedSuite = "com.igalness.albumaster.isolated"

    static let isolated = CommandLine.arguments.contains("-isolated")
    /// With `-isolated`: keep the throwaway store and settings of the run before,
    /// to check what survives a relaunch (M14-06).
    static let keepsIsolated = isolated && CommandLine.arguments.contains("-keepIsolated")

    static let domain = isolated ? isolatedSuite : (Bundle.main.bundleIdentifier ?? "com.igalness.albumaster")

    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard isolated, let suite = UserDefaults(suiteName: isolatedSuite) else { return .standard }
        if !keepsIsolated { suite.removePersistentDomain(forName: isolatedSuite) }
        return suite
    }()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var opening = LibraryOpening()
    @MainActor var library: Library? { opening.library }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // M19-01: one window and no tabs, so no "Show Tab Bar", "Show All Tabs" or other tab items.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // M16-03: whatever a share image left in the app's temporary folder.
        ShareImage.cleanUp()
        #if DEBUG
        MainActor.assumeIsolated { runDebugLaunchOptions() }
        #endif
    }

    /// A library opened with the app (Finder's Open With, or `open -a`).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if let url = urls.first { library?.open(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        ShareImage.cleanUp()
    }
}
