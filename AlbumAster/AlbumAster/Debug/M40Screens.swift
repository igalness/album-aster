#if DEBUG
// Debug builds only.
import AppKit
import SwiftUI

/// M40 (1.6.1): what the window shows when the store cannot be opened, and a source being removed
/// while another one scans. `-renderScreens m40`, at the minimum window and at 1280 × 820.
extension ScreenRenderer {
    static func m40Screens() -> [Screen] {
        let removing = throwawayLibrary("m40-removing", sample: true)
        for state in ["folder-long-name", "folder-removing", "lightroom-scanning"] { removing.simulate(state) }
        let accent = AccentColors(rgb: AccentChoice.default.rgb)
        return [("minimum-window", ContentView.minimumSize), ("1280x820", ContentView.defaultSize)].flatMap { folder, size in
            [
                Screen(name: "\(folder)/1-damaged", size: size, view: AnyView(StoreProblemView(problem: .damaged, startAgain: {}, tryAgain: {})), accent: accent),
                Screen(name: "\(folder)/2-unreachable", size: size, view: AnyView(StoreProblemView(problem: .unreachable, startAgain: {}, tryAgain: {})), accent: accent),
                Screen(name: "\(folder)/3-removing", size: size, view: AnyView(SourcesView(library: removing, scrolls: false)), accent: accent),
            ]
        }
    }
}
#endif
