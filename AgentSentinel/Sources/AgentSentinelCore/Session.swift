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

    public init(agent: String, sessionID: String, state: SessionState, project: String = "", timestamp: Date = Date(), leaseSeconds: TimeInterval = 900) {
        self.id = UUID()
        self.agent = String(agent.prefix(80))
        self.sessionID = String(sessionID.prefix(200))
        self.state = state
        self.project = String(project.prefix(160))
        self.timestamp = timestamp
        self.leaseSeconds = min(max(leaseSeconds, 30), 3600)
    }

    public var key: String { "\(agent):\(sessionID)" }
    public func isValid(at now: Date) -> Bool {
        !agent.isEmpty && agent.count <= 80 && !sessionID.isEmpty && sessionID.count <= 200 && project.count <= 160 && timestamp <= now.addingTimeInterval(30) && timestamp > now.addingTimeInterval(-86_400) && leaseSeconds.isFinite && (30...3600).contains(leaseSeconds)
    }
}

public struct AgentSession: Identifiable, Sendable {
    public var id: String
    public var agent: String
    public var project: String
    public var state: SessionState
    public var startedAt: Date
    public var updatedAt: Date
    public var leaseExpiresAt: Date
    public var waitingSince: Date?

    public func isStale(at now: Date) -> Bool { state == .working && leaseExpiresAt <= now }
}

public struct SessionRegistry: Sendable {
    public private(set) var sessions: [String: AgentSession] = [:]

    public init() {}

    @discardableResult public mutating func apply(_ event: AgentEvent, now: Date = Date()) -> Bool {
        guard event.isValid(at: now) else { return false }
        let existing = sessions[event.key]
        guard existing == nil || event.timestamp > existing!.updatedAt else { return false }
        let waitingSince = event.state == .waiting ? (existing?.state == .waiting ? existing?.waitingSince : event.timestamp) : nil
        let newRun = event.state == .working && existing?.state != .working && existing?.state != .waiting
        sessions[event.key] = AgentSession(
            id: event.key, agent: event.agent, project: event.project,
            state: event.state, startedAt: newRun ? event.timestamp : (existing?.startedAt ?? event.timestamp),
            updatedAt: event.timestamp, leaseExpiresAt: event.timestamp.addingTimeInterval(event.leaseSeconds),
            waitingSince: waitingSince
        )
        return true
    }

    public mutating func prune(at now: Date) {
        sessions = sessions.filter { now.timeIntervalSince($0.value.updatedAt) < 86_400 }
        if sessions.count > 200 {
            let retained = sessions.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(200)
            sessions = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0) })
        }
    }
}
