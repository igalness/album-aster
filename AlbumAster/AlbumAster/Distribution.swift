import Foundation

/// How this copy of Album Aster reaches people (M13-02). The rest of the app asks
/// `Distribution.current` and never checks the compilation condition itself.
///
/// The `Direct` build configuration sets `DISTRIBUTION_DIRECT`; Debug and Release
/// are the App Store build. Both are sandboxed with the same entitlements.
enum Distribution: Equatable, Sendable {
    /// Mac App Store and TestFlight.
    case appStore
    /// The Developer ID build on albumaster.com.
    case direct

    #if DISTRIBUTION_DIRECT
    static let current = Distribution.direct
    #else
    static let current = Distribution.appStore
    #endif

    /// The website: its home page states the current version.
    static let website = URL(string: "https://albumaster.com/")!

    /// M23-03: the page Check for Updates… opens, in the Direct build only: the one thing
    /// the two builds offer differently. The App Store updates its own apps, so the App
    /// Store build has neither the menu item nor the link in Settings › About. The app
    /// opens the page in the user's browser and makes no connection of its own.
    var updatesPage: URL? {
        switch self {
        case .appStore: nil
        case .direct: Self.website
        }
    }

    /// Added after the version in Settings › About.
    var aboutSuffix: String? {
        switch self {
        case .appStore: nil
        case .direct: "Direct download"
        }
    }
}
