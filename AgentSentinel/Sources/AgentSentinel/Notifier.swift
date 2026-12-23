import Foundation
import OSLog
import UserNotifications

/// System notifications for the two moments the owner must know about: before closing
/// the lid without protection, and after the Mac slept with agents at work.
@MainActor final class Notifier {
    private var center: UNUserNotificationCenter? {
        // The notification centre requires a real bundle and would crash a bare executable.
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }
    private let logger = Logger(subsystem: "local.agentsentinel.app", category: "Notifier")

    func requestPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { [logger] granted, error in
            logger.notice("authorized=\(granted, privacy: .public) error=\(error?.localizedDescription ?? "none", privacy: .public)")
        }
    }
    func show(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { [logger] error in
            if let error { logger.error("Notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }
    func clear(id: String) { center?.removeDeliveredNotifications(withIdentifiers: [id]) }
}
