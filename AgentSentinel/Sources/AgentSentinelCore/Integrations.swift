import Foundation
import Darwin

public enum AgentKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex, claude, cursor
    public var id: String { rawValue }
    public var title: String { switch self { case .codex: return "Codex"; case .claude: return "Claude Code"; case .cursor: return "Cursor" } }
    public var relativeConfig: String { switch self { case .codex: return ".codex/hooks.json"; case .claude: return ".claude/settings.json"; case .cursor: return ".cursor/hooks.json" } }
    public var events: [String] {
        switch self {
        case .codex: return ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "Interrupt", "SessionEnd"]
        // Claude Code has no "Interrupt" event and warns about unknown ones; PostToolUseFailure reports interruptions.
        case .claude: return ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd"]
        case .cursor: return ["beforeSubmitPrompt", "beforeShellExecution", "afterShellExecution", "beforeMCPExecution", "afterMCPExecution", "stop", "sessionEnd"]
        }
    }
}

public struct DetectedAgent: Identifiable, Sendable {
    public var id: AgentKind
    public var installed: Bool
    /// Every event of this version is hooked and none from another version is left.
    public var configured: Bool
    /// There is something to remove, even if incomplete.
    public var hasHooks: Bool
}

public enum IntegrationError: LocalizedError {
    case unsafeFile, malformed, changed, locked, missingCLI
    public var errorDescription: String? { "Integration configuration: \(self)" }
}

public struct IntegrationManager: Sendable {
    public let home: URL
    public let cli: URL
    private let marker = "--origin agent-sentinel-v1"
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, cli: URL) { self.home = home.resolvingSymlinksInPath(); self.cli = cli }
    public func configURL(_ agent: AgentKind) -> URL { home.appendingPathComponent(agent.relativeConfig) }

    public func detect() -> [DetectedAgent] {
        AgentKind.allCases.map { agent in
            let commands: [String]
            let app: String
            switch agent {
            case .claude: commands = [".local/bin/claude", ".npm-global/bin/claude"]; app = "Claude.app"
            case .codex: commands = [".local/bin/codex", ".npm-global/bin/codex"]; app = "Codex.app"
            case .cursor: commands = [".local/bin/cursor"]; app = "Cursor.app"
            }
            let global = ["/opt/homebrew/bin/\(agent == .claude ? "claude" : agent.rawValue)", "/usr/local/bin/\(agent == .claude ? "claude" : agent.rawValue)"]
            let installed = commands.contains { FileManager.default.isExecutableFile(atPath: home.appendingPathComponent($0).path) }
                || global.contains { FileManager.default.isExecutableFile(atPath: $0) }
                || FileManager.default.fileExists(atPath: "/Applications/\(app)")
                || FileManager.default.fileExists(atPath: home.appendingPathComponent("Applications/\(app)").path)
            let hooked = hookedEvents(agent)
            return DetectedAgent(id: agent, installed: installed, configured: hooked == Set(agent.events), hasHooks: !hooked.isEmpty)
        }
    }

    /// Events whose hooks in the agent's own configuration were written by this app.
    private func hookedEvents(_ agent: AgentKind) -> Set<String> {
        guard let data = try? Data(contentsOf: configURL(agent)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = object["hooks"] as? [String: Any] else { return [] }
        return Set(hooks.filter { _, groups in
            (groups as? [[String: Any]] ?? []).contains { group in
                ([group] + (group["hooks"] as? [[String: Any]] ?? [])).contains { ($0["command"] as? String ?? "").contains(marker) }
            }
        }.keys)
    }
    public func configure(_ agent: AgentKind) throws { try change(agent, install: true) }
    public func remove(_ agent: AgentKind) throws { try change(agent, install: false) }

    private func change(_ agent: AgentKind, install: Bool) throws {
        if install && !FileManager.default.isExecutableFile(atPath: cli.path) { throw IntegrationError.missingCLI }
        let url = configURL(agent), fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard parent.resolvingSymlinksInPath().standardizedFileURL == parent.standardizedFileURL else { throw IntegrationError.unsafeFile }
        let fd = open(parent.appendingPathComponent(".agent-sentinel.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw IntegrationError.locked }
        defer { flock(fd, LOCK_UN); close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw IntegrationError.locked }
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
                  (attrs[.size] as? Int ?? .max) <= 4_194_304 else { throw IntegrationError.unsafeFile }
        }
        let original = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        if !install && original == nil { return }
        var object: [String: Any] = [:]
        if let original {
            guard let parsed = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw IntegrationError.malformed }
            object = parsed
        }
        guard object["hooks"] == nil || object["hooks"] is [String: Any] else { throw IntegrationError.malformed }
        var hooks = object["hooks"] as? [String: Any] ?? [:]
        for key in Array(hooks.keys) {
            guard let groups = hooks[key] as? [[String: Any]] else { throw IntegrationError.malformed }
            var retained: [[String: Any]] = []
            for var group in groups {
                if agent == .cursor {
                    if !(group["command"] as? String ?? "").contains(marker) { retained.append(group) }
                } else {
                    guard let children = group["hooks"] as? [[String: Any]] else { throw IntegrationError.malformed }
                    let keep = children.filter { !(($0["command"] as? String ?? "").contains(marker)) }
                    if !keep.isEmpty { group["hooks"] = keep; retained.append(group) }
                }
            }
            if retained.isEmpty { hooks.removeValue(forKey: key) } else { hooks[key] = retained }
        }
        if install {
            for event in agent.events {
                let command = "\(shellQuote(cli.path)) hook --agent \(shellQuote(agent.title)) --event \(shellQuote(event)) \(marker)"
                var groups = hooks[event] as? [[String: Any]] ?? []
                if agent == .cursor { groups.append(["command": command]) }
                else { groups.append(["hooks": [["type": "command", "command": command, "timeout": 2]]]) }
                hooks[event] = groups
            }
            if agent == .cursor, object["version"] == nil { object["version"] = 1 }
        }
        object["hooks"] = hooks
        let updated = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if let original, let a = try? JSONSerialization.jsonObject(with: original) as? NSDictionary,
           let b = try? JSONSerialization.jsonObject(with: updated) as? NSDictionary, a == b { return }
        guard (try? Data(contentsOf: url)) == original else { throw IntegrationError.changed }
        if let original {
            let backups = home.appendingPathComponent("Library/Application Support/AgentSentinel/Backups", isDirectory: true)
            try fm.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let backup = backups.appendingPathComponent("\(agent.rawValue)-\(UUID().uuidString).json")
            try original.write(to: backup, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try updated.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
