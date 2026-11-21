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

    /// Added after the version in Settings › About.
    var aboutSuffix: String? {
        switch self {
        case .appStore: nil
        case .direct: "Direct download"
        }
    }
}
