import Foundation
import CoreWLAN
import CoreLocation
import Security
import OSLog
import AgentSentinelCore
import AppKit

enum HotspotKeychain {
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

private struct WiFiSnapshot: Sendable { var ssid: String?; var primaryVisible: Bool }
private enum WiFiOperations {
    static let logger = Logger(subsystem: "local.agentsentinel.app", category: "hotspot")
    static func snapshot(primary: String, scanPrimary: Bool) throws -> WiFiSnapshot {
        guard let interface = CWWiFiClient.shared().interface() else { throw CocoaError(.featureUnsupported) }
        let ssid = interface.ssid()
        let visible = scanPrimary ? !(try interface.scanForNetworks(withSSID: primary.data(using: .utf8))).isEmpty : false
        return WiFiSnapshot(ssid: ssid, primaryVisible: visible)
    }
    static func associate(ssid: String, password: String?) throws {
        guard let interface = CWWiFiClient.shared().interface() else { throw CocoaError(.featureUnsupported) }
        guard interface.powerOn() else { throw NSError(domain: "AgentSentinel.WiFi", code: 1, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi is turned off."]) }
        let data = Data(ssid.utf8)
        var networks = try interface.scanForNetworks(withSSID: data)
        if !networks.contains(where: { $0.ssid == ssid }) {
            networks = try interface.scanForNetworks(withSSID: nil)
        }
        guard let network = networks.filter({ $0.ssid == ssid }).max(by: { $0.rssiValue < $1.rssiValue }) else {
            throw NSError(domain: "AgentSentinel.WiFi", code: 2, userInfo: [NSLocalizedDescriptionKey: "The selected hotspot is not broadcasting a Wi-Fi network. Make it available on the phone and retry."])
        }
        var saved: NSString?
        if password == nil {
            // The system may ask the user to allow access to this specific known network credential.
            let status = CWKeychainFindWiFiPassword(.user, data, &saved)
            if status == errSecItemNotFound { _ = CWKeychainFindWiFiPassword(.system, data, &saved) }
        }
        let credential = password ?? saved as String?
        guard credential != nil || network.supportsSecurity(.none) else {
            throw NSError(domain: "AgentSentinel.WiFi", code: 4, userInfo: [NSLocalizedDescriptionKey: "The selected network requires a password."])
        }
        try interface.associate(to: network, password: credential)
        guard interface.ssid() == ssid else {
            throw NSError(domain: "AgentSentinel.WiFi", code: 3, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi association was not confirmed."])
        }
    }
    static func internetAvailable() async -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4; config.timeoutIntervalForResource = 5
        config.httpShouldSetCookies = false; config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "https://captive.apple.com/hotspot-detect.html") else { return false }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.host == "captive.apple.com", data.count < 4096 else { return false }
            return String(data: data, encoding: .utf8)?.contains("<TITLE>Success</TITLE>") == true
        } catch { return false }
    }
}

@MainActor final class HotspotCoordinator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "hotspotEnabled"); if enabled { requestPermission() }; policy.resetAttempts() } }
    @Published private(set) var primarySSID: String { didSet { defaults.set(primarySSID, forKey: "lastObservedWiFiSSID"); policy.resetAttempts() } }
    @Published var hotspotSSID: String { didSet { defaults.set(hotspotSSID, forKey: "hotspotSSID"); policy.resetAttempts() } }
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
    private var lastOnHotspot = false
    private var generation = 0
    private var fallbackActive = false
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "hotspotEnabled")
        primarySSID = defaults.string(forKey: "lastObservedWiFiSSID") ?? defaults.string(forKey: "primarySSID") ?? ""
        hotspotSSID = defaults.string(forKey: "hotspotSSID") ?? ""
        super.init(); location.delegate = self
    }
    // macOS exposes authorizedAlways for an approved requestWhenInUseAuthorization request.
    // authorizedWhenInUse is unavailable in the macOS SDK.
    var authorized: Bool { location.authorizationStatus == .authorizedAlways }
    func requestPermission() { if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() } }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if !authorized && enabled { statusKey = "hotspot.permission" }
            if authorized { policy.resetAttempts(); lastTick = -.infinity; lastError = nil; if enabled { statusKey = "hotspot.checking" } }
        }
    }
    func savePassword(_ password: String, primary: Bool = false) {
        do { try HotspotKeychain.save(password, ssid: primary ? primarySSID : hotspotSSID); lastError = nil; statusKey = "hotspot.saved" }
        catch { lastError = error.localizedDescription; statusKey = "hotspot.error" }
    }
    func captureCurrentNetwork() {
        requestPermission()
        guard authorized else { statusKey = "hotspot.permission"; return }
        if let ssid = CWWiFiClient.shared().interface()?.ssid() { primarySSID = ssid; currentSSID = ssid }
        else { statusKey = "hotspot.permission" }
    }
    func retryAfterWake() { generation += 1; policy.resetAttempts(); lastTick = -.infinity }
    func retry() {
        requestPermission(); policy.resetAttempts(); lastTick = -.infinity; lastError = nil
        if !authorized, location.authorizationStatus != .notDetermined,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }
    func tick(active: Bool, wired: Bool) {
        guard enabled else { generation += 1; statusKey = "hotspot.disabled"; return }
        let shouldFallback = active && !wired
        if shouldFallback != fallbackActive { generation += 1; fallbackActive = shouldFallback; policy.resetAttempts() }
        guard authorized else { statusKey = "hotspot.permission"; return }
        guard !hotspotSSID.isEmpty else { statusKey = "hotspot.configure"; return }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard !busy, uptime - lastTick >= 10 else { return }
        busy = true; lastTick = uptime
        let primary = primarySSID, hotspot = hotspotSSID, scan = lastOnHotspot && shouldFallback && !primarySSID.isEmpty, token = generation
        Task {
            defer { busy = false }
            do {
                let snapshot = try await Task.detached { try WiFiOperations.snapshot(primary: primary, scanPrimary: scan) }.value
                let internet = shouldFallback ? await WiFiOperations.internetAvailable() : true
                guard enabled, token == generation, primary == primarySSID, hotspot == hotspotSSID else { return }
                currentSSID = snapshot.ssid
                lastOnHotspot = snapshot.ssid == hotspot
                let learned = WiFiOriginPolicy.origin(currentSSID: snapshot.ssid, hotspotSSID: hotspot, previous: primarySSID)
                if learned != primarySSID {
                    primarySSID = learned
                    policy = FallbackPolicy()
                    lastTick = -.infinity
                    lastError = nil
                    statusKey = shouldFallback ? (internet ? "hotspot.ready" : "hotspot.checking") : "hotspot.standby"
                    return
                }
                guard shouldFallback else { statusKey = "hotspot.standby"; return }
                guard !primary.isEmpty, primary != hotspot else { statusKey = "hotspot.configure"; return }
                let action = policy.observe(active: true, internet: internet, currentSSID: snapshot.ssid, primary: primary, hotspot: hotspot, primaryVisible: snapshot.primaryVisible, now: ProcessInfo.processInfo.systemUptime)
                WiFiOperations.logger.notice("observation internet=\(internet) onHotspot=\(self.lastOnHotspot) action=\(String(describing: action), privacy: .public) attempts=\(self.policy.attempts)")
                if policy.manuallySuspended { statusKey = "hotspot.manual"; return }
                switch action {
                case .none: statusKey = lastOnHotspot ? (internet ? "hotspot.connected" : "hotspot.noInternet") : (internet ? "hotspot.ready" : (policy.attempts >= 3 ? "hotspot.exhausted" : "hotspot.checking"))
                case .connectHotspot, .connectPrimary:
                    let target = action == .connectHotspot ? hotspot : primary
                    statusKey = "hotspot.connecting"
                    // Keychain may wait for authorization after an update.
                    // Keep protection timers running and recheck cancellation
                    // after the prompt, before changing the network.
                    let password = await Task.detached { HotspotKeychain.password(ssid: target) }.value
                    // Actor resumes immediately before scheduling association; a disabled/stopped task cannot initiate a new switch.
                    guard enabled, token == generation else { return }
                    try await Task.detached { try WiFiOperations.associate(ssid: target, password: password) }.value
                    guard enabled, token == generation else { return }
                    currentSSID = target; lastOnHotspot = target == hotspot
                    statusKey = "hotspot.verifying"
                    let usable = await WiFiOperations.internetAvailable()
                    guard enabled, token == generation else { return }
                    statusKey = usable ? (lastOnHotspot ? "hotspot.connected" : "hotspot.ready") : "hotspot.noInternet"
                }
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
}
