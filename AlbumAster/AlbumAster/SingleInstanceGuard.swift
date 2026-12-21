import AppKit
import AsterCore

/// M14-01: one Album Aster at a time, in both builds. Runs at the very start
/// of launch, before the store is opened and before incomplete imports are
/// cleared. A second copy brings the first to the front and quits, without
/// an alert. Behind the check, the copy that stays holds a lock beside the
/// store for its whole life, so the store is never open in two processes
/// even if two copies start too close together for the check to see.
/// Runs with `-isolated` use their own store and are exempt, except the single-instance check.
enum SingleInstanceGuard {
    /// Held until the process ends.
    nonisolated(unsafe) private static var lock: StoreLock?

    /// How long a copy waits for the lock before giving way: long enough for a
    /// copy that started first to take it from one that started at the same moment.
    static let lockWait = Duration.seconds(3)

    static var bundleIdentifier: String { Bundle.main.bundleIdentifier ?? "com.igalness.albumaster" }

    /// The folder the store lives in; the lock file sits beside it.
    static var storeFolder: URL {
        // M33-00b: the single-instance check runs isolated, with its lock in a folder of its own.
        checksIsolated ? FileManager.default.temporaryDirectory.appending(path: "single-instance-check", directoryHint: .isDirectory)
            : URL.applicationSupportDirectory.appending(path: "Album Aster", directoryHint: .isDirectory)
    }

    /// M33-00b: `scripts/test-single-instance.sh` starts isolated copies with `-singleInstanceCheck`:
    /// they keep to one copy as the app does, without the real store.
    static let checksIsolated = LaunchEnvironment.isolated && CommandLine.arguments.contains("-singleInstanceCheck")

    static func enforce() {
        guard !LaunchEnvironment.isolated || checksIsolated else { return }
        if case .yield(let pid) = decision() { giveWay(to: pid) }
        try? FileManager.default.createDirectory(at: storeFolder, withIntermediateDirectories: true)
        let path = storeFolder.appending(path: "library.sqlite.lock").path
        guard let held = StoreLock.acquire(path: path, waiting: lockWait) else {
            // Another copy holds the store: it stays.
            giveWay(to: others().first?.pid)
        }
        // The check again now the lock is ours: a copy that started first but
        // was not listed yet may be waiting for it.
        if case .yield(let pid) = decision() {
            held.release()
            giveWay(to: pid)
        }
        lock = held
    }

    private static func me() -> SingleInstance.Process {
        let pid = ProcessInfo.processInfo.processIdentifier
        return SingleInstance.Process(pid: pid, launched: SingleInstance.startTime(of: pid) ?? NSRunningApplication.current.launchDate)
    }

    private static func others() -> [SingleInstance.Process] {
        let mine = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != mine && !$0.isTerminated }
            .map { SingleInstance.Process(pid: $0.processIdentifier,
                                          launched: SingleInstance.startTime(of: $0.processIdentifier) ?? $0.launchDate) }
    }

    private static func decision() -> SingleInstance.Decision {
        SingleInstance.decide(me: me(), others: others())
    }

    /// Brings the copy that stays to the front and quits this one.
    private static func giveWay(to pid: Int32?) -> Never {
        if let pid, let other = NSRunningApplication(processIdentifier: pid) {
            other.unhide()
            // A copy still launching is not active, so macOS ignores its request to
            // activate another app. Opening the running copy through Launch
            // Services, as the Finder would, brings it to the front.
            if let url = other.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.addsToRecentItems = false
                let done = DispatchSemaphore(value: 0)
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in done.signal() }
                _ = done.wait(timeout: .now() + 3)
            }
            other.activate(options: [.activateAllWindows])
        }
        FileHandle.standardError.write(Data("Album Aster: already running\(pid.map { " as process \($0)" } ?? ""); quitting\n".utf8))
        exit(0)
    }
}
