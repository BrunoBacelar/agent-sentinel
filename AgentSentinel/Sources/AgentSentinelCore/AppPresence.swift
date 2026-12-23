import Foundation
import Darwin

/// Lets the hook bridge know whether the app is open, and reopen it when it is not.
/// Hooks keep firing after the app closes; without this the Mac silently loses protection.
public struct AppPresence: Sendable {
    public static let relaunchInterval: TimeInterval = 60
    private let directory: URL
    private let bootSession: String
    private let processName: String
    private var quitURL: URL { directory.appendingPathComponent("quit-by-user") }
    private var attemptURL: URL { directory.appendingPathComponent("relaunch-attempt") }

    public init(directory: URL = EventInbox.directory.deletingLastPathComponent(),
                bootSession: String = BootSession.current, processName: String = "AgentSentinel") {
        self.directory = directory
        self.bootSession = bootSession
        self.processName = processName
    }

    /// Looks only at the current user's processes, so another account's copy does not count.
    public var isRunning: Bool {
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), geteuid(), nil, 0)
        guard bytes > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(bytes) / MemoryLayout<pid_t>.size + 32)
        let filled = proc_listpids(UInt32(PROC_UID_ONLY), geteuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return false }
        var buffer = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(filled) / MemoryLayout<pid_t>.size).contains { pid in
            guard pid > 0, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
            return String(cString: buffer).hasSuffix("/" + processName)
        }
    }

    /// Quitting from the app is respected until it is opened again or the Mac restarts.
    public func recordUserQuit() { try? Data(bootSession.utf8).write(to: quitURL, options: .atomic) }
    public func recordLaunch() { try? FileManager.default.removeItem(at: quitURL) }

    public var userQuit: Bool {
        guard !bootSession.isEmpty, let data = try? Data(contentsOf: quitURL) else { return false }
        return String(data: data, encoding: .utf8) == bootSession
    }

    /// Call only when the app is not running. Limits how often hooks may open it.
    public func shouldRelaunch(now: Date = Date()) -> Bool {
        guard !userQuit else { return false }
        let attributes = try? FileManager.default.attributesOfItem(atPath: attemptURL.path)
        if let last = attributes?[.modificationDate] as? Date, abs(now.timeIntervalSince(last)) < Self.relaunchInterval { return false }
        return (try? Data().write(to: attemptURL, options: .atomic)) != nil
    }
}
