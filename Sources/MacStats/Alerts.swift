import Foundation
import UserNotifications

/// Posts a notification when memory pressure turns Critical or the Mac starts thermal
/// throttling. Fires once per episode: it re-arms only after the state recovers.
@MainActor
final class AlertManager {
    private var pressureAlerted = false
    private var thermalAlerted = false
    private let enabled: Bool

    init() {
        // UNUserNotificationCenter needs a real app bundle; skip for the bare debug binary.
        enabled = Bundle.main.bundleIdentifier != nil && !CommandLine.arguments.contains("--dump")
        if enabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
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
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
