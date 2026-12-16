import Foundation
@preconcurrency import UserNotifications

/// Posts a notification when memory pressure turns Critical or the Mac starts thermal
/// throttling. Fires once per episode: it re-arms only after the state recovers.
@MainActor
/// Without a delegate macOS hides banners while the app counts as frontmost, which a menu bar
/// app does whenever its popover is open. Always present them.
@preconcurrency final class AlwaysPresent: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlwaysPresent()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}

final class AlertManager {
    private var pressureAlerted = false
    private var thermalAlerted = false
    private let deliver: (String, String, String) -> Void

    /// `deliver` is injectable so the once-per-episode logic can be tested without notifications.
    init(deliver: ((String, String, String) -> Void)? = nil) {
        if let deliver {
            self.deliver = deliver
            return
        }
        // UNUserNotificationCenter needs a real app bundle; skip for the bare debug binary.
        let enabled = Bundle.main.bundleIdentifier != nil
            && !CommandLine.arguments.contains("--dump") && !CommandLine.arguments.contains("--screenshots")
            && !CommandLine.arguments.contains("--snapshot")
        if enabled {
            UNUserNotificationCenter.current().delegate = AlwaysPresent.shared
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        self.deliver = { id, title, body in
            guard enabled else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// `MacStats --test-alert`: report the notification permission and post one test notification.
    static func sendTest() {
        let center = UNUserNotificationCenter.current()
        center.delegate = AlwaysPresent.shared
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            center.getNotificationSettings { settings in
                print("authorization status:", settings.authorizationStatus.rawValue, "(0 notDetermined, 1 denied, 2 authorized, 3 provisional)")
                print("alert setting:", settings.alertSetting.rawValue, "(0 notSupported, 1 disabled, 2 enabled)", "granted:", granted, "error:", error.map { "\($0)" } ?? "none")
                let content = UNMutableNotificationContent()
                content.title = "MacStats test alert"
                content.body = "If you can read this, alerts for memory pressure and throttling will reach you."
                content.sound = .default
                center.add(UNNotificationRequest(identifier: "test", content: content, trigger: nil)) { err in
                    print("post:", err.map { "\($0)" } ?? "ok")
                    exit(0)
                }
            }
        }
    }

    func update(pressure: Pressure, thermal: ProcessInfo.ThermalState) {
        let hotNow = thermal == .serious || thermal == .critical
        if pressure == .critical, !pressureAlerted {
            post(id: "pressure", title: "Memory pressure is critical",
                 body: "macOS is running out of memory. Close heavy apps (check Top Memory in MacStats).")
        }
        pressureAlerted = pressure == .critical

        if hotNow, !thermalAlerted {
            post(id: "thermal", title: "Mac is thermal throttling",
                 body: "It is slowing itself down to cool off. Builds and indexing will be slower.")
        }
        thermalAlerted = hotNow
    }

    private func post(id: String, title: String, body: String) {
        deliver(id, title, body)
    }
}
