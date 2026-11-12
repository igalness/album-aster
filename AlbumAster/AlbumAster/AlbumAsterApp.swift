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
            ContentView()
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
    func applicationDidFinishLaunching(_ notification: Notification) {
        if ScreenRenderer.isRequested {
            MainActor.assumeIsolated {
                ScreenRenderer.run(accent: Appearance().colors) {
                    [.init(name: "design-reference", size: CGSize(width: 1280, height: 1560), view: AnyView(DesignReferenceSheet()))]
                }
            }
        }
    }
}
