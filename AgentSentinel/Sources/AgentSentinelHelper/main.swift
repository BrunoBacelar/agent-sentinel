import Foundation
import OSLog
import Security
import IOKit.ps
import Darwin
import AgentSentinelCore

enum HelperFailure: Error { case command, ownership, journal, signature }

final class SleepSetting {
    private lazy var controller = ClosedLidController(
        journal: URL(fileURLWithPath: "/Library/Application Support/AgentSentinel/sleep-owner.json"),
        readDisabled: { [unowned self] in try self.disabled() },
        writeDisabled: { [unowned self] value in _ = try self.pmset(["-a", "disablesleep", value ? "1" : "0"]) }
    )
    var holding: Bool { controller.holding }

    private func pmset(_ arguments: [String]) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(8)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { process.terminate(); Thread.sleep(forTimeInterval: 0.1); if process.isRunning { kill(process.processIdentifier, SIGKILL) }; throw HelperFailure.command }
        guard process.terminationStatus == 0 else { throw HelperFailure.command }
        return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
    private func disabled() throws -> Bool {
        let value = try pmset(["-g"])
        for line in value.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            if parts.first == "SleepDisabled", let last = parts.last { return last == "1" }
        }
        throw HelperFailure.command
    }
    func recover() throws { try controller.recover() }
    func set(_ enabled: Bool) throws { try controller.setEnabled(enabled) }

}

func battery() -> (Int?, Bool) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
    for source in sources {
        if let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
           let current = d[kIOPSCurrentCapacityKey] as? Int, let maximum = d[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
            return (Int(Double(current) / Double(maximum) * 100), d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
    }
    return (nil, false)
}

func designatedRequirement(at url: URL) throws -> String {
    var code: SecStaticCode?, requirement: SecRequirement?, text: CFString?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
          SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { throw HelperFailure.signature }
    return text as String
}

final class HelperService: NSObject, NSXPCListenerDelegate {
    let queue = DispatchQueue(label: "app.agentsentinel.helper-policy")
    let setting = SleepSetting()
    var leases: [UUID: HoldLease] = [:]
    var timer: DispatchSourceTimer?
    let clientRequirement: String
    let logger = Logger(subsystem: "local.agentsentinel.app", category: "Helper")
    var recoveryPending = true
    var budget = ContinuousHoldBudget()
    var restoredBudgetPending = false
    let budgetURL = URL(fileURLWithPath: "/Library/Application Support/AgentSentinel/hold-budget.json")
    struct BudgetRecord: Codable { let startedUptime: TimeInterval; let bootEpoch: TimeInterval }
    func persistBudget(startedUptime: TimeInterval) throws {
        let parent = budgetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try FileManager.default.attributesOfItem(atPath: parent.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              parent.standardizedFileURL == parent.resolvingSymlinksInPath().standardizedFileURL else { throw HelperFailure.journal }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let record = BudgetRecord(startedUptime: startedUptime, bootEpoch: Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime)
        try JSONEncoder().encode(record).write(to: budgetURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: budgetURL.path)
    }
    func restoreBudget() {
        guard FileManager.default.fileExists(atPath: budgetURL.path) else { return }
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: budgetURL.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
                  (attrs[.size] as? Int ?? .max) < 4096 else { throw HelperFailure.journal }
            let record = try JSONDecoder().decode(BudgetRecord.self, from: Data(contentsOf: budgetURL))
            let uptime = ProcessInfo.processInfo.systemUptime
            let bootEpoch = Date().timeIntervalSince1970 - uptime
            guard record.startedUptime.isFinite, record.bootEpoch.isFinite,
                  abs(bootEpoch - record.bootEpoch) < 5, record.startedUptime <= uptime else { throw HelperFailure.journal }
            budget = ContinuousHoldBudget(startedAt: record.startedUptime)
            restoredBudgetPending = true
        } catch {
            budget = ContinuousHoldBudget(requiresConfirmation: true)
            logger.error("Hold budget requires confirmation after restart or clock change")
        }
    }
    init(requirement: String) throws {
        clientRequirement = requirement
        super.init()
        restoreBudget()
        do { try setting.recover(); recoveryPending = false }
        catch { logger.fault("Recovery pending; protection unavailable until recovery succeeds: \(String(describing: error), privacy: .private)") }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.applyAndLog() }
        timer.resume(); self.timer = timer
    }
    func applyAndLog() {
        do { try apply() }
        catch { logger.error("Sleep policy failed: \(String(describing: error), privacy: .private)") }
    }
    func apply() throws {
        if recoveryPending { try setting.recover(); recoveryPending = false }
        let uptime = ProcessInfo.processInfo.systemUptime
        leases = leases.filter { ($0.value.expiresAt ?? 0) > uptime }
        let (percent, onBattery) = battery()
        let shouldHold = leases.values.contains { $0.shouldHold(uptime: uptime, battery: percent, onBattery: onBattery, critical: ProcessInfo.processInfo.thermalState == .critical) }
        // Wait for the reconnecting app before treating an empty lease set as the end of the prior hold.
        if !shouldHold && restoredBudgetPending { try setting.set(false); return }
        if shouldHold { restoredBudgetPending = false }
        if shouldHold && budget.startedAt == nil && !budget.requiresConfirmation { try persistBudget(startedUptime: uptime) }
        let allowed = budget.allows(requested: shouldHold, uptime: uptime)
        try setting.set(allowed)
        if !shouldHold && !budget.requiresConfirmation && FileManager.default.fileExists(atPath: budgetURL.path) {
            try FileManager.default.removeItem(at: budgetURL)
        }
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier != 0 else { return false }
        // Foundation validates every message against the exact enclosing application's designated requirement.
        connection.setCodeSigningRequirement(clientRequirement)
        let endpoint = HelperEndpoint(service: self)
        connection.exportedInterface = NSXPCInterface(with: LidHelperProtocol.self)
        connection.exportedObject = endpoint
        connection.invalidationHandler = { [weak self] in
            self?.queue.async { [weak self] in self?.leases.removeValue(forKey: endpoint.id); self?.applyAndLog() }
        }
        connection.interruptionHandler = connection.invalidationHandler
        connection.resume()
        return true
    }
}

final class HelperEndpoint: NSObject, LidHelperProtocol {
    let id = UUID()
    unowned let service: HelperService
    init(service: HelperService) { self.service = service }
    func renewHold(_ enabled: Bool, batteryFloor: Int, reply: @escaping (String?) -> Void) {
        service.queue.async { [self] in
            var lease = service.leases[id] ?? HoldLease()
            lease.renew(enabled: enabled, minimumBattery: batteryFloor, uptime: ProcessInfo.processInfo.systemUptime)
            service.leases[id] = lease
            do { try service.apply(); reply(service.budget.requiresConfirmation ? "hold_limit" : (enabled && !service.setting.holding ? "safety_limit" : nil)) } catch { service.logger.error("Renewal failed: \(String(describing: error), privacy: .private)"); reply("service_failure") }
        }
    }
    func confirmContinuation(reply: @escaping (Bool) -> Void) {
        service.queue.async { [self] in
            do {
                let uptime = ProcessInfo.processInfo.systemUptime
                try service.persistBudget(startedUptime: uptime)
                service.budget.confirm(uptime: uptime)
                try service.apply(); reply(true)
            }
            catch { service.logger.error("Continuation failed: \(String(describing: error), privacy: .private)"); reply(false) }
        }
    }
    func status(reply: @escaping (String) -> Void) { service.queue.async { [self] in reply(service.budget.requiresConfirmation ? "limit" : (service.setting.holding ? "holding" : "idle")) } }
}

if CommandLine.arguments.contains("--self-test") {
    var lease = HoldLease()
    lease.renew(enabled: true, minimumBattery: 20, uptime: 100)
    guard lease.shouldHold(uptime: 144, battery: 60, onBattery: true, critical: false),
          !lease.shouldHold(uptime: 145, battery: 60, onBattery: true, critical: false),
          !lease.shouldHold(uptime: 101, battery: 20, onBattery: true, critical: false) else { exit(1) }
    print("Helper lease self-test passed; no system changes")
    exit(0)
}
guard geteuid() == 0 else { fputs("AgentSentinelHelper must be started by its authorized system service.\n", stderr); exit(1) }
do {
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app" else { throw HelperFailure.signature }
    let service = try HelperService(requirement: designatedRequirement(at: app))
    let listener = NSXPCListener(machServiceName: HelperIdentity.service)
    listener.delegate = service
    var signals: [DispatchSourceSignal] = []
    for number in [SIGTERM, SIGINT] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: service.queue)
        source.setEventHandler {
            do { try service.setting.recover(); exit(0) }
            catch { service.logger.fault("Shutdown recovery failed; journal preserved: \(String(describing: error), privacy: .private)"); exit(1) }
        }
        source.resume(); signals.append(source)
    }
    listener.resume()
    withExtendedLifetime((service, signals)) { RunLoop.main.run() }
} catch { fputs("AgentSentinelHelper: initialization failed: \(error)\n", stderr); exit(1) }
