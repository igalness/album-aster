#if DEBUG
import AppKit
import SwiftUI

/// M30-00a: an isolated run (the UI tests, `check-clicks-and-keys.sh`, every `-isolated` check)
/// starts with its window at the top left of the visible screen at the default size, whatever
/// frame an earlier run saved, and saves no frame of its own for the next run to start from.
///
/// SwiftUI keeps the window's frame under an "NSWindow Frame …" key in the app's standard
/// defaults, outside the isolated suite, so one run's size and place used to carry into the
/// next. Here the window's autosave name is cleared (nothing is saved, and nothing saved is
/// read again) and its frame is set to the known one. The top left keeps it clear of the
/// screen's top right corner, where notification banners sit. Window state restoration is left
/// as it was: whatever frame it brings back, this one is set after it. Each way of turning it
/// off for isolated runs lost the window: marking the window not restorable, or the scene's
/// `.restorationBehavior(.disabled)`, saved state with no window in it, which macOS shares
/// with every copy of the app, so the next launch of any copy opened none; and
/// `ApplePersistenceIgnoreState` with `-isolated` opened none either (M30-00a).
struct IsolatedWindowFrame: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Where an isolated run's window starts: the default size, its top left at the top left
    /// of the main screen's visible frame (below the menu bar, right of a Dock on the left).
    static func knownFrame(on screen: NSScreen?) -> NSRect? {
        guard let visible = (screen ?? NSScreen.screens.first)?.visibleFrame else { return nil }
        let size = ContentView.defaultSize
        return NSRect(x: visible.minX, y: visible.maxY - size.height, width: size.width, height: size.height)
    }

    private final class Probe: NSView {
        private var placed = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !placed else { return }
            placed = true
            Self.place(window)
            // SwiftUI may apply what it restores after the view is in the window: place it again
            // once the current pass is over.
            DispatchQueue.main.async { [weak window] in
                if let window { Self.place(window) }
            }
        }

        private static func place(_ window: NSWindow) {
            window.setFrameAutosaveName("")
            if let frame = IsolatedWindowFrame.knownFrame(on: NSScreen.screens.first) {
                window.setFrame(frame, display: true)
            }
        }
    }
}

extension View {
    /// In an isolated run, the window starts from the known frame (M30-00a); otherwise nothing.
    @ViewBuilder func isolatedWindowFrame() -> some View {
        if LaunchEnvironment.isolated {
            background(IsolatedWindowFrame().frame(width: 0, height: 0))
        } else {
            self
        }
    }
}
#endif
