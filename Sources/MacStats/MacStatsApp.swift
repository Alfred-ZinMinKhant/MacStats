import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even when run as a bare binary.
        if CommandLine.arguments.contains("--login-off") { LoginItem.debugOff(); exit(0) }
        if CommandLine.arguments.contains("--login-debug") { LoginItem.debug(); exit(0) }
        NSApp.setActivationPolicy(.accessory)
        if !CommandLine.arguments.contains("--dump"), !CommandLine.arguments.contains("--snapshot") {
            LoginItem.enableOnFirstLaunch()
            LoginItem.followBundleIfMoved()
        }
    }
}

extension StatsStore {
    /// `MacStats --snapshot DIR` renders every tab to PNG (for checking the layout headlessly).
    func snapshotAndExit(to dir: String) {
        snapshotMode = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            for tab in Tab.allCases {
                let view = StatsView(store: self, initialTab: tab)
                    .background(Color(white: 0.16))
                    .environment(\.colorScheme, .dark)
                let r = ImageRenderer(content: view)
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/\(tab.rawValue.lowercased()).png"))
                }
            }
            exit(0)
        }
    }

    /// `MacStats --dump` prints one sample to stdout and exits (for verification).
    func dumpAndExit() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            self.dump(); exit(0)
        }
    }
}

@main
struct MacStatsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = StatsStore()

    init() {
        if CommandLine.arguments.contains("--dump") { _store.wrappedValue.dumpAndExit() }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            _store.wrappedValue.snapshotAndExit(to: CommandLine.arguments[i + 1])
        }
    }

    var body: some Scene {
        MenuBarExtra {
            StatsView(store: store)
        } label: {
            Text(store.menuBarTitle).monospacedDigit()
        }
        .menuBarExtraStyle(.window)
    }
}
