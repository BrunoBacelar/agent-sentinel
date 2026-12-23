import Foundation
import ServiceManagement
import Security
import OSLog
import AgentSentinelCore

@MainActor final class LidService: ObservableObject {
    @Published private(set) var state = LidState.off
    @Published private(set) var lastError: String?
    private var status = SMAppService.Status.notRegistered
    private var answer: LidState?
    private var connection: NSXPCConnection?
    private var lastSend = -Double.infinity
    private var lastConfirmed = -Double.infinity
    private var lastStatusRead = -Double.infinity
    private var lastDesired = false
    private var replacing = false
    private var replacement: Task<Void, Never>?
    /// When macOS allowed the service, until it answers or is registered again.
    private var allowedAt: Double?
    private let logger = Logger(subsystem: "local.agentsentinel.app", category: "Lid")
    private static let helperKey = "registeredHelperRequirement"

    var service: SMAppService { .daemon(plistName: HelperIdentity.plist) }
    var available: Bool { status == .enabled }
    var statusKey: String { "lid." + state.rawValue }
    /// Answers that let the panel say the lid can be closed.
    private var confirmed: Bool { answer == .holding || answer == .external }
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var l: Localizer { Localizer(language: AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "system") ?? .system) }

    // MARK: Registration

    func register() {
        guard Bundle.main.isInstalled else { lastError = l.text("lid.installApplications"); return }
        do { try service.register(); rememberHelper(); lastError = nil }
        catch {
            logger.error("Registration failed: \(error.localizedDescription, privacy: .public)")
            if service.status == .requiresApproval { rememberHelper() } else { lastError = l.text("lid.failure") }
        }
        refreshStatus()
    }
    /// Leaves the helper of this version registered, whatever an update or a failed replacement left behind.
    func ensureHelper() {
        refreshStatus()
        switch status {
        case .enabled: replaceHelper()
        case .requiresApproval: break
        default: register()
        }
    }
    func approve() { SMAppService.openSystemSettingsLoginItems() }
    func unregister() {
        release()
        replacement?.cancel()
        Task {
            // A replacement under way would register the service again after the user removed it.
            await replacement?.value
            do {
                if service.status != .notRegistered { try await service.unregister() }
                disconnect(); lastError = nil
            }
            catch { lastError = l.text("lid.failure") }
            refreshStatus()
        }
    }
    private func rememberHelper() { UserDefaults.standard.set(try? helperRequirement(), forKey: Self.helperKey) }
    private func helperRequirement() throws -> String {
        let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/AgentSentinelHelper")
        var code: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecStaticCodeCreateWithPath(helperURL as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { throw CocoaError(.fileReadNoPermission) }
        return text as String
    }
    /// After an update the previous helper is still running and only accepts the previous app.
    /// Registering again replaces it; macOS may ask for approval once more.
    func replaceHelper(onlyIfOutdated: Bool = true) {
        refreshStatus()
        guard Bundle.main.isInstalled, !replacing, status == .enabled, let current = try? helperRequirement(),
              !onlyIfOutdated || UserDefaults.standard.string(forKey: Self.helperKey) != current else { return }
        replacing = true
        updateState()
        replacement = Task {
            do {
                try await service.unregister()
                disconnect()
                // launchd needs a moment to forget the old job before accepting the new one.
                for attempt in 1...5 {
                    try await Task.sleep(for: .seconds(1))
                    do { try service.register(); break }
                    catch { if attempt == 5 && service.status != .requiresApproval { throw error } }
                }
                UserDefaults.standard.set(current, forKey: Self.helperKey)
                lastError = nil
                logger.notice("Helper replaced; status=\(self.service.status.rawValue, privacy: .public)")
            } catch {
                logger.error("Helper replacement failed: \(error.localizedDescription, privacy: .public)")
                lastError = l.text("lid.failure")
            }
            replacing = false
            // The new helper gets its own time to answer.
            if allowedAt != nil { allowedAt = uptime }
            refreshStatus()
        }
    }

    // MARK: State

    /// Each read asks two system daemons, so it is not repeated on every tick.
    private func refreshStatus() {
        lastStatusRead = uptime
        let value = service.status
        if value != status {
            status = value
            allowedAt = value == .enabled ? uptime : nil
            if value != .enabled { answer = nil }
        }
        updateState()
    }
    private func updateState() {
        let next: LidState
        if replacing { next = .updating }
        else {
            switch status {
            case .enabled: next = answer ?? .ready
            case .requiresApproval: next = .approval
            default: next = .off
            }
        }
        if next != state {
            logger.notice("state=\(next.rawValue, privacy: .public)")
            state = next
        }
    }
    private func receive(_ value: LidState?) {
        answer = value
        if value != .error { allowedAt = nil }
        if value != .error, lastError != nil { lastError = nil }
        updateState()
    }

    // MARK: Helper connection

    private func disconnect() {
        let old = connection
        connection = nil; answer = nil; lastSend = -.infinity; lastDesired = false
        old?.invalidate()
    }
    private func proxy() throws -> LidHelperProtocol {
        if connection == nil {
            let new = NSXPCConnection(machServiceName: HelperIdentity.service, options: .privileged)
            new.setCodeSigningRequirement(try helperRequirement())
            new.remoteObjectInterface = NSXPCInterface(with: LidHelperProtocol.self)
            // Only the current connection may reset the state; a replaced one reports late.
            let identity = ObjectIdentifier(new)
            new.invalidationHandler = { [weak self] in Task { @MainActor in self?.lost(identity, reconnect: true) } }
            new.interruptionHandler = { [weak self] in Task { @MainActor in self?.lost(identity, reconnect: false) } }
            new.resume(); connection = new
        }
        guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ [weak self] error in
            Task { @MainActor in
                self?.logger.error("Helper unreachable: \(error.localizedDescription, privacy: .public)")
                self?.receive(.error)
            }
        }) as? LidHelperProtocol else { throw CocoaError(.xpcConnectionInvalid) }
        return proxy
    }
    private func lost(_ identity: ObjectIdentifier, reconnect: Bool) {
        guard let connection, ObjectIdentifier(connection) == identity else { return }
        if reconnect { self.connection = nil }
        if confirmed { answer = nil }
        lastSend = -.infinity
        updateState()
    }
    func synchronize(enabled: Bool, floor: Int) {
        if uptime - lastStatusRead >= (status == .enabled ? 30 : 3) { refreshStatus() }
        guard available, !replacing else { return }
        // After refusing a service, macOS can keep its old job, which never starts even once the user allows it.
        // Registering again creates a new one and keeps the permission; once is enough.
        if let allowedAt, uptime - allowedAt > 15 {
            self.allowedAt = nil
            logger.error("Helper did not start; registering it again")
            replaceHelper(onlyIfOutdated: false)
            return
        }
        // Without an answer the helper has already let the 45 s lease expire.
        if confirmed && uptime - lastConfirmed > 45 {
            logger.error("Helper stopped answering")
            disconnect(); updateState()
        }
        // Renew well within the 45 s lease, and insist quickly while protection is not confirmed.
        let interval: TimeInterval = enabled && answer != .holding ? 3 : 15
        guard enabled != lastDesired || uptime - lastSend >= interval else { return }
        lastSend = uptime; lastDesired = enabled
        do {
            try proxy().renewHold(enabled, batteryFloor: floor) { [weak self] error in
                Task { @MainActor in
                    guard let self, self.lastDesired == enabled else { return }
                    switch error {
                    case nil: self.lastConfirmed = self.uptime; self.receive(enabled ? .holding : nil)
                    case "hold_limit": self.receive(.limit)
                    case "safety_limit": self.receive(.safety)
                    case "other_tool": self.lastConfirmed = self.uptime; self.receive(.external)
                    default: self.receive(.error)
                    }
                }
            }
        } catch { receive(.error) }
    }
    func confirmContinuation() {
        do {
            try proxy().confirmContinuation { [weak self] succeeded in
                Task { @MainActor in self?.lastSend = -.infinity; self?.receive(succeeded ? nil : .error) }
            }
        } catch { receive(.error) }
    }
    /// The lease does not advance while the Mac sleeps; renew it without dropping a healthy connection.
    func didWake() { lastSend = -.infinity; lastStatusRead = -.infinity }
    func release() { synchronize(enabled: false, floor: 20) }
}
