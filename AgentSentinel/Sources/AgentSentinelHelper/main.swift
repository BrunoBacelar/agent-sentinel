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
        readDisabled: { [unowned self] in self.disabled() },
        writeDisabled: { [unowned self] value in try self.write(value) }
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
    /// The kernel flag is what is in force. pmset omits the line on Macs that never used this setting.
    private func disabled() -> Bool { SystemPower.sleepDisabled }
    /// pmset returns before powerd hands the value to the kernel.
    private func write(_ value: Bool) throws {
        _ = try pmset(["-a", "disablesleep", value ? "1" : "0"])
        let deadline = Date().addingTimeInterval(3)
        while disabled() != value && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
    }
    func sleepNow() throws { _ = try pmset(["sleepnow"]) }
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
    let bootSession = BootSession.current
    let startedUptime = ProcessInfo.processInfo.systemUptime
    var closedLidSleep = ClosedLidSleep()
    func persistBudget(startedUptime: TimeInterval) throws {
        let parent = budgetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try FileManager.default.attributesOfItem(atPath: parent.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              parent.standardizedFileURL == parent.resolvingSymlinksInPath().standardizedFileURL else { throw HelperFailure.journal }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let record = HoldBudgetRecord(startedUptime: startedUptime, bootSession: bootSession)
        try JSONEncoder().encode(record).write(to: budgetURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: budgetURL.path)
    }
    func restoreBudget() {
        guard FileManager.default.fileExists(atPath: budgetURL.path) else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: budgetURL.path)
        if let attrs, attrs[.type] as? FileAttributeType == .typeRegular,
           (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
           (attrs[.size] as? Int ?? .max) < 4096, let data = try? Data(contentsOf: budgetURL),
           let restored = HoldBudgetRecord.restore(from: data, bootSession: bootSession, uptime: ProcessInfo.processInfo.systemUptime) {
            budget = restored
            restoredBudgetPending = true
            return
        }
        try? FileManager.default.removeItem(at: budgetURL)
        logger.notice("Discarded a hold budget from another boot")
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
        let lapsed = leases.values.contains { ($0.expiresAt ?? .infinity) <= uptime }
        leases = leases.filter { ($0.value.expiresAt ?? 0) > uptime }
        let (percent, onBattery) = battery()
        let shouldHold = leases.values.contains { $0.shouldHold(uptime: uptime, battery: percent, onBattery: onBattery, critical: ProcessInfo.processInfo.thermalState == .critical) }
        // On a Mac with a lid, an unreadable state counts as closed for the time limit, but never as a reason to force sleep.
        let closed = SystemPower.closedUnattended ?? SystemPower.hasLid
        // Wait for the reconnecting app before treating an empty lease set as the end of the prior hold.
        if !shouldHold && restoredBudgetPending && closed && uptime - startedUptime < 60 { try setting.set(false); return }
        let restoreEnded = restoredBudgetPending && !shouldHold
        restoredBudgetPending = false
        if shouldHold && closed && budget.startedAt == nil && !budget.requiresConfirmation {
            // The record only survives a helper restart. Failing to write it must not suspend the Mac.
            do { try persistBudget(startedUptime: uptime) }
            catch { logger.error("Hold budget not saved: \(String(describing: error), privacy: .private)") }
        }
        let limited = budget.requiresConfirmation
        let allowed = budget.allows(requested: shouldHold, lidClosed: closed, uptime: uptime)
        if budget.requiresConfirmation != limited { logger.notice("Closed-lid limit reached=\(self.budget.requiresConfirmation, privacy: .public)") }
        let wasHolding = setting.holding
        try setting.set(allowed)
        if setting.holding != wasHolding {
            logger.notice("holding=\(self.setting.holding, privacy: .public) requested=\(shouldHold, privacy: .public) unattended=\(closed, privacy: .public) battery=\(percent ?? -1, privacy: .public) onBattery=\(onBattery, privacy: .public)")
        }
        // Read again: changing the setting takes seconds, enough to open or close the lid.
        if closedLidSleep.shouldSleep(wasHolding: wasHolding || restoreEnded, holding: setting.holding, lapsed: lapsed || restoreEnded,
                                      closed: SystemPower.closedUnattended == true, uptime: uptime) {
            logger.notice("Protection ended with the lid closed; asking the Mac to sleep")
            do { try setting.sleepNow(); closedLidSleep.finish() }
            catch { logger.error("Sleep request failed; retrying: \(String(describing: error), privacy: .public)") }
        }
        if budget.startedAt == nil && FileManager.default.fileExists(atPath: budgetURL.path) {
            try? FileManager.default.removeItem(at: budgetURL)
        }
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier != 0 else { return false }
        // Foundation validates every message against the exact enclosing application's designated requirement.
        connection.setCodeSigningRequirement(clientRequirement)
        let endpoint = HelperEndpoint(service: self)
        connection.exportedInterface = NSXPCInterface(with: LidHelperProtocol.self)
        connection.exportedObject = endpoint
        // A dropped connection is not the end of the work: the app reconnects, or the lease expires within 45 s.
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
            do { try service.apply(); reply(service.budget.requiresConfirmation ? "hold_limit" : (enabled && !service.setting.holding ? "safety_limit" : nil)) } catch ClosedLidError.ownedByAnotherTool { reply("other_tool") } catch { service.logger.error("Renewal failed: \(String(describing: error), privacy: .private)"); reply("service_failure") }
        }
    }
    func confirmContinuation(reply: @escaping (Bool) -> Void) {
        service.queue.async { [self] in
            do {
                let uptime = ProcessInfo.processInfo.systemUptime
                do { try service.persistBudget(startedUptime: uptime) }
                catch { service.logger.error("Hold budget not saved: \(String(describing: error), privacy: .private)") }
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
