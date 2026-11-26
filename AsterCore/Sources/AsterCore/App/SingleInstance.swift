import Darwin
import Foundation

/// One Album Aster at a time (M14-01). The App Store and Direct copies share a
/// bundle ID and a data container, and a copy starting while the other is in a
/// first scan would delete that half-imported source. At launch the app lists
/// the other processes with its bundle ID and asks `decide` whether to stay.
public enum SingleInstance {
    public struct Process: Sendable, Hashable, CustomStringConvertible {
        public let pid: Int32
        /// When the process started; `nil` when it cannot be read.
        public let launched: Date?

        public init(pid: Int32, launched: Date?) {
            self.pid = pid
            self.launched = launched
        }

        public var description: String { "pid \(pid) launched \(launched.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "?")" }
    }

    public enum Decision: Sendable, Equatable {
        /// Carry on launching.
        case stay
        /// Bring this process to the front and quit.
        case yield(to: Int32)
    }

    /// Launch times closer than this count as the same moment.
    static let sameMoment: TimeInterval = 0.000_001

    /// Whether `a` counts as started before `b`. Both processes reach opposite
    /// answers for the same pair, so of two copies exactly one stays: by launch
    /// time, and by process ID when the times tie or one cannot be read.
    static func startedBefore(_ a: Process, _ b: Process) -> Bool {
        if let da = a.launched, let db = b.launched, abs(da.timeIntervalSince(db)) > sameMoment { return da < db }
        return a.pid < b.pid
    }

    /// Stay unless another copy started first; then yield to the first of them.
    public static func decide(me: Process, others: [Process]) -> Decision {
        let earlier = others.filter { $0.pid != me.pid && startedBefore($0, me) }
        guard var first = earlier.first else { return .stay }
        for process in earlier.dropFirst() where startedBefore(process, first) { first = process }
        return .yield(to: first.pid)
    }

    /// When process `pid` started, from the kernel; `nil` if there is no such process.
    public static func startTime(of pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        guard time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
    }
}

/// An exclusive lock on a file beside the store, held for the life of the
/// process (M14-01). The kernel drops it when the process ends, however it ends.
public final class StoreLock: @unchecked Sendable {
    private let mutex = NSLock()
    private var descriptor: Int32

    /// Takes the lock at `path`, creating the file if needed, or returns `nil`
    /// at once if another holder has it.
    public init?(path: String) {
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        descriptor = fd
    }

    /// Tries for the lock until `waiting` has passed.
    public static func acquire(path: String, waiting: Duration, every interval: Duration = .milliseconds(25)) -> StoreLock? {
        let deadline = ContinuousClock.now + waiting
        while true {
            if let lock = StoreLock(path: path) { return lock }
            if ContinuousClock.now >= deadline { return nil }
            Thread.sleep(forTimeInterval: TimeInterval(interval.components.attoseconds) / 1e18 + TimeInterval(interval.components.seconds))
        }
    }

    public func release() {
        mutex.lock()
        defer { mutex.unlock() }
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    deinit { release() }
}
