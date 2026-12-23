import AppKit
import Combine
import Foundation
import Network
import AgentSentinelCore

@MainActor final class WatchModel: ObservableObject {
    @Published var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: "language") } }
    @Published var automatic: Bool { didSet { defaults.set(automatic, forKey: "automatic"); refresh() } }
    @Published var preventIdleLock: Bool { didSet { defaults.set(preventIdleLock, forKey: "preventIdleLock"); refresh() } }
    @Published private(set) var displayActivityFailed = false
    private var displaysAsleep = false
    private var sessionInactive = false
    private let displayActivity = DisplayActivityController()
    @Published var batteryFloor: Int { didSet { defaults.set(batteryFloor, forKey: "batteryFloor"); refresh() } }
    @Published var waitingMinutes: Int { didSet { defaults.set(waitingMinutes, forKey: "waitingMinutes"); refresh() } }
    @Published private(set) var registry = SessionRegistry()
    @Published private(set) var decision = ProtectionDecision(shouldPreventIdleSleep: false, reason: .idle, activeCount: 0)
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var onBattery = false
    @Published private(set) var networkAvailable = false
    @Published private(set) var networkKind = "network.checking"
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var manualUntil: Date?
    @Published private(set) var powerActive = false
    @Published private(set) var powerFailed = false
    @Published private(set) var inboxFailed = false
    @Published private(set) var now = Date()
    @Published private(set) var activity: [(Date, String, SessionState)] = []
    @Published var autoConfigureAgents: Bool { didSet { defaults.set(autoConfigureAgents, forKey: "autoConfigureAgents"); if autoConfigureAgents { configureAgents() } } }
    @Published var closedLidEnabled: Bool { didSet { defaults.set(closedLidEnabled, forKey: "closedLidEnabled"); if closedLidEnabled { lid.ensureHelper() } else { lid.release() }; refresh() } }
    @Published private(set) var agents: [DetectedAgent] = []
    @Published private(set) var integrationError: String?
    let lid = LidService()
    let license = LicenseManager()
    let hotspot: HotspotCoordinator
    @Published private(set) var preparingDisplaySleep = false
    @Published private(set) var displaySleepErrorKey: String?
    private var capabilityObservers: [AnyCancellable] = []
    private let integrationQueue = DispatchQueue(label: "local.agentsentinel.integrations", qos: .utility)
    private var integrationBusy = false
    private var inboxBusy = false
    private var lastDiscovery = Date.distantPast
    private let defaults: UserDefaults
    private let power = PowerController()
    private let monitor = NWPathMonitor()
    private var timer: Timer?
    private var finishing = false
    private var lastBatteryRead = Date.distantPast
    private var wakeObservers: [NSObjectProtocol] = []
    @Published private(set) var outlook = Outlook.resting
    /// Closing the lid does nothing even though no work asks for it; left behind by a service that failed or by another app.
    @Published private(set) var sleepBlocked = false
    private let notifier = Notifier()
    private var riskSince: Date?
    private var unconfirmedSince: Date?
    private var riskNotified = false
    private var sleptWithWork: (at: Date, agents: Int)?
    private var sessionsURL: URL { EventInbox.directory.deletingLastPathComponent().appendingPathComponent("sessions.json") }
    /// App Nap would delay the timer that detects work and renews the closed-lid lease.
    private var activityToken: NSObjectProtocol?

    var l: Localizer { Localizer(language: language) }
    var sessions: [AgentSession] { registry.sessions.values.sorted { $0.updatedAt > $1.updatedAt } }
    var visibleSessions: [AgentSession] { Array(sessions.prefix(8)) }
    var isPaused: Bool { pausedUntil.map { $0 > now } ?? false }
    var manualActive: Bool { manualUntil.map { $0 > now } ?? false }

    init(defaults: UserDefaults = .standard, startMonitoring: Bool = true) {
        self.defaults = defaults
        hotspot = HotspotCoordinator(defaults: defaults)
        autoConfigureAgents = defaults.object(forKey: "autoConfigureAgents") as? Bool ?? true
        closedLidEnabled = defaults.bool(forKey: "closedLidEnabled")
        language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "system") ?? .system
        automatic = defaults.object(forKey: "automatic") as? Bool ?? true
        preventIdleLock = defaults.bool(forKey: "preventIdleLock")
        batteryFloor = max(10, min(50, defaults.object(forKey: "batteryFloor") as? Int ?? 20))
        waitingMinutes = max(0, min(60, defaults.object(forKey: "waitingMinutes") as? Int ?? 30))
        guard startMonitoring else { return }
        capabilityObservers.append(license.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        capabilityObservers.append(lid.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        capabilityObservers.append(hotspot.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        do { try EventInbox.prepare() } catch { inboxFailed = true }
        if let data = try? Data(contentsOf: sessionsURL) { registry = SessionRegistry(restoring: data, bootSession: BootSession.current) }
        notifier.requestPermission()
        activityToken = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching local agents")
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let kind = path.usesInterfaceType(.wiredEthernet) ? "network.ethernet" : path.usesInterfaceType(.wifi) ? "network.wifi" : "network.other"
            Task { @MainActor [weak self] in
                self?.networkAvailable = available
                self?.networkKind = available ? kind : "network.offline"
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.agentsentinel.network"))
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        // The default mode stops while an alert or a menu is open, and protection would lapse behind it.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let center = NSWorkspace.shared.notificationCenter
        for (notification, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            wakeObservers.append(center.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.displaysAsleep = asleep; self?.refresh() }
            })
        }
        for (notification, inactive) in [(NSWorkspace.sessionDidResignActiveNotification, true), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            wakeObservers.append(center.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.sessionInactive = inactive; self?.refresh() }
            })
        }
        // Lock/unlock need not imply fast user switching. Never unlock the session.
        for (name, inactive) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            wakeObservers.append(DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.sessionInactive = inactive; self?.refresh() }
            })
        }
        // A sleep notification does not identify user intent (lid closure and
        // system sleep also send it). Preserve the user's pause state on wake.
        wakeObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastBatteryRead = .distantPast
                self.lid.didWake()
                self.reportSleepWithWork()
                self.hotspot.retryAfterWake()
                self.tick()
            }
        })
        wakeObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.decision.activeCount > 0 else { return }
                self.sleptWithWork = (Date(), self.decision.activeCount)
            }
        })
        if closedLidEnabled { lid.ensureHelper() }
        tick()
    }

    var integrationManager: IntegrationManager {
        IntegrationManager(cli: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agent-sentinel"))
    }
    /// The hooks keep the path of the copy that wrote them, so only the installed one does it unasked.
    func discoverAgents() { performIntegrationScan(configure: autoConfigureAgents && Bundle.main.isInstalled ? AgentKind.allCases : []) }
    func configureAgents() { performIntegrationScan(configure: AgentKind.allCases) }
    func configureIntegration(_ agent: AgentKind) { performIntegrationScan(configure: [agent]) }
    private func performIntegrationScan(configure: [AgentKind]) {
        guard !integrationBusy else { return }
        integrationBusy = true
        let manager = integrationManager
        let wanted = ProcessInfo.processInfo.environment["AGENT_SENTINEL_SKIP_SETUP"] == "1" ? [] : configure
        integrationQueue.async { [weak self] in
            var failed = false
            for agent in manager.detect() where agent.installed && wanted.contains(agent.id) {
                do { try manager.configure(agent.id) } catch { failed = true }
            }
            let detected = manager.detect()
            Task { @MainActor [weak self] in
                self?.agents = detected
                self?.integrationError = failed ? self?.l.text("integrations.failure") : nil
                self?.integrationBusy = false
            }
        }
    }
    func removeIntegration(_ agent: AgentKind) {
        autoConfigureAgents = false
        let manager = integrationManager
        integrationQueue.async { [weak self] in
            var failed = false
            do { try manager.remove(agent) } catch { failed = true }
            let detected = manager.detect()
            Task { @MainActor [weak self] in
                self?.agents = detected
                self?.integrationError = failed ? self?.l.text("integrations.failure") : nil
            }
        }
    }
    private func drainInbox() {
        Task { [weak self] in await self?.receiveInbox() }
    }

    private func receiveInbox() async {
        guard !inboxBusy else { return }
        inboxBusy = true
        defer { inboxBusy = false }
        let result = await Task.detached(priority: .utility) { Result { try EventInbox.drain() } }.value
        switch result {
        case .success(let events):
            inboxFailed = false
            for event in events {
                let old = registry.sessions[event.key]?.state
                if registry.apply(event, now: Date()), old != event.state {
                    activity.insert((event.timestamp, event.agent, event.state), at: 0)
                    activity = Array(activity.prefix(40))
                }
            }
            if !events.isEmpty, let data = try? registry.snapshot(bootSession: BootSession.current) {
                try? data.write(to: sessionsURL, options: .atomic)
            }
        case .failure: inboxFailed = true
        }
        refresh()
    }

    func tick() {
        now = Date()
        license.tick()
        if now.timeIntervalSince(lastDiscovery) >= 60 { lastDiscovery = now; discoverAgents() }
        drainInbox()
        registry.releaseExited(at: now)
        registry.prune(at: now)
        if now.timeIntervalSince(lastBatteryRead) >= 15 {
            (batteryPercent, onBattery) = PowerController.battery()
            lastBatteryRead = now
        }
        refresh()
    }

    func refresh() {
        guard !finishing else { return }
        var input = PolicyInput()
        input.enabled = automatic || manualActive
        input.pausedUntil = pausedUntil
        input.manualUntil = manualUntil
        input.batteryPercent = batteryPercent
        input.onBattery = onBattery
        input.batteryFloor = batteryFloor
        input.criticalThermalState = ProcessInfo.processInfo.thermalState == .critical
        input.waitingGrace = TimeInterval(waitingMinutes * 60)
        input.finishedGrace = 120
        let eligible = automatic ? sessions : []
        decision = PolicyEngine.evaluate(sessions: eligible, input: input, now: now)
        power.setHolding(decision.shouldPreventIdleSleep)
        powerActive = power.isHolding
        powerFailed = power.lastError != nil
        if displaySleepErrorKey == "display.noActiveTasks" ||
            (displaySleepErrorKey == "display.protectionRequired" && DisplaySleepPolicy.canSleep(decision: decision, powerActive: powerActive)) {
            displaySleepErrorKey = nil
        }
        displayActivity.update(enabled: DisplayActivityPolicy.shouldHold(enabled: preventIdleLock && SystemPower.closedUnattended != true,
            decision: decision, powerActive: powerActive, displaysAsleep: displaysAsleep, sessionInactive: sessionInactive))
        displayActivityFailed = displayActivity.failed
        lid.synchronize(enabled: closedLidEnabled && powerActive, floor: batteryFloor)
        hotspot.tick(active: decision.shouldPreventIdleSleep && powerActive, wired: networkKind == "network.ethernet")
        let unconfirmed = decision.shouldPreventIdleSleep && closedLidEnabled && [.ready, .updating].contains(lid.state)
        unconfirmedSince = unconfirmed ? unconfirmedSince ?? now : nil
        let next = Outlook.evaluate(decision: decision, powerActive: powerActive, lidRequested: closedLidEnabled, lid: lid.state,
                                    unconfirmedFor: unconfirmedSince.map(now.timeIntervalSince) ?? 0)
        if next != outlook { outlook = next }
        let blocked = !decision.shouldPreventIdleSleep && SystemPower.sleepDisabled
        if blocked != sleepBlocked { sleepBlocked = blocked }
        warnIfAtRisk()
    }

    /// Short gaps while the service starts or reconnects are not worth an alert.
    private func warnIfAtRisk() {
        guard case .atRisk(let risk) = outlook, decision.activeCount > 0 else {
            if riskNotified, outlook == .safe { notifier.clear(id: "risk") }
            if outlook != .preparing { riskSince = nil; riskNotified = false }
            return
        }
        guard let since = riskSince else { riskSince = now; return }
        guard !riskNotified, now.timeIntervalSince(since) >= 10 else { return }
        riskNotified = true
        notifier.show(id: "risk", title: l.text("outlook.risk"), body: l.text("risk.\(risk.rawValue)"))
    }
    private func reportSleepWithWork() {
        guard let slept = sleptWithWork else { return }
        sleptWithWork = nil
        let time = slept.at.formatted(.dateTime.hour().minute().locale(l.locale))
        notifier.show(id: "slept", title: l.text("slept.title"), body: l.format(slept.agents == 1 ? "slept.one" : "slept.many", time, slept.agents))
    }

    /// Runs the step that removes the current risk, if there is one the app can take.
    var canResolveRisk: Bool {
        if case .atRisk(let risk) = outlook { return [.approval, .limit, .service].contains(risk) }
        return false
    }
    func resolveRisk() {
        guard case .atRisk(let risk) = outlook else { return }
        switch risk {
        case .approval: lid.register(); if !lid.available { lid.approve() }
        case .limit: lid.confirmContinuation()
        case .service: lid.replaceHelper(onlyIfOutdated: false)
        case .safety, .battery, .thermal, .power: break
        }
    }
    var outlookTitle: String {
        switch outlook {
        case .resting: return l.text("outlook.resting")
        case .suspended: return l.text("outlook.suspended")
        case .awakeLidOpen: return l.text("status.awake")
        case .preparing: return l.text("outlook.preparing")
        case .safe: return l.text("outlook.safe")
        case .atRisk: return l.text("outlook.risk")
        }
    }
    var outlookDetail: String {
        switch outlook {
        case .resting: return l.text("outlook.restingBody")
        case .awakeLidOpen: return reasonText() + ". " + l.text("outlook.lidOpenBody")
        case .atRisk(let risk): return l.text("risk.\(risk.rawValue)")
        case .suspended, .preparing, .safe: return reasonText()
        }
    }
    var batteryText: String {
        guard let batteryPercent else { return l.text("battery.none") }
        return onBattery ? l.format("battery.floor", batteryPercent, batteryFloor) : l.format("battery.charging", batteryPercent)
    }

    func pause(minutes: Int) {
        pausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        refresh()
    }
    func resume() { pausedUntil = nil; refresh() }
    func toggleManual() {
        if manualActive { manualUntil = nil } else { manualUntil = Date().addingTimeInterval(3600); pausedUntil = nil }
        refresh()
    }
    func sleepDisplays() {
        guard !preparingDisplaySleep else { return }
        displaySleepErrorKey = nil
        preparingDisplaySleep = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.preparingDisplaySleep = false }
            // Include hooks that arrived just before the click instead of deciding
            // from the previous timer tick. Never change pause/manual/automatic settings.
            for _ in 0..<50 {
                if !self.inboxBusy { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            await self.receiveInbox()
            self.now = Date()
            self.refresh()
            guard DisplaySleepPolicy.canSleep(decision: self.decision, powerActive: self.powerActive) else {
                self.displaySleepErrorKey = "display.protectionRequired"
                return
            }
            // Display sleep does not require the separate closed-lid service.
            // The system-sleep assertion remains owned by the regular task policy.
            self.displaysAsleep = true
            self.displayActivity.release()
            let succeeded = await Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["displaysleepnow"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    let deadline = Date().addingTimeInterval(5)
                    while process.isRunning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
                    if process.isRunning { process.terminate(); return false }
                    return process.terminationStatus == 0
                } catch { return false }
            }.value
            if !succeeded { self.displaysAsleep = false; self.refresh(); self.displaySleepErrorKey = "display.failed" }
        }
    }

    func resumeAutomatic() { pausedUntil = nil; automatic = true }
    func releaseAll() { finishing = true; timer?.invalidate(); displayActivity.release(); lid.release(); power.setHolding(false) }
    func openWiFi() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") { NSWorkspace.shared.open(url) }
    }
    func openEventFolder() { NSWorkspace.shared.open(EventInbox.directory) }
    func reasonText() -> String {
        if powerFailed { return l.text("power.error") }
        switch decision.reason {
        case .working: return l.format(decision.activeCount == 1 ? "count.one" : "count.many", decision.activeCount)
        default: return l.text("reason.\(decision.reason.rawValue)")
        }
    }
    func stateText(_ session: AgentSession) -> String { l.text(session.isStale(at: now) ? "state.uncertain" : "state.\(session.state.rawValue)") }
    func elapsed(_ date: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        return minutes < 1 ? l.text("time.now") : l.format(minutes == 1 ? "time.minute" : "time.minutes", minutes)
    }
}
