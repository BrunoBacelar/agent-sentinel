import Foundation
import CoreWLAN
import CoreLocation
import Security
import OSLog
import AgentSentinelCore
import AppKit

enum HotspotKeychain {
    /// The password macOS itself saved. Another process answers and asks the user first, so this is
    /// only for a moment when somebody is at the Mac.
    static func systemPassword(ssid: String) -> String? {
        var known: NSString?
        let network = Data(ssid.utf8)
        if CWKeychainFindWiFiPassword(.user, network, &known) == errSecItemNotFound { _ = CWKeychainFindWiFiPassword(.system, network, &known) }
        return known as String?
    }
    static func password(ssid: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.agentsentinel.hotspot", kSecAttrAccount as String: ssid, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ password: String, ssid: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.agentsentinel.hotspot", kSecAttrAccount as String: ssid]
        let attributes: [String: Any] = [kSecValueData as String: Data(password.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query; insert.merge(attributes) { _, new in new }; insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
        } else if status != errSecSuccess { throw CocoaError(.fileWriteNoPermission) }
    }
}

private struct WiFiSnapshot: Sendable { var ssid: String?; var open: Bool; var primarySignal: Int?; var hotspot: String? }
private enum WiFiOperations {
    static let logger = Logger(subsystem: "local.agentsentinel.app", category: "hotspot")
    /// `primary` and `hotspot` are nil when there is no reason to spend a scan on them.
    static func snapshot(primary: String?, hotspot: String?) throws -> WiFiSnapshot {
        guard let interface = CWWiFiClient.shared().interface() else { throw CocoaError(.featureUnsupported) }
        // A failed scan says nothing about the network, so it counts as no scan.
        let signal = primary.flatMap { try? interface.scanForNetworks(withSSID: Data($0.utf8)).map(\.rssiValue).max() ?? .min }
        return WiFiSnapshot(ssid: interface.ssid(), open: interface.security() == .none, primarySignal: signal, hotspot: hotspot.flatMap { try? find($0, on: interface)?.ssid })
    }
    /// The directed scan also finds quiet networks; the broad one finds names typed with another apostrophe.
    static func find(_ ssid: String, on interface: CWInterface) throws -> CWNetwork? {
        for name in [Data(ssid.utf8), nil] {
            let found = try interface.scanForNetworks(withSSID: name).filter { WiFiOriginPolicy.matches($0.ssid, ssid) }
            if let best = found.max(by: { $0.rssiValue < $1.rssiValue }) { return best }
        }
        return nil
    }
    /// Returns the exact SSID joined, or nil when the switch lost its reason during the scan, which takes seconds.
    /// `late` runs instead when the network was joined after the caller stopped waiting.
    static func associate(ssid: String, from current: String?, password: String?, leaveIfLocked: Bool, call: BoundedCall, cancellation: Cancellation, late: @escaping @MainActor @Sendable () -> Void) throws -> String? {
        guard let interface = CWWiFiClient.shared().interface() else { throw CocoaError(.featureUnsupported) }
        guard interface.powerOn() else { throw NSError(domain: "AgentSentinel.WiFi", code: 1, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi is turned off."]) }
        guard let network = try find(ssid, on: interface), let exact = network.ssid else {
            throw NSError(domain: "AgentSentinel.WiFi", code: 2, userInfo: [NSLocalizedDescriptionKey: "The selected hotspot is not broadcasting a Wi-Fi network. Make it available on the phone and retry."])
        }
        // Past the deadline another attempt may be running: do not change the network under it.
        guard !call.expired else { throw BoundedCall.TimedOut() }
        guard password != nil || network.supportsSecurity(.none) else {
            // Nothing to lose on a hotspot without Internet: macOS knows the password and may rejoin by itself.
            if leaveIfLocked, !cancellation.isCancelled, WiFiOriginPolicy.matches(interface.ssid(), current) { interface.disassociate() }
            throw NSError(domain: "AgentSentinel.WiFi", code: 4, userInfo: [NSLocalizedDescriptionKey: "The selected network requires a password."])
        }
        // If the Mac joined or left a network meanwhile, the user or macOS is choosing one.
        let now = interface.ssid()
        guard !cancellation.isCancelled, now == nil && current == nil || WiFiOriginPolicy.matches(now, current) else { return nil }
        try interface.associate(to: network, password: password)
        // The interface can report the new name a moment after the association.
        for _ in 0..<50 {
            if WiFiOriginPolicy.matches(interface.ssid(), exact) {
                if call.expired { Task { @MainActor in late() } }
                return exact
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw NSError(domain: "AgentSentinel.WiFi", code: 3, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi association was not confirmed."])
    }
    /// Offline only when two unrelated services agree: some networks block or intercept one of them.
    static func internetAvailable() async -> Bool {
        if await probe("https://captive.apple.com/hotspot-detect.html", status: 200, containing: "<TITLE>Success</TITLE>") { return true }
        return await probe("https://cp.cloudflare.com/generate_204", status: 204)
    }
    /// Right after an association DHCP may still need some seconds.
    static func internetSettles() async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        while true {
            if await internetAvailable() { return true }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            try? await Task.sleep(for: .seconds(2))
        }
    }
    private static func probe(_ address: String, status: Int, containing expected: String? = nil) async -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4; config.timeoutIntervalForResource = 5
        config.httpShouldSetCookies = false; config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: address), let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == status,
              http.url?.host == url.host, data.count < 4096 else { return false }
        return expected.map { String(data: data, encoding: .utf8)?.contains($0) == true } ?? true
    }
}

@MainActor final class HotspotCoordinator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "hotspotEnabled"); if enabled { requestPermission() }
            policy = FallbackPolicy()
        }
    }
    @Published private(set) var primarySSID: String { didSet { defaults.set(primarySSID, forKey: "lastObservedWiFiSSID"); policy.resetAttempts() } }
    @Published var hotspotSSID: String {
        didSet {
            // A text field also writes back the same name when it loses the focus.
            guard hotspotSSID != oldValue else { return }
            defaults.set(hotspotSSID, forKey: "hotspotSSID")
            policy = FallbackPolicy(); hotspotEditedAt = ProcessInfo.processInfo.systemUptime
        }
    }
    @Published private(set) var statusKey = "hotspot.disabled" {
        didSet { if oldValue != statusKey { WiFiOperations.logger.notice("state=\(self.statusKey, privacy: .public)") } }
    }
    @Published private(set) var lastError: String?
    @Published private(set) var currentSSID: String?
    private let location = CLLocationManager()
    private let defaults: UserDefaults
    private var policy = FallbackPolicy()
    private var busy = false
    private var lastTick = -Double.infinity
    private var generation = 0 { didSet { cancellation.cancel() } }
    private var cancellation = Cancellation()
    private var fallbackActive = false
    private var hotspotEditedAt = -Double.infinity
    private var passwords: [String: String] = [:]
    private var passwordsRead: Set<String> = []
    /// Networks whose password is neither in memory nor saved by the app.
    private var passwordsMissing: Set<String> = []
    private var primaryOpen = false
    private var lookForHotspot = false
    /// Exact name of the last hotspot joined or found by a scan; the typed one may differ in the apostrophe.
    private var seenHotspotSSID: String? { didSet { if seenHotspotSSID != oldValue { defaults.set(seenHotspotSSID, forKey: "hotspotSeenSSID") } } }
    private var hotspotVerified: Bool { WiFiOriginPolicy.matches(seenHotspotSSID, hotspotSSID) }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "hotspotEnabled")
        primarySSID = defaults.string(forKey: "lastObservedWiFiSSID") ?? defaults.string(forKey: "primarySSID") ?? ""
        hotspotSSID = defaults.string(forKey: "hotspotSSID") ?? ""
        seenHotspotSSID = defaults.string(forKey: "hotspotSeenSSID")
        super.init(); location.delegate = self
    }
    // macOS exposes authorizedAlways for an approved requestWhenInUseAuthorization request.
    // authorizedWhenInUse is unavailable in the macOS SDK.
    var authorized: Bool { location.authorizationStatus == .authorizedAlways }
    func requestPermission() { if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() } }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Core Location also calls this once at launch. An update can put the
            // authorization back to undecided while the option stays on.
            if !authorized && enabled { statusKey = "hotspot.permission"; requestPermission() }
            if authorized { policy.resetAttempts(); lastTick = -.infinity; lastError = nil; if enabled { statusKey = "hotspot.checking" } }
        }
    }
    func savePassword(_ password: String, primary: Bool = false) {
        let ssid = primary ? primarySSID : hotspotSSID
        passwords[ssid] = password
        passwordsMissing.remove(ssid)
        if !primary { lookForHotspot = true }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try HotspotKeychain.save(password, ssid: ssid) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success: lastError = nil; statusKey = "hotspot.saved"
                case .failure(let error): lastError = error.localizedDescription; statusKey = "hotspot.error"
                }
            }
        }
    }
    /// Reads may show a prompt that nobody can answer behind a closed lid, so they happen ahead of time
    /// on their own thread, and a switch uses only what is already in memory.
    private func loadPassword(ssid: String, askingSystem: Bool = false) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let saved = HotspotKeychain.password(ssid: ssid)
            let password = saved ?? (askingSystem ? HotspotKeychain.systemPassword(ssid: ssid) : nil)
            if saved == nil, let password { try? HotspotKeychain.save(password, ssid: ssid) }
            Task { @MainActor [weak self] in
                // A password saved while this read waited is newer.
                guard let self, passwords[ssid] == nil else { return }
                passwords[ssid] = password
                if password == nil { passwordsMissing.insert(ssid) } else { passwordsMissing.remove(ssid) }
            }
        }
    }
    func captureCurrentNetwork() {
        requestPermission()
        guard authorized else { statusKey = "hotspot.permission"; return }
        if let ssid = CWWiFiClient.shared().interface()?.ssid() { primarySSID = ssid; currentSSID = ssid }
        else { statusKey = "hotspot.permission" }
    }
    func retryAfterWake() { generation += 1; policy.resetAttempts(); lastTick = -.infinity }
    func retry() {
        requestPermission(); policy.resetAttempts(); lastTick = -.infinity; lastError = nil; lookForHotspot = true
        for ssid in [hotspotSSID, primarySSID] where !ssid.isEmpty && passwords[ssid] == nil { loadPassword(ssid: ssid, askingSystem: true) }
        if !authorized, location.authorizationStatus != .notDetermined,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }
    func tick(active: Bool, wired: Bool) {
        guard enabled else { generation += 1; statusKey = "hotspot.disabled"; return }
        let shouldFallback = active && !wired
        if shouldFallback != fallbackActive { generation += 1; fallbackActive = shouldFallback; policy.resetAttempts() }
        let uptime = ProcessInfo.processInfo.systemUptime
        let settled = uptime - hotspotEditedAt >= 30, configured = !WiFiOriginPolicy.canonical(hotspotSSID).isEmpty
        if configured, settled {
            for ssid in [hotspotSSID, primarySSID] where !ssid.isEmpty && passwordsRead.insert(ssid).inserted { loadPassword(ssid: ssid) }
        }
        guard authorized else { statusKey = "hotspot.permission"; return }
        guard configured else { statusKey = "hotspot.configure"; return }
        guard !busy, uptime - lastTick >= 10 else { return }
        busy = true; lastTick = uptime
        let primary = primarySSID, hotspot = hotspotSSID, token = generation
        let primaryToFind = shouldFallback && !primary.isEmpty && policy.wantsPrimaryScan(now: uptime) ? primary : nil
        let hotspotToFind = lookForHotspot ? hotspot : nil
        lookForHotspot = false
        Task {
            // Every step below ends by itself: blocking calls through BoundedCall, probes by their own timeout.
            defer { busy = false }
            do {
                let snapshot = try await BoundedCall.run(seconds: Self.callLimit) { _ in try WiFiOperations.snapshot(primary: primaryToFind, hotspot: hotspotToFind) }
                let internet = shouldFallback ? await WiFiOperations.internetAvailable() : true
                guard enabled, token == generation, primary == primarySSID, hotspot == hotspotSSID else { return }
                currentSSID = snapshot.ssid
                let onHotspot = WiFiOriginPolicy.matches(snapshot.ssid, hotspot)
                if snapshot.ssid != nil, !onHotspot { primaryOpen = snapshot.open }
                if let seen = onHotspot ? snapshot.ssid : snapshot.hotspot { seenHotspotSSID = seen }
                let origin = WiFiOriginPolicy.origin(currentSSID: snapshot.ssid, hotspotSSID: hotspot, previous: primary, hotspotSettled: settled)
                if origin != primary { primarySSID = origin; policy = FallbackPolicy(); lastError = nil }
                // Also while idle: the policy has to notice a hotspot the user joins between tasks.
                let action = policy.observe(active: shouldFallback, internet: internet, currentSSID: snapshot.ssid, primary: origin, hotspot: hotspot, primaryVisible: snapshot.primarySignal.map { $0 > .min }, primaryStrong: snapshot.primarySignal.map { $0 >= -70 } ?? false, now: ProcessInfo.processInfo.systemUptime)
                guard shouldFallback else { statusKey = "hotspot.standby"; return }
                WiFiOperations.logger.notice("observation internet=\(internet) onHotspot=\(onHotspot) owned=\(self.policy.ownsHotspot) action=\(String(describing: action), privacy: .public) attempts=\(self.policy.attempts)")
                if policy.manuallySuspended { statusKey = "hotspot.manual"; return }
                if action == .none { statusKey = status(onHotspot: onHotspot, internet: internet) }
                else { try await perform(action, from: snapshot.ssid, primary: origin, hotspot: hotspot, token: token) }
                if internet || action != .none { lastError = nil }
            } catch {
                let failure = error as NSError
                WiFiOperations.logger.error("association/scan failed domain=\(failure.domain, privacy: .public) code=\(failure.code)")
                let localizer = Localizer(language: AppLanguage(rawValue: defaults.string(forKey: "language") ?? "system") ?? .system)
                let message = failure.domain == "AgentSentinel.WiFi" ? localizer.text("hotspot.failure.\(failure.code)") : localizer.text("hotspot.failure.system")
                lastError = "\(message) (\(failure.domain):\(failure.code))"
                statusKey = "hotspot.error"
            }
        }
    }
    /// A directed scan alone takes about 6 s.
    private static let callLimit = 30.0
    private func perform(_ action: FallbackAction, from current: String?, primary: String, hotspot: String, token: Int) async throws {
        let toHotspot = action == .connectHotspot
        let account = toHotspot ? hotspot : primary
        let target = toHotspot && hotspotVerified ? seenHotspotSSID ?? hotspot : account
        let password = passwords[account], leaveIfLocked = !toHotspot && policy.hotspotUseless(now: ProcessInfo.processInfo.systemUptime)
        let permit = Cancellation()
        cancellation = permit
        statusKey = "hotspot.connecting"
        let late: @MainActor @Sendable () -> Void = { [weak self] in
            if toHotspot { self?.policy.joinedLate(now: ProcessInfo.processInfo.systemUptime) }
        }
        let joined: String?
        do {
            joined = try await BoundedCall.run(seconds: Self.callLimit) { call in
                try WiFiOperations.associate(ssid: target, from: current, password: password, leaveIfLocked: leaveIfLocked, call: call, cancellation: permit, late: late)
            }
        } catch {
            policy.completed(action, connected: false, internet: false, now: ProcessInfo.processInfo.systemUptime)
            // A failed return may have left the Mac without any network.
            if !toHotspot { lastTick = -.infinity }
            throw error
        }
        guard let joined else { policy.abandoned(); lastTick = -.infinity; return }
        currentSSID = joined
        statusKey = "hotspot.verifying"
        let usable = await WiFiOperations.internetSettles()
        guard primary == primarySSID, hotspot == hotspotSSID else { return }
        // Reported even if the work stopped or the Mac slept meanwhile, because the network did change.
        policy.completed(action, connected: true, internet: usable, now: ProcessInfo.processInfo.systemUptime)
        if toHotspot { seenHotspotSSID = joined }
        // Leave a primary without Internet on the next tick instead of 10 s later.
        if !toHotspot, !usable { lastTick = -.infinity }
        guard enabled, token == generation else { return }
        statusKey = usable ? status(onHotspot: toHotspot, internet: true) : "hotspot.noInternet"
    }
    private func status(onHotspot: Bool, internet: Bool) -> String {
        if onHotspot { return internet ? "hotspot.connected" : "hotspot.noInternet" }
        if internet && passwordsMissing.contains(hotspotSSID) { return "hotspot.passwordMissing" }
        if internet && !primaryOpen && passwordsMissing.contains(primarySSID) { return "hotspot.primaryPasswordMissing" }
        if internet { return hotspotVerified ? "hotspot.ready" : "hotspot.unverified" }
        return policy.attempts >= 3 ? "hotspot.exhausted" : "hotspot.checking"
    }
}
