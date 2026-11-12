/// The count axis of a bar chart: it ends at the next sensible step above the
/// largest bar (654 → 750), with three to five equal steps of 1, 2, 2.5 or 5
/// times a power of ten.
public struct ValueAxis: Sendable, Hashable {
    public let upper: Int
    public let step: Int

    public init(maximum: Int) {
        guard maximum > 3 else {
            upper = max(1, maximum)
            step = 1
            return
        }
        var best: (upper: Int, step: Int)?
        var power = 1
        while power <= maximum {
            for multiple in [10, 20, 25, 50] where multiple * power % 10 == 0 {
                let step = multiple * power / 10
                let intervals = (maximum + step - 1) / step
                guard (3...5).contains(intervals) else { continue }
                let candidate = (intervals * step, step)
                // Lowest top wins; on a tie, the larger step (fewer ticks).
                if best == nil || candidate.0 < best!.upper || (candidate.0 == best!.upper && candidate.1 > best!.step) {
                    best = candidate
                }
            }
            power *= 10
        }
        let chosen = best ?? (maximum, maximum)
        upper = chosen.upper
        step = chosen.step
    }

    public var ticks: [Int] { Array(stride(from: 0, through: upper, by: step)) }
}
