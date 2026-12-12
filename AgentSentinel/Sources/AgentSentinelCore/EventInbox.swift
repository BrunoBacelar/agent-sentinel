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

    /// Only this application's bounded local inbox is scanned; agent transcripts are never read.
    public static func drain(from directory: URL = directory) throws -> [AgentEvent] {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        var events: [AgentEvent] = []
        for url in urls.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(250) {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]) else { continue }
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            if (values.fileSize ?? Int.max) <= 65_536,
               let data = try? Data(contentsOf: url), let event = try? JSONDecoder().decode(AgentEvent.self, from: data) {
                events.append(event)
            }
            do { try FileManager.default.removeItem(at: url) }
            catch { Logger(subsystem: "local.agentsentinel.app", category: "EventInbox").error("Unable to remove processed inbox file: \(String(describing: error), privacy: .private)") }
        }
        return events.sorted { $0.timestamp < $1.timestamp }
    }
}
