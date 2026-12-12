import Testing
@testable import AgentSentinelCore
struct WiFiOriginTests {
    @Test func movingBetweenNetworksReplacesTheOldPreference() {
        #expect(WiFiOriginPolicy.origin(currentSSID: "Office", hotspotSSID: "Phone", previous: "Home") == "Office")
        #expect(WiFiOriginPolicy.origin(currentSSID: "Home", hotspotSSID: "Phone", previous: "Office") == "Home")
        #expect(WiFiOriginPolicy.origin(currentSSID: "Office", hotspotSSID: "Phone", previous: "") == "Office")
    }
    @Test func hotspotAndTemporaryDisconnectPreserveTheReturnNetwork() {
        for ssid in [nil, "", "Phone"] as [String?] {
            #expect(WiFiOriginPolicy.origin(currentSSID: ssid, hotspotSSID: "Phone", previous: "Office") == "Office")
        }
        #expect(WiFiOriginPolicy.origin(currentSSID: "Phone", hotspotSSID: "Phone", previous: "") == "")
    }
}
