import Foundation

/// Learn the user's current Wi-Fi, but never replace the return network with
/// the backup hotspot or erase it when macOS momentarily reports no SSID.
public enum WiFiOriginPolicy {
    /// `hotspotSettled` is false while the hotspot name may still be half typed:
    /// comparing against it would learn the hotspot itself as the return network.
    public static func origin(currentSSID: String?, hotspotSSID: String, previous: String, hotspotSettled: Bool = true) -> String {
        guard hotspotSettled else { return previous }
        let kept = matches(previous, hotspotSSID) ? "" : previous
        guard let currentSSID, !currentSSID.isEmpty, !matches(currentSSID, hotspotSSID) else { return kept }
        return currentSSID
    }

    /// iPhone names use a curly apostrophe and sometimes a non-breaking space; people type the plain ones.
    public static func canonical(_ ssid: String) -> String {
        String(ssid.map { "’‘ʼ´`".contains($0) ? "'" : $0.isWhitespace ? " " : $0 }).trimmingCharacters(in: .whitespaces)
    }

    public static func matches(_ first: String?, _ second: String?) -> Bool {
        guard let first, let second else { return false }
        let name = canonical(first)
        return !name.isEmpty && name == canonical(second)
    }
}
