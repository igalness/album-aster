#if DEBUG
// Debug builds only.
import SwiftUI

/// The Debug menu: design reference sheet. Debug builds only.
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
#endif
