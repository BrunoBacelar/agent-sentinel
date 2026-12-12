import SwiftUI

struct LicenseView: View {
    @ObservedObject var license: LicenseManager
    let l: Localizer
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassSection(title: l.text("support.freeTitle")) {
                Label(l.text("support.free"), systemImage: "checkmark.seal")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(SentinelGlass.accent)
                Text(l.text("support.freeBody")).foregroundStyle(SentinelGlass.secondary)
            }
            GlassSection(title: l.text("support.title")) {
                Text(l.text("support.body")).foregroundStyle(SentinelGlass.secondary)
                if license.donationURL != nil {
                    Button(l.text("support.donate")) { license.openDonation() }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
