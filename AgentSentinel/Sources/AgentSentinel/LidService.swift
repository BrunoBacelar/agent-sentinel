import Foundation
import ServiceManagement
import Security
import AgentSentinelCore

@MainActor final class LidService: ObservableObject {
    @Published private(set) var statusKey = "lid.disabled"
    @Published private(set) var lastError: String?
    private var connection: NSXPCConnection?
    private var lastSend = -Double.infinity
    private var lastDesired = false
    var service: SMAppService { .daemon(plistName: HelperIdentity.plist) }
    var available: Bool { service.status == .enabled }

    private var l: Localizer { Localizer(language: AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "system") ?? .system) }
    func register() {
        guard Bundle.main.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().path == "/Applications" else {
            lastError = l.text("lid.installApplications"); statusKey = "lid.error"; return
        }
        do { try service.register(); updateStatus() } catch { lastError = l.text("lid.failure"); statusKey = "lid.error" }
    }
    func approve() { SMAppService.openSystemSettingsLoginItems() }
    func unregister() {
        release()
        Task {
            do { try await service.unregister(); connection?.invalidate(); connection = nil; updateStatus() }
            catch { lastError = l.text("lid.failure"); statusKey = "lid.error" }
        }
    }
    func updateStatus() {
        switch service.status {
        case .enabled: if lastError != nil { statusKey = "lid.error" } else if statusKey != "lid.holding" { statusKey = "lid.ready" }
        case .requiresApproval: statusKey = "lid.approval"
        default: statusKey = "lid.disabled"
        }
    }
    private func proxy() throws -> LidHelperProtocol {
        if connection == nil {
            let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/AgentSentinelHelper")
            var code: SecStaticCode?, requirement: SecRequirement?, text: CFString?
            guard SecStaticCodeCreateWithPath(helperURL as CFURL, [], &code) == errSecSuccess, let code,
                  SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
                  SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { throw CocoaError(.fileReadNoPermission) }
            let c = NSXPCConnection(machServiceName: HelperIdentity.service, options: .privileged)
            c.setCodeSigningRequirement(text as String)
            c.remoteObjectInterface = NSXPCInterface(with: LidHelperProtocol.self)
            c.invalidationHandler = { [weak self] in Task { @MainActor in self?.connection = nil; self?.lastDesired = false; self?.lastSend = -.infinity } }
            c.resume(); connection = c
        }
        guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ [weak self] error in
            Task { @MainActor in self?.lastError = self?.l.text("lid.failure"); self?.statusKey = "lid.error" }
        }) as? LidHelperProtocol else { throw CocoaError(.xpcConnectionInvalid) }
        return proxy
    }
    func synchronize(enabled: Bool, floor: Int) {
        updateStatus()
        guard available else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard enabled != lastDesired || uptime - lastSend >= 15 else { return }
        lastSend = uptime; lastDesired = enabled
        do {
            try proxy().renewHold(enabled, batteryFloor: floor) { [weak self] error in
                Task { @MainActor in
                    self?.lastError = error.map { self?.l.text($0 == "hold_limit" ? "lid.limitBody" : "lid.failure") ?? "" }
                    self?.statusKey = error == "hold_limit" ? "lid.limit" : (error == nil ? (enabled ? "lid.holding" : "lid.ready") : "lid.error")
                }
            }
        } catch { lastError = l.text("lid.failure"); statusKey = "lid.error" }
    }
    func confirmContinuation() {
        do { try proxy().confirmContinuation { [weak self] succeeded in
            Task { @MainActor in
                self?.lastError = succeeded ? nil : self?.l.text("lid.failure")
                self?.statusKey = succeeded ? "lid.ready" : "lid.error"
                self?.lastSend = -.infinity
            }
        } } catch { lastError = l.text("lid.failure"); statusKey = "lid.error" }
    }
    func didWake() {
        connection?.invalidate(); connection = nil
        lastSend = -.infinity; lastDesired = false
        updateStatus()
    }
    func release() { synchronize(enabled: false, floor: 20) }
}
