import AppKit
import SwiftUI

enum SentinelGlass {
    static let dashboardSize = NSSize(width: 382, height: 604)
    static let accent = Color(red: 0.98, green: 0.65, blue: 0.43)
    /// Not available on every supported macOS version.
    static let restingEye = NSImage(systemSymbolName: "eye.half.closed", accessibilityDescription: nil) == nil ? "eye" : "eye.half.closed"
    static let safe = Color(red: 0.50, green: 0.84, blue: 0.63)
    static let secondary = Color.white.opacity(0.75)
    static var backdrop: some View {
        LinearGradient(colors: [.white.opacity(0.035), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(Color(red: 0.055, green: 0.06, blue: 0.08).opacity(0.78))
    }

    @MainActor static func host<Content: View>(_ content: Content, size: NSSize) -> NSViewController {
        let host = NSHostingController(rootView: content.preferredColorScheme(.dark).tint(accent))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor
        let container = NSViewController()
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.style = .regular
            glass.cornerRadius = 26
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.tintColor = NSColor.black.withAlphaComponent(0.18)
            glass.contentView = host.view
            container.view = glass
        } else {
            let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            glass.material = .hudWindow
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 26
            glass.layer?.masksToBounds = true
            host.view.frame = glass.bounds
            host.view.autoresizingMask = [.width, .height]
            glass.addSubview(host.view)
            container.view = glass
        }
        container.addChild(host)
        return container
    }
}

struct SentinelIcon: View {
    var size: CGFloat = 44
    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: url) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else { Image(systemName: "eye").resizable().scaledToFit().padding(8) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct GlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
            .background(Color.white.opacity(configuration.isPressed ? 0.17 : 0.07), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.16), lineWidth: 0.7))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

struct GlassSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(SentinelGlass.secondary)
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.07), lineWidth: 0.7))
        }
    }
}

struct GlassDashboard: View {
    @ObservedObject var model: WatchModel
    var openSettings: () -> Void
    var quit: () -> Void
    @State private var showingSessions = false
    private var l: Localizer { model.l }
    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 10) {
                SentinelIcon(size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Agent Sentinel").font(.system(size: 18, weight: .semibold, design: .rounded))
                    Text(l.text("about.panelSubtitle")).font(.system(size: 11)).foregroundStyle(SentinelGlass.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: model.onBattery ? "battery.75percent" : "battery.100percent.bolt")
                    .foregroundStyle(SentinelGlass.secondary)
            }
            HStack {
                Text(l.text("glass.protection")).font(.system(size: 13))
                Spacer()
                HStack(spacing: 3) {
                    mode(l.text("glass.automatic"), selected: !model.isPaused && model.automatic) { model.resumeAutomatic() }
                    mode(l.text("glass.paused"), selected: model.isPaused) { model.pause(minutes: 30) }
                }.padding(3).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
            }
            Button { showingSessions.toggle() } label: {
                VStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 27, weight: .light))
                        .foregroundStyle(tone).frame(width: 54, height: 54)
                        .background(tone.opacity(0.1), in: Circle())
                        .overlay(Circle().stroke(tone.opacity(0.4), lineWidth: 1))
                    Text(model.outlookTitle)
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                    HStack(spacing: 6) {
                        Text(model.outlookDetail).multilineTextAlignment(.center)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.font(.system(size: 11)).foregroundStyle(SentinelGlass.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(14).frame(maxWidth: .infinity)
                    .background(.black.opacity(0.19), in: RoundedRectangle(cornerRadius: 18))
                .contentShape(RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain)
                .accessibilityLabel(model.outlookTitle + ", " + model.outlookDetail + ", " + l.text("sessions.title"))
                .popover(isPresented: $showingSessions, arrowEdge: .bottom) { sessionsList }
            if model.canResolveRisk {
                Button { model.resolveRisk() } label: {
                    Text(l.text("outlook.resolve")).font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .foregroundStyle(Color(red: 0.25, green: 0.14, blue: 0.01))
                        .background(SentinelGlass.accent, in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            VStack(spacing: 7) {
                row(l.text("outlook.lidRow"), lidText, tone: model.outlook == .safe ? SentinelGlass.safe : .white)
                row(l.text("battery.row"), model.batteryText)
                row(l.text("network.row"), l.text(model.hotspot.enabled ? model.hotspot.statusKey : model.networkKind))
            }
            Divider().overlay(.white.opacity(0.08))
            control(l.text("glass.followAgents"), icon: "square.stack.3d.up", value: $model.automatic)
            control(l.text("lid.enable"), icon: "laptopcomputer", value: $model.closedLidEnabled)
            control(l.text("glass.hotspot"), icon: "wifi", value: Binding(get: { model.hotspot.enabled }, set: { model.hotspot.enabled = $0 }))
            Button { model.sleepDisplays() } label: {
                Label(l.text(model.preparingDisplaySleep ? "display.preparing" : "display.sleep"), systemImage: "display")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(GlassButtonStyle()).disabled(model.preparingDisplaySleep)
            if let key = model.displaySleepErrorKey {
                Text(l.text(key)).font(.system(size: 10)).foregroundStyle(SentinelGlass.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Divider().overlay(.white.opacity(0.08))
            HStack {
                Button(action: openSettings) { Label(l.text("settings.title"), systemImage: "slider.horizontal.3") }
                Spacer()
                Text(l.language.resolvedCode.prefix(2).uppercased()).font(.system(size: 11)).foregroundStyle(SentinelGlass.secondary)
                Button(action: quit) { Image(systemName: "power") }.help(l.text("action.quit")).accessibilityLabel(l.text("action.quit"))
            }.buttonStyle(GlassButtonStyle())
        }.padding(20).frame(width: SentinelGlass.dashboardSize.width, height: SentinelGlass.dashboardSize.height)
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            .foregroundStyle(.white).tint(SentinelGlass.accent).preferredColorScheme(.dark)
            .environment(\.locale, l.locale)
            .background(SentinelGlass.backdrop).clipShape(RoundedRectangle(cornerRadius: 26))
    }
    private var sessionsList: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l.text("sessions.title")).font(.system(size: 11, weight: .semibold))
                .tracking(1.1).foregroundStyle(SentinelGlass.secondary)
            if model.sessions.isEmpty {
                Text(l.text("empty.title")).font(.system(size: 12))
                Text(l.text("empty.body")).font(.caption).foregroundStyle(SentinelGlass.secondary)
            }
            ForEach(model.sessions) { session in
                HStack(spacing: 10) {
                    Image(systemName: "terminal").frame(width: 28, height: 28)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    Text(session.agent).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(model.stateText(session))
                        .font(.system(size: 11)).foregroundStyle(SentinelGlass.secondary)
                }.font(.system(size: 12))
            }
        }.padding(20).frame(width: 340, alignment: .leading)
            .foregroundStyle(.white).preferredColorScheme(.dark)
            .environment(\.locale, l.locale).background(SentinelGlass.backdrop)
    }

    private var symbol: String {
        switch model.outlook {
        case .atRisk: return "exclamationmark.triangle"
        case .suspended: return "eye.slash"
        case .resting: return SentinelGlass.restingEye
        default: return "eye"
        }
    }
    private var tone: Color {
        switch model.outlook {
        case .safe: return SentinelGlass.safe
        case .resting, .suspended: return SentinelGlass.secondary
        default: return SentinelGlass.accent
        }
    }
    private var lidText: String {
        guard model.closedLidEnabled else { return l.text("lid.row.off") }
        switch model.outlook {
        case .safe: return l.text(model.lid.state == .external ? "lid.external" : "lid.row.safe")
        case .atRisk: return l.text("lid.row.risk")
        default:
            if model.sleepBlocked { return l.text("lid.row.blocked") }
            return l.text(model.lid.state == .ready || model.lid.state == .holding ? "lid.row.ready" : model.lid.statusKey)
        }
    }
    private func row(_ title: String, _ value: String, tone: Color = .white) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(SentinelGlass.secondary)
            Spacer(minLength: 0)
            Text(value).foregroundStyle(tone).multilineTextAlignment(.trailing).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
    private func control(_ title: String, icon: String, value: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer(minLength: 8)
            Toggle(title, isOn: value).labelsHidden()
        }.frame(maxWidth: .infinity)
    }
    private func mode(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).padding(.vertical, 7)
                .contentShape(Rectangle())
                .background(selected ? SentinelGlass.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? SentinelGlass.accent.opacity(0.6) : .clear, lineWidth: 0.7))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct GlassTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).padding(.horizontal, 11).padding(.vertical, 9)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.13), lineWidth: 0.7))
    }
}
