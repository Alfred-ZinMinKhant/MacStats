import ServiceManagement
import Foundation

/// Launch-at-login via SMAppService (shows up in System Settings, General, Login Items).
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    private static let pathKey = "loginItemPath"

    private static let wantedKey = "loginItemWanted"

    static func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: wantedKey)
        do {
            if on {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(Bundle.main.bundlePath, forKey: pathKey)
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("MacStats: login item change failed: \(error)")
        }
    }

    /// Turn it on once, the first time the bundled app runs. After that the user's toggle wins.
    static func enableOnFirstLaunch() {
        let path = Bundle.main.bundlePath
        guard Bundle.main.bundleIdentifier != nil,
              path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else { return }
        let key = "didConfigureLoginItem"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        set(true)
    }
}

extension LoginItem {
    /// `MacStats --login-debug`: print status, try to register, print the result.
    static func debugOff() {
        do { try SMAppService.mainApp.unregister(); print("unregister: ok") } catch { print("unregister error:", error) }
        print("status after:", SMAppService.mainApp.status.rawValue)
    }

    static func debug() {
        print("status before:", SMAppService.mainApp.status.rawValue, "(0 notRegistered, 1 enabled, 2 requiresApproval, 3 notFound)")
        do { try SMAppService.mainApp.register(); print("register: ok") } catch { print("register error:", error) }
        print("status after:", SMAppService.mainApp.status.rawValue)
    }

    /// macOS ties the registration to the app's path. If the app moved or was reinstalled
    /// (build/ -> /Applications), re-register so login launches the copy that exists.
    /// Defaults to wanted, since the first launch turned it on; an explicit "off" in the footer wins.
    static func followBundleIfMoved() {
        // Only an installed copy may change the registration; a copy run from build/ must not touch it.
        let path = Bundle.main.bundlePath
        guard Bundle.main.bundleIdentifier != nil,
              path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else { return }
        let wanted = UserDefaults.standard.object(forKey: "loginItemWanted") as? Bool ?? true
        guard wanted else { return }
        if isEnabled, UserDefaults.standard.string(forKey: "loginItemPath") == Bundle.main.bundlePath { return }
        try? SMAppService.mainApp.unregister()
        set(true)
    }
}
