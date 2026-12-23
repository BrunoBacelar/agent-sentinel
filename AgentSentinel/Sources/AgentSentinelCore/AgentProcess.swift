import Foundation
import Darwin

public enum AgentProcess {
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env"]

    /// The process that ran the hook, skipping the shell or short-lived launcher that most agents use:
    /// taking its exit for the end of the agent would drop protection at once.
    public static func current() -> Int32? {
        var pid = getppid()
        for _ in 0..<5 {
            guard pid > 1, let info = information(pid) else { return nil }
            if !shells.contains(info.name), info.age >= 5 { return pid }
            pid = info.parent
        }
        return nil
    }

    public static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno != ESRCH }

    private static func information(_ pid: Int32) -> (name: String, parent: Int32, age: TimeInterval)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let name = withUnsafeBytes(of: info.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let short = withUnsafeBytes(of: info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (name.isEmpty ? short : name, Int32(bitPattern: info.pbi_ppid), Date().timeIntervalSince1970 - TimeInterval(info.pbi_start_tvsec))
    }
}
