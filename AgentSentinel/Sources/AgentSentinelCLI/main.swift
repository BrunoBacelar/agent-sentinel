import Foundation
import Darwin
import AgentSentinelCore

enum CLIError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

struct Options {
    var values: [String: String] = [:]
    var command: [String] = []
    init(_ arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            if token == "--" { command = Array(arguments.dropFirst(index + 1)); return }
            guard token.hasPrefix("--"), index + 1 < arguments.count else { throw CLIError.invalid("Expected --option value, or -- command") }
            values[String(token.dropFirst(2))] = arguments[index + 1]
            index += 2
        }
    }
}

func emit(agent: String, session: String, state: SessionState, project: String, lease: TimeInterval = 900, pid: Int32? = nil, startedTool: String? = nil, finishedTool: String? = nil, actor: String? = nil) throws {
    try EventInbox.write(AgentEvent(agent: agent, sessionID: session, state: state, project: project, leaseSeconds: lease, pid: pid, startedTool: startedTool, finishedTool: finishedTool, actor: actor))
}

/// A closed app cannot protect anything. Work signals reopen it unless the user quit it.
/// Returns false when the event has no reader, so it is not left to pile up in the inbox.
func ensureAppIsOpen() -> Bool {
    let presence = AppPresence()
    if presence.isRunning { return true }
    if presence.userQuit { return false }
    let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let app, app.pathExtension == "app" else { return true }
    try? EventInbox.prepare()
    if presence.shouldRelaunch() {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-g", app.path]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try? launcher.run()
    }
    return true
}

func hasPendingWork(_ payload: [String: Any]) -> Bool {
    if !((payload["background_tasks"] as? [Any] ?? []).isEmpty) { return true }
    return (payload["session_crons"] as? [[String: Any]] ?? []).contains {
        WakeupSchedule.isDue($0["schedule"] as? String ?? "", within: AgentEvent.longestLease)
    }
}

func hook(_ options: Options) throws {
    // Prompts and edited files arrive inside the payload; dropping a large one would lose a work signal.
    let limit = 64 * 1024 * 1024
    let data = FileHandle.standardInput.readData(ofLength: limit + 1)
    guard data.count <= limit, let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CLIError.invalid("Invalid hook payload") }
    let name = options.values["agent"] ?? "Agent"
    let event = options.values["event"] ?? payload["hook_event_name"] as? String ?? ""
    guard let session = payload["session_id"] as? String ?? payload["conversation_id"] as? String, !session.isEmpty else { throw CLIError.invalid("Hook requires a session identifier") }
    let state: SessionState
    var lease = AgentEvent.turnLease
    switch event {
    case "PostToolUseFailure" where payload["is_interrupt"] as? Bool == true: state = .interrupted
    case "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "beforeSubmitPrompt", "beforeShellExecution", "afterShellExecution", "beforeMCPExecution", "afterMCPExecution": state = .working
    case "PermissionRequest": state = .waiting
    // The turn ended, but its background work (builds, tests, subagents, scheduled wakeups) is still due.
    case "Stop" where hasPendingWork(payload), "Interrupt" where hasPendingWork(payload): state = .working; lease = AgentEvent.longestLease
    case "Stop", "stop", "SessionEnd", "sessionEnd": state = .completed
    case "Interrupt": state = .interrupted
    case "StopFailure": state = .failed
    case "Notification":
        // idle_prompt arrives a minute after the work ended and would switch protection back on.
        guard payload["notification_type"] as? String == "permission_prompt" else { return }
        state = .waiting
    default: return
    }
    let project = (payload["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
    guard ProcessInfo.processInfo.environment["AGENT_SENTINEL_EVENT_DIR"] != nil || state != .working || ensureAppIsOpen() else { return }
    // A tool can stay silent for as long as a build or a test suite takes.
    if ["PreToolUse", "beforeShellExecution", "beforeMCPExecution"].contains(event) { lease = AgentEvent.longestLease }
    // A subagent reports its own tools, so the call that waits for it is not one more.
    let delegates = ["Agent", "Task"].contains(payload["tool_name"] as? String ?? "")
    let pid = AgentProcess.current()
    try emit(agent: name, session: session, state: state, project: project, lease: pid == nil ? 900 : lease, pid: pid,
             startedTool: event == "PreToolUse" && !delegates ? payload["tool_use_id"] as? String : nil,
             finishedTool: event.hasPrefix("PostToolUse") ? payload["tool_use_id"] as? String : nil,
             actor: payload["agent_id"] as? String)
}

func run(_ options: Options) throws -> Int32 {
    guard let executable = options.command.first else { throw CLIError.invalid("run requires -- command [arguments]") }
    let session = UUID().uuidString
    _ = ensureAppIsOpen()
    let agent = options.values["agent"] ?? "Command"
    let reason = options.values["reason"] ?? URL(fileURLWithPath: executable).lastPathComponent
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    child.arguments = options.command
    child.standardInput = FileHandle.standardInput
    child.standardOutput = FileHandle.standardOutput
    child.standardError = FileHandle.standardError
    try emit(agent: agent, session: session, state: .working, project: reason, lease: 90)
    do { try child.run() } catch {
        try? emit(agent: agent, session: session, state: .failed, project: reason)
        throw error
    }
    // Signal handlers stay async-signal-safe; forwarding happens on a dispatch queue.
    var sources: [DispatchSourceSignal] = []
    for number in [SIGINT, SIGTERM, SIGHUP] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { if child.isRunning { kill(child.processIdentifier, number) } }
        source.resume()
        sources.append(source)
    }
    let heartbeatQueue = DispatchQueue(label: "app.agentsentinel.cli-heartbeat")
    let heartbeat = DispatchSource.makeTimerSource(queue: heartbeatQueue)
    heartbeat.schedule(deadline: .now() + 15, repeating: 15)
    heartbeat.setEventHandler { _ = ensureAppIsOpen(); try? emit(agent: agent, session: session, state: .working, project: reason, lease: 90) }
    heartbeat.resume()
    child.waitUntilExit()
    heartbeat.cancel()
    heartbeatQueue.sync {} // Finish an in-flight heartbeat before emitting the terminal event.
    sources.forEach { $0.cancel() }
    let interrupted = child.terminationReason == .uncaughtSignal
    try emit(agent: agent, session: session, state: interrupted ? .interrupted : (child.terminationStatus == 0 ? .completed : .failed), project: reason)
    return interrupted ? 128 + child.terminationStatus : child.terminationStatus
}

let help = """
Agent Sentinel · local event bridge

agent-sentinel run --agent Codex --reason "Build" -- command [arguments]
agent-sentinel event --agent Codex --session ID --state working
agent-sentinel hook --agent "Claude Code" < hook-event.json
agent-sentinel doctor
agent-sentinel agents --action list
agent-sentinel agents --action setup
agent-sentinel agents --action remove --agent claude

States: working, waiting, completed, interrupted, failed.
Open Agent Sentinel.app to receive events and manage idle-sleep protection.
Hook-only work signals expire when the agent exits, or after 90 minutes inside a tool and 30 minutes between tools.
The run wrapper renews its signal while the child process runs.
Closed-lid mode requires authorization of the bundled system service.
Hotspot fallback requires network selection and Wi-Fi permissions in the app.
"""

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard let verb = arguments.first else { print(help); exit(0) }
    let options = try Options(Array(arguments.dropFirst()))
    switch verb {
    case "run": exit(try run(options))
    case "event":
        guard let agent = options.values["agent"], let session = options.values["session"], let raw = options.values["state"], let state = SessionState(rawValue: raw) else { throw CLIError.invalid("event requires --agent, --session and valid --state") }
        if state == .working { _ = ensureAppIsOpen() }
        try emit(agent: agent, session: session, state: state, project: options.values["reason"] ?? "")
    case "hook": try hook(options)
    case "agents":
        guard let cli = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw CLIError.invalid("Unable to resolve the installed executable") }
        let home = options.values["home"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
        let manager = IntegrationManager(home: home, cli: cli)
        let action = options.values["action"] ?? "list"
        if action == "setup" {
            for agent in manager.detect() where agent.installed { try manager.configure(agent.id) }
        } else if action == "remove", let raw = options.values["agent"], let agent = AgentKind(rawValue: raw) { try manager.remove(agent) }
        else if action != "list" { throw CLIError.invalid("agents --action list|setup|remove [--agent codex|claude|cursor]") }
        for agent in manager.detect() { print("\(agent.id.title): installed=\(agent.installed) configured=\(agent.configured)") }
    case "doctor":
        try EventInbox.prepare()
        print("Event inbox: \(EventInbox.directory.path)\nWritable: \(FileManager.default.isWritableFile(atPath: EventInbox.directory.path))\nClosed-lid service: bundled; check system authorization in app\nHotspot switching: opt-in; configure in app")
    case "help", "--help", "-h": print(help)
    default: throw CLIError.invalid("Unknown command: \(verb)")
    }
} catch {
    FileHandle.standardError.write(Data("agent-sentinel: \(error.localizedDescription)\n".utf8))
    exit(1)
}
