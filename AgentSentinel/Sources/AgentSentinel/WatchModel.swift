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
    @Published var closedLidEnabled: Bool { didSet { defaults.set(closedLidEnabled, forKey: "closedLidEnabled"); if closedLidEnabled { lid.register() } else { lid.release() }; refresh() } }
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
    private var lastBatteryRead = Date.distantPast
    private var wakeObservers: [NSObjectProtocol] = []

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
        waitingMinutes = max(0, min(15, defaults.object(forKey: "waitingMinutes") as? Int ?? 5))
        guard startMonitoring else { return }
        capabilityObservers.append(license.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        capabilityObservers.append(lid.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        capabilityObservers.append(hotspot.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        do { try EventInbox.prepare() } catch { inboxFailed = true }
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let kind = path.usesInterfaceType(.wiredEthernet) ? "network.ethernet" : path.usesInterfaceType(.wifi) ? "network.wifi" : "network.other"
            Task { @MainActor [weak self] in
                self?.networkAvailable = available
                self?.networkKind = available ? kind : "network.offline"
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.agentsentinel.network"))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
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
                self.hotspot.retryAfterWake()
                self.tick()
            }
        })
        tick()
    }

    var integrationManager: IntegrationManager {
        IntegrationManager(cli: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agent-sentinel"))
    }
    func discoverAgents() { performIntegrationScan(configure: autoConfigureAgents) }
    func configureAgents() { performIntegrationScan(configure: true) }
    private func performIntegrationScan(configure: Bool) {
        guard !integrationBusy else { return }
        integrationBusy = true
        let manager = integrationManager
        let shouldConfigure = configure && ProcessInfo.processInfo.environment["AGENT_SENTINEL_SKIP_SETUP"] != "1"
        integrationQueue.async { [weak self] in
            var failed = false
            if shouldConfigure {
                for agent in manager.detect() where agent.installed {
                    do { try manager.configure(agent.id) } catch { failed = true }
                }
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
        case .failure: inboxFailed = true
        }
        refresh()
    }

    func tick() {
        now = Date()
        license.tick()
        if now.timeIntervalSince(lastDiscovery) >= 60 { lastDiscovery = now; discoverAgents() }
        drainInbox()
        registry.prune(at: now)
        if now.timeIntervalSince(lastBatteryRead) >= 15 {
            (batteryPercent, onBattery) = PowerController.battery()
            lastBatteryRead = now
        }
        refresh()
    }

    func refresh() {
        var input = PolicyInput()
        input.enabled = automatic || manualActive
        input.pausedUntil = pausedUntil
        input.manualUntil = manualUntil
        input.batteryPercent = batteryPercent
        input.onBattery = onBattery
        input.batteryFloor = batteryFloor
        input.criticalThermalState = ProcessInfo.processInfo.thermalState == .critical
        input.waitingGrace = TimeInterval(waitingMinutes * 60)
        let eligible = automatic ? sessions : []
        decision = PolicyEngine.evaluate(sessions: eligible, input: input, now: now)
        power.setHolding(decision.shouldPreventIdleSleep)
        powerActive = power.isHolding
        powerFailed = power.lastError != nil
        if displaySleepErrorKey == "display.noActiveTasks" ||
            (displaySleepErrorKey == "display.protectionRequired" && DisplaySleepPolicy.canSleep(decision: decision, powerActive: powerActive)) {
            displaySleepErrorKey = nil
        }
        displayActivity.update(enabled: DisplayActivityPolicy.shouldHold(enabled: preventIdleLock,
            decision: decision, powerActive: powerActive, displaysAsleep: displaysAsleep, sessionInactive: sessionInactive))
        displayActivityFailed = displayActivity.failed
        lid.synchronize(enabled: closedLidEnabled && powerActive, floor: batteryFloor)
        hotspot.tick(active: decision.shouldPreventIdleSleep && powerActive, wired: networkKind == "network.ethernet")
    }

    func pause(minutes: Int) {
        pausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        manualUntil = nil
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

    func quit() { displayActivity.release(); lid.release(); power.setHolding(false); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) } }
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
