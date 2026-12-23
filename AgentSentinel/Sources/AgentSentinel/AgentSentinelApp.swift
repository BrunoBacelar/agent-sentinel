import AppKit
import SwiftUI
import AgentSentinelCore
import ServiceManagement
import Combine
import OSLog

final class SentinelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

@MainActor final class SentinelAppDelegate: NSObject, NSApplicationDelegate {
    var model: WatchModel?
    private var setupWindow: NSWindow?
    private var panel: SentinelPanel?
    private var item: NSStatusItem?
    private var observation: AnyCancellable?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model else { return }
        AppPresence().recordLaunch()
        openAtLogin()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        observation = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateItem() }
        }
        updateItem()
        let panel = SentinelPanel(contentRect: NSRect(origin: .zero, size: SentinelGlass.dashboardSize), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "Agent Sentinel"
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.level = .popUpMenu; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = SentinelGlass.host(GlassDashboard(model: model, openSettings: { [weak self] in self?.showSettings() }, quit: { [weak self] in self?.requestQuit() }), size: SentinelGlass.dashboardSize)
        self.panel = panel
        if CommandLine.arguments.contains("--open-settings") { showSettings() }
        if CommandLine.arguments.contains("--visual-review") { showPanel(centered: true) }
    }
    /// Protection that depends on remembering to open the app is not protection.
    /// Asked only once: an item the user switched off or removed in System Settings is left alone.
    private func openAtLogin() {
        let key = "openAtLoginRegistered"
        guard ProcessInfo.processInfo.environment["AGENT_SENTINEL_TEST_SUITE"] == nil,
              Bundle.main.isInstalled, !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            if ![.enabled, .requiresApproval].contains(SMAppService.mainApp.status) { try SMAppService.mainApp.register() }
            UserDefaults.standard.set(true, forKey: key)
        }
        catch { Logger(subsystem: "local.agentsentinel.app", category: "Lifecycle").error("Login item failed: \(error.localizedDescription, privacy: .public)") }
    }
    /// The eye says whether the lid can be closed, without opening the panel.
    private var shownOutlook: Outlook?
    private func updateItem() {
        guard let model, let button = item?.button else { return }
        let tip = "Agent Sentinel: " + model.outlookTitle + ". " + model.reasonText()
        if button.toolTip != tip { button.toolTip = tip; button.setAccessibilityLabel(tip) }
        guard model.outlook != shownOutlook else { return }
        shownOutlook = model.outlook
        var symbol = "eye", dimmed = false, warning = false
        switch model.outlook {
        case .atRisk: symbol = "eye.trianglebadge.exclamationmark"; warning = true
        case .resting: symbol = SentinelGlass.restingEye; dimmed = true
        case .suspended: symbol = "eye.slash"; dimmed = true
        // The plain open eye is kept for one meaning: the lid can be closed.
        case .preparing, .awakeLidOpen: dimmed = true
        case .safe: break
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = dimmed
        button.contentTintColor = warning ? .systemOrange : nil
        button.attributedTitle = NSAttributedString(string: warning ? " " + model.l.text("outlook.lid") : "",
            attributes: [.foregroundColor: NSColor.systemOrange, .font: NSFont.menuBarFont(ofSize: 12)])
    }
    /// Quitting is confirmed because the hooks then stop reopening the app.
    func requestQuit() {
        guard let model else { NSApp.terminate(nil); return }
        panel?.orderOut(nil)
        let alert = NSAlert()
        alert.messageText = model.l.text("quit.title"); alert.informativeText = model.l.text("quit.body")
        alert.addButton(withTitle: model.l.text("quit.cancel")); alert.addButton(withTitle: model.l.text("action.quit"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        AppPresence().recordUserQuit()
        NSApp.terminate(nil)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.releaseAll()
        // Give the release time to reach the service; otherwise it waits for the lease to expire.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func closeWindows() { panel?.orderOut(nil); setupWindow?.orderOut(nil) }
    @objc private func togglePanel() {
        if panel?.isVisible == true { panel?.orderOut(nil) } else { showPanel() }
    }
    private func showPanel(centered: Bool = false) {
        guard let panel else { return }
        if centered { panel.center() }
        else if let button = item?.button, let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = window.screen ?? NSScreen.main!
            let bounds = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: min(max(anchor.midX - panel.frame.width / 2, bounds.minX + 8), bounds.maxX - panel.frame.width - 8), y: max(bounds.minY + 8, anchor.minY - panel.frame.height - 8)))
        }
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }
    func showSettings() {
        panel?.orderOut(nil)
        guard let model else { return }
        if let window = setupWindow { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let size = NSSize(width: 720, height: 670)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Agent Sentinel"
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.appearance = NSAppearance(named: .darkAqua); window.isReleasedWhenClosed = false
        window.contentViewController = SentinelGlass.host(PreferencesView(model: model).environment(\.locale, model.l.locale), size: size)
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        setupWindow = window; window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationDidResignActive(_ notification: Notification) {
        if !CommandLine.arguments.contains("--visual-review") { panel?.orderOut(nil) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return false }
}

extension Bundle {
    var isInstalled: Bool { bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().path == "/Applications" }
}

@main struct AgentSentinelApp: App {
    @NSApplicationDelegateAdaptor(SentinelAppDelegate.self) private var delegate
    @StateObject private var model: WatchModel

    init() {
        if CommandLine.arguments.contains("--service-status") || CommandLine.arguments.contains("--register-service") {
            let service = SMAppService.daemon(plistName: HelperIdentity.plist)
            if CommandLine.arguments.contains("--register-service") {
                do {
                    if service.status != .enabled && service.status != .requiresApproval { try service.register() }
                    UserDefaults.standard.set(true, forKey: "closedLidEnabled")
                } catch { fputs("Service registration failed: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            switch service.status {
            case .enabled: print("enabled")
            case .requiresApproval: print("requires-approval")
            case .notRegistered: print("not-registered")
            case .notFound: print("not-found")
            @unknown default: print("unknown")
            }
            exit(0)
        }
        if CommandLine.arguments.contains("--smoke-test") {
            let languages: [AppLanguage] = [.portuguese, .english, .spanish]
            for language in languages {
                let l = Localizer(language: language)
                guard l.text("status.ready") != "status.ready", l.text("settings.title") != "settings.title", l.text("support.title") != "support.title", l.text("support.freeBody") != "support.freeBody" else { exit(1) }
                print("\(language.rawValue): \(l.text("status.ready")) / \(l.text("settings.title"))")
            }
            exit(0)
        }
        // Two copies would take events from each other's inbox.
        if ProcessInfo.processInfo.environment["AGENT_SENTINEL_TEST_SUITE"] == nil, let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) { exit(0) }
        let testDefaults = ProcessInfo.processInfo.environment["AGENT_SENTINEL_TEST_SUITE"].flatMap(UserDefaults.init(suiteName:))
        let model = WatchModel(defaults: testDefaults ?? .standard)
        _model = StateObject(wrappedValue: model)
        delegate.model = model
    }

    var body: some Scene {
        // A Settings scene opens its window on every launch, which now happens unattended at login.
        // The app draws its own windows; this scene only provides the menus.
        MenuBarExtra("Agent Sentinel", isInserted: .constant(false)) { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(model.l.text("settings.title")) { delegate.showSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
                // Cmd+Q in Settings means "I am done here", not "stop protecting my agents".
                CommandGroup(replacing: .appTermination) {
                    Button(model.l.text("action.close")) { delegate.closeWindows() }
                        .keyboardShortcut("q", modifiers: .command)
                }
            }
    }
}

struct PreferencesView: View {
    @ObservedObject var model: WatchModel
    @State private var tab = "general"
    private var l: Localizer { model.l }

    private let tabs: [(String, String, String)] = [
        ("general", "settings.general", "slider.horizontal.3"),
        ("agents", "settings.agents", "square.stack.3d.up"),
        ("connection", "settings.connection", "wifi"),
        ("activity", "settings.activity", "clock"),
        ("license", "support.title", "heart"),
        ("about", "settings.about", "info.circle")
    ]
    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 12) {
                SentinelIcon(size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Agent Sentinel").font(.system(size: 23, weight: .semibold, design: .rounded))
                    Text(l.text("about.panelSubtitle")).font(.system(size: 12)).foregroundStyle(SentinelGlass.secondary)
                }
                Spacer()
                Text(LicenseManager.currentVersion).font(.system(size: 10, weight: .medium)).tracking(0.7)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.06), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 0.7))
            }
            if let version = model.license.availableVersion {
                HStack {
                    Text(l.format("update.available", version))
                    Spacer()
                    Button(l.text("update.open")) { model.license.openUpdate() }
                }.font(.callout)
            }
            HStack(spacing: 5) {
                ForEach(tabs, id: \.0) { item in
                    Button { tab = item.0 } label: {
                        Label(l.text(item.1), systemImage: item.2)
                            .font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                            .foregroundStyle(tab == item.0 ? SentinelGlass.accent : SentinelGlass.secondary)
                            .background(tab == item.0 ? SentinelGlass.accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(tab == item.0 ? SentinelGlass.accent.opacity(0.5) : .clear, lineWidth: 0.7))
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == item.0 ? .isSelected : [])
                }
            }.padding(4).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
            Group {
                switch tab {
                case "agents": integrations
                case "connection": connection
                case "activity": activity
                case "license": LicenseView(license: model.license, l: l)
                case "about": about
                default: general
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.padding(.horizontal, 26).padding(.bottom, 24).padding(.top, 36)
            .frame(width: 720, height: 670).foregroundStyle(.white).font(.system(size: 13))
            .tint(SentinelGlass.accent).preferredColorScheme(.dark)
            .buttonStyle(GlassButtonStyle()).toggleStyle(.switch).controlSize(.small)
            .background(SentinelGlass.backdrop).clipShape(RoundedRectangle(cornerRadius: 26))
    }

    private var general: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 22) {
            GlassSection(title: l.text("settings.general")) {
                HStack {
                    Text(l.text("language.title")); Spacer()
                    Picker(l.text("language.title"), selection: $model.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language == .system ? l.text("language.system") : language.nativeName).tag(language)
                        }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 225)
                }
                HStack {
                    Text(l.text("automatic.title")).fixedSize(horizontal: false, vertical: true); Spacer()
                    Toggle(l.text("automatic.title"), isOn: $model.automatic).labelsHidden()
                }
                Toggle(l.text("displayActivity.title"), isOn: $model.preventIdleLock)
                Text(l.text("displayActivity.body")).font(.caption).foregroundStyle(.secondary)
                if model.displayActivityFailed {
                    Text(l.text("displayActivity.error")).font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Text(l.text("waiting.title")); Spacer()
                    Picker(l.text("waiting.title"), selection: $model.waitingMinutes) {
                        ForEach([0, 1, 5, 10, 15, 30, 60], id: \.self) { minutes in Text(l.format("waiting.option", minutes)).tag(minutes) }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 145)
                }
                HStack {
                    Text(l.text("battery.title")); Spacer()
                    Picker(l.text("battery.title"), selection: $model.batteryFloor) {
                        ForEach([10, 20, 30, 40, 50], id: \.self) { value in Text("\(value)%").tag(value) }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 95)
                }
            }
            GlassSection(title: l.text("manual.title")) {
                Button(model.manualActive ? l.text("manual.stop") : l.text("manual.start")) { model.toggleManual() }
                Text(l.text("manual.body")).font(.caption).foregroundStyle(.secondary)
            }
            GlassSection(title: l.text("display.title")) {
                Button(model.preparingDisplaySleep ? l.text("display.preparing") : l.text("display.sleep")) { model.sleepDisplays() }
                    .disabled(model.preparingDisplaySleep)
                Text(l.text("display.body")).font(.caption).foregroundStyle(.secondary)
                if let key = model.displaySleepErrorKey { Text(l.text(key)).font(.caption).foregroundStyle(.orange) }
            }
            GlassSection(title: l.text("capabilities.title")) {
                Label(l.text("capabilities.idle"), systemImage: "checkmark.circle")
                HStack {
                    Text(l.text("lid.enable")); Spacer()
                    Toggle(l.text("lid.enable"), isOn: $model.closedLidEnabled).labelsHidden()
                }
                Text(l.text(model.lid.statusKey)).font(.caption).foregroundStyle(.secondary)
                if model.closedLidEnabled && !model.lid.available {
                    Button(l.text("lid.authorize")) { model.lid.register(); model.lid.approve() }
                }
                if model.lid.state == .limit {
                    Button(l.text("lid.continue")) { model.lid.confirmContinuation() }
                }
                if model.lid.available { Button(l.text("lid.unregister")) { model.closedLidEnabled = false; model.lid.unregister() } }
                if let error = model.lid.lastError { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Text(l.text("lid.explanation")).font(.caption).foregroundStyle(.secondary)
            }
          }.padding(.trailing, 4)
        }.scrollContentBackground(.hidden)
    }

    private var integrations: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text(l.text("integrations.title")).font(.title2)
                Text(l.text("integrations.body")).foregroundStyle(.secondary)
                Toggle(l.text("integrations.automatic"), isOn: $model.autoConfigureAgents)
                Button(l.text("integrations.scan")) { model.discoverAgents() }
                ForEach(model.agents) { agent in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.id.title).fontWeight(.medium)
                            Text(l.text(agent.configured ? "integrations.configured" : (agent.installed ? "integrations.detected" : "integrations.missing"))).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if agent.installed, !agent.configured { Button(l.text("integrations.configure")) { model.configureIntegration(agent.id) }.controlSize(.small) }
                        if agent.hasHooks { Button(l.text("integrations.remove")) { model.removeIntegration(agent.id) }.controlSize(.small) }
                    }.padding(16).background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                }
                Text(l.text("integrations.command")).font(.caption)
                Text("agent-sentinel run --agent Codex --reason \"Build\" -- /usr/bin/true")
                    .font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 12))
                Text(l.text("integrations.privacy")).font(.caption).foregroundStyle(.secondary)
                Text(l.text("integrations.trust")).font(.caption).foregroundStyle(.secondary)
                if let error = model.integrationError { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Button(l.text("integrations.folder")) { model.openEventFolder() }
            }.padding(12)
        }
    }

    private var connection: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            GlassSection(title: l.text("hotspot.title")) {
                HStack {
                    Text(l.text("hotspot.enable")).fixedSize(horizontal: false, vertical: true); Spacer()
                    Toggle(l.text("hotspot.enable"), isOn: Binding(get: { model.hotspot.enabled }, set: { model.hotspot.enabled = $0 })).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(l.text("hotspot.currentWiFi")).font(.system(size: 12)).foregroundStyle(SentinelGlass.secondary)
                    Text(model.hotspot.currentSSID ?? l.text("hotspot.noCurrentWiFi"))
                    Text(l.text("hotspot.followCurrent")).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(l.text("hotspot.ssid")).font(.system(size: 12)).foregroundStyle(SentinelGlass.secondary)
                    TextField(l.text("hotspot.ssid"), text: Binding(get: { model.hotspot.hotspotSSID }, set: { model.hotspot.hotspotSSID = $0 }))
                }
                HotspotPasswordView(coordinator: model.hotspot, l: l)
                HotspotPasswordView(coordinator: model.hotspot, l: l, primary: true)
                Text(l.text(model.hotspot.statusKey)).font(.caption).foregroundStyle(.secondary)
                if let error = model.hotspot.lastError { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Button(l.text("hotspot.retry")) { model.hotspot.retry() }
                Text(l.text("hotspot.explanation")).font(.caption).foregroundStyle(.secondary)
            }
          }.padding(.trailing, 4)
        }.scrollContentBackground(.hidden).textFieldStyle(GlassTextFieldStyle())
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l.text("settings.activity")).font(.title2)
            Text(l.text("activity.body")).font(.caption).foregroundStyle(.secondary)
            if model.activity.isEmpty { ContentUnavailableView(l.text("activity.empty"), systemImage: "clock") }
            else {
                List(Array(model.activity.enumerated()), id: \.offset) { _, event in
                    HStack {
                        Text(event.0.formatted(.dateTime.hour().minute().locale(l.locale))).foregroundStyle(.secondary)
                        Text(event.1)
                        Spacer()
                        Text(l.text("state.\(event.2.rawValue)"))
                    }.font(.caption).listRowBackground(Color.clear)
                }.scrollContentBackground(.hidden).listStyle(.plain)
            }
            if model.inboxFailed { Label(l.text("inbox.error"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }.padding(12)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 16) {
                SentinelIcon(size: 76)
                Text("Agent Sentinel").font(.system(size: 28, weight: .semibold, design: .rounded))
            }
            Text(l.format("about.version", LicenseManager.currentVersion)).foregroundStyle(.secondary)
            Text(l.text("about.body"))
            Divider()
            Label(l.text("support.freeTitle"), systemImage: "gift")
            Text(l.text("support.freeBody")).font(.callout).foregroundStyle(.secondary)
            Text(l.text("about.privacy")).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }.padding(20)
    }
}

private struct HotspotPasswordView: View {
    @ObservedObject var coordinator: HotspotCoordinator
    let l: Localizer
    var primary = false
    @State private var password = ""
    var body: some View {
        HStack {
            SecureField(l.text(primary ? "hotspot.primaryPassword" : "hotspot.password"), text: $password)
            Button(l.text("hotspot.save")) { coordinator.savePassword(password, primary: primary); password = "" }.disabled((primary ? coordinator.primarySSID : coordinator.hotspotSSID).isEmpty || password.isEmpty)
        }
    }
}
