/// M40-05: Resume pressed while a paused pass is still finishing its last batch. The pass cannot
/// start twice, so the wish is kept and the pass starts again when the old one has ended.
public struct PassRestart: Sendable {
    private var wanted = false

    public init() {}

    /// Resume, while the pass that was paused is still ending.
    public mutating func resumed() { wanted = true }

    /// Paused again, or reset: nothing starts by itself.
    public mutating func paused() { wanted = false }

    /// The pass ended: whether to start it again.
    public mutating func ended() -> Bool {
        defer { wanted = false }
        return wanted
    }
}
