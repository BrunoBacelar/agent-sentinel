import AppKit
import Combine
import Foundation

struct CommerceConfiguration: Decodable {
    let siteURL: URL
    let distribution: String
    let enforceLicensing: Bool
    let donationURL: URL?
    static var bundled: Self? {
        guard let url = Bundle.main.url(forResource: "Commerce", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

private struct RemoteUpdates: Decodable {
    var donation_url: URL?
    var latest_version: String?
    var update_url: URL?
}

// Kept under its original type name to preserve existing model bindings.
// This client only checks for updates. Access never depends on a server response.
@MainActor final class LicenseManager: ObservableObject {
    @Published private(set) var availableVersion: String?
    @Published private var remoteDonationURL: URL?
    private(set) var updateURL: URL?
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" }
    let configuration: CommerceConfiguration?
    private var lastAttempt = Date.distantPast
    init(configuration: CommerceConfiguration? = .bundled) { self.configuration = configuration }
    var donationURL: URL? {
        guard let url = remoteDonationURL ?? configuration?.donationURL,
              url.scheme == "https", url.host == "ko-fi.com", url.user == nil, url.password == nil,
              url.port == nil, url.path != "/", !url.path.isEmpty else { return nil }
        return url
    }
    private func fetchConfiguration() async throws {
        guard let site = configuration?.siteURL, site.scheme == "https" else { return }
        let request = URLRequest(url: site.appendingPathComponent("api/config"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count < 65536 else { return }
        let value = try JSONDecoder().decode(RemoteUpdates.self, from: data)
        remoteDonationURL = value.donation_url
        if let version = value.latest_version, version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil,
           version.compare(Self.currentVersion, options: .numeric) == .orderedDescending,
           let url = value.update_url, url.scheme == "https", url.host == "github.com",
           url.user == nil, url.password == nil,
           url.path.hasPrefix("/BrunoBacelar/agent-sentinel-releases/releases/") {
            availableVersion = version; updateURL = url
        } else { availableVersion = nil; updateURL = nil }
    }
    func tick() {
        guard Date().timeIntervalSince(lastAttempt) >= 3600 else { return }
        lastAttempt = Date()
        Task { try? await fetchConfiguration() }
    }
    func openUpdate() { if let updateURL { NSWorkspace.shared.open(updateURL) } }
    func openDonation() { if let donationURL { NSWorkspace.shared.open(donationURL) } }
}
