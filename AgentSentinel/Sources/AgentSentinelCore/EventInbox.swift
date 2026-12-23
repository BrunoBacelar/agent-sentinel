import Foundation
import OSLog

public enum EventInbox {
    public static var directory: URL {
        if let override = ProcessInfo.processInfo.environment["AGENT_SENTINEL_EVENT_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentSentinel/Events", isDirectory: true)
    }

    public static func prepare(at directory: URL = directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    public static func write(_ event: AgentEvent, to directory: URL = directory) throws {
        try prepare(at: directory)
        let data = try JSONEncoder().encode(event)
        let url = directory.appendingPathComponent("\(event.id.uuidString).json")
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The longest lease an event can carry. Anything older cannot describe current work.
    static let expiry = AgentEvent.longestLease
    static let batch = 500
    static let discardBatch = 5000

    /// Only this application's bounded local inbox is scanned; agent transcripts are never read.
    /// Newest events come first, so a backlog can never hide what the agents are doing now.
    public static func drain(from directory: URL = directory, now: Date = Date()) throws -> [AgentEvent] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var fresh: [(url: URL, modified: Date, size: Int)] = []
        var expired: [URL] = []
        for url in urls where url.pathExtension == "json" {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let modified = values.contentModificationDate ?? now
            if now.timeIntervalSince(modified) > expiry { expired.append(url) }
            else { fresh.append((url, modified, values.fileSize ?? Int.max)) }
        }
        var events: [AgentEvent] = []
        for item in fresh.sorted(by: { $0.modified > $1.modified }).prefix(batch) {
            if item.size <= 65_536, let data = try? Data(contentsOf: item.url),
               let event = try? JSONDecoder().decode(AgentEvent.self, from: data) {
                events.append(event)
            }
            remove(item.url)
        }
        expired.prefix(discardBatch).forEach(remove)
        return events.sorted { $0.timestamp < $1.timestamp }
    }

    private static func remove(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) }
        catch { Logger(subsystem: "local.agentsentinel.app", category: "EventInbox").error("Unable to remove processed inbox file: \(String(describing: error), privacy: .private)") }
    }
}
