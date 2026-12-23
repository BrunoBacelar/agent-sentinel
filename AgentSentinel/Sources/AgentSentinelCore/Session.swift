import Foundation

public enum SessionState: String, Codable, Sendable, CaseIterable {
    case working, waiting, completed, interrupted, failed
}

public struct AgentEvent: Codable, Sendable {
    public var id: UUID
    public var agent: String
    public var sessionID: String
    public var state: SessionState
    public var project: String
    public var timestamp: Date
    public var leaseSeconds: TimeInterval
    /// The agent's own process, when the hook can tell. Its exit ends the session at once.
    public var pid: Int32?
    /// Parallel subagents share the session: a tool that ends must not shorten the wait for another.
    public var startedTool: String?
    public var finishedTool: String?
    /// The subagent that sent the event; empty for the main conversation.
    public var actor: String?

    /// Long builds and tests emit nothing between their first and last event.
    public static let longestLease: TimeInterval = 5400
    /// Between tools there is only thinking and writing; an interrupted turn may leave no other sign.
    public static let turnLease: TimeInterval = 1800

    public init(agent: String, sessionID: String, state: SessionState, project: String = "", timestamp: Date = Date(), leaseSeconds: TimeInterval = 900, pid: Int32? = nil, startedTool: String? = nil, finishedTool: String? = nil, actor: String? = nil) {
        self.id = UUID()
        self.agent = String(agent.prefix(80))
        self.sessionID = String(sessionID.prefix(200))
        self.state = state
        self.project = String(project.prefix(160))
        self.timestamp = timestamp
        self.leaseSeconds = min(max(leaseSeconds, 30), Self.longestLease)
        self.pid = pid
        self.startedTool = startedTool.map { String($0.prefix(200)) }
        self.finishedTool = finishedTool.map { String($0.prefix(200)) }
        self.actor = actor.map { String($0.prefix(200)) }
    }

    public var key: String { "\(agent):\(sessionID)" }
    public func isValid(at now: Date) -> Bool {
        !agent.isEmpty && agent.count <= 80 && !sessionID.isEmpty && sessionID.count <= 200 && project.count <= 160 && timestamp <= now.addingTimeInterval(30) && timestamp > now.addingTimeInterval(-86_400) && leaseSeconds.isFinite && (30...Self.longestLease).contains(leaseSeconds)
    }
}

public struct AgentSession: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var agent: String
    public var project: String
    public var state: SessionState
    public var startedAt: Date
    public var updatedAt: Date
    public var leaseExpiresAt: Date
    public var waitingSince: Date?
    public var pid: Int32?
    /// Tools still running and the moment each one stops counting.
    public var openTools: [String: Date]?

    public var isActive: Bool { state == .working || state == .waiting }
    public func isStale(at now: Date) -> Bool { state == .working && leaseExpiresAt <= now }
}

public struct SessionRegistry: Sendable {
    public private(set) var sessions: [String: AgentSession] = [:]

    public init() {}

    private struct Snapshot: Codable { let bootSession: String; let sessions: [AgentSession] }
    /// Events are deleted once read, so an app that reopens during a long build needs its own memory.
    public init(restoring data: Data, bootSession: String, now: Date = Date()) {
        guard !bootSession.isEmpty, let saved = try? JSONDecoder().decode(Snapshot.self, from: data), saved.bootSession == bootSession else { return }
        for session in saved.sessions.prefix(200) where session.updatedAt <= now && now.timeIntervalSince(session.updatedAt) < 86_400 {
            sessions[session.id] = session
        }
    }
    public func snapshot(bootSession: String) throws -> Data {
        try JSONEncoder().encode(Snapshot(bootSession: bootSession, sessions: Array(sessions.values)))
    }

    @discardableResult public mutating func apply(_ event: AgentEvent, now: Date = Date()) -> Bool {
        guard event.isValid(at: now) else { return false }
        let existing = sessions[event.key]
        let lease = event.timestamp.addingTimeInterval(event.leaseSeconds)
        let actor = (event.actor ?? "") + "/"
        let started = event.startedTool.map { actor + $0 }, finished = event.finishedTool.map { actor + $0 }
        if let existing, event.timestamp <= existing.updatedAt {
            // Two tools that start together can arrive in the opposite order; only the wait for the late one counts.
            if let tool = started, existing.isActive, existing.updatedAt.timeIntervalSince(event.timestamp) < 2 {
                sessions[event.key]?.openTools = (existing.openTools ?? [:]).merging([tool: lease]) { $1 }
                sessions[event.key]?.leaseExpiresAt = max(existing.leaseExpiresAt, lease)
            }
            return false
        }
        var openTools = (existing?.openTools ?? [:]).filter { $0.key != finished && $0.value > event.timestamp }
        if let tool = started, openTools.count < 200 { openTools[tool] = lease }
        var state = event.state
        // Interrupting one tool, or asking permission for it, does not stop the ones running beside it.
        if state == .interrupted && finished != nil && !openTools.isEmpty { state = .working }
        // Only other agents count: a tool the user refused sends no final event and would look open.
        // The notification that repeats a subagent's request does not say who asked, so it changes nothing.
        if state == .waiting && existing?.state != .waiting && openTools.keys.contains(where: { !$0.hasPrefix(actor) }) { state = .working }
        if state != .working && state != .waiting { openTools = [:] }
        let waitingSince = state == .waiting ? (existing?.state == .waiting ? existing?.waitingSince : event.timestamp) : nil
        let newRun = state == .working && existing?.isActive != true
        sessions[event.key] = AgentSession(
            id: event.key, agent: event.agent, project: event.project,
            state: state, startedAt: newRun ? event.timestamp : (existing?.startedAt ?? event.timestamp),
            updatedAt: event.timestamp, leaseExpiresAt: max(lease, openTools.values.max() ?? lease),
            waitingSince: waitingSince, pid: event.pid, openTools: openTools.isEmpty ? nil : openTools
        )
        return true
    }

    /// An agent that was closed or crashed sends no final event.
    public mutating func releaseExited(at now: Date, isAlive: (Int32) -> Bool = AgentProcess.isAlive) {
        for (key, session) in sessions where session.isActive {
            guard let pid = session.pid, !isAlive(pid) else { continue }
            sessions[key]?.state = .interrupted
            sessions[key]?.updatedAt = max(session.updatedAt, now)
            sessions[key]?.waitingSince = nil
            sessions[key]?.openTools = nil
        }
    }

    public mutating func prune(at now: Date) {
        sessions = sessions.filter { now.timeIntervalSince($0.value.updatedAt) < 86_400 }
        if sessions.count > 200 {
            let retained = sessions.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(200)
            sessions = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0) })
        }
    }
}
