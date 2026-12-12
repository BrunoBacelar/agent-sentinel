import Foundation

/// Learn the user's current Wi-Fi, but never replace the return network with
/// the backup hotspot or erase it when macOS momentarily reports no SSID.
public enum WiFiOriginPolicy {
    public static func origin(currentSSID: String?, hotspotSSID: String, previous: String) -> String {
        guard let currentSSID, !currentSSID.isEmpty, currentSSID != hotspotSSID else { return previous }
        return currentSSID
    }
}
