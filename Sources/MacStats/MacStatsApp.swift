import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even when run as a bare binary.
        if CommandLine.arguments.contains("--test-alert") { AlertManager.sendTest(); return }
        if CommandLine.arguments.contains("--login-off") { LoginItem.debugOff(); exit(0) }
        if CommandLine.arguments.contains("--login-debug") { LoginItem.debug(); exit(0) }
        NSApp.setActivationPolicy(.accessory)
        if !CommandLine.arguments.contains("--dump"), !CommandLine.arguments.contains("--snapshot"), !CommandLine.arguments.contains("--screenshots") {
            LoginItem.enableOnFirstLaunch()
            LoginItem.followBundleIfMoved()
        }
    }
}

extension StatsStore {
    /// `MacStats --screenshots DIR` shows the real popover content in a window (real controls) and
    /// saves each tab as a PNG. Unlike --snapshot this needs no screen-recording permission.
    func screenshotsAndExit(to dir: String) {
        forceFull = true
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 340, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.14, alpha: 1)
        var index = 0
        func shoot() {
            guard index < Tab.allCases.count else { exit(0) }
            let tab = Tab.allCases[index]
            let host = NSHostingView(rootView: StatsView(store: self, initialTab: tab)
                .background(Color(white: 0.14))
                .environment(\.colorScheme, .dark))
            host.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            let size = host.fittingSize
            window.setContentSize(size)
            window.orderFrontRegardless()
            // Give SwiftUI a moment to lay out and draw before reading the pixels.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    // The capture is transparent where the window background would be; put it on the dark fill.
                    let out = NSImage(size: host.bounds.size)
                    out.lockFocus()
                    NSColor(white: 0.14, alpha: 1).setFill()
                    NSRect(origin: .zero, size: host.bounds.size).fill()
                    rep.draw(in: NSRect(origin: .zero, size: host.bounds.size))
                    out.unlockFocus()
                    if let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: "\(dir)/\(tab.rawValue.lowercased()).png"))
                    }
                }
                index += 1
                shoot()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { shoot() }
    }

    /// `MacStats --snapshot DIR` renders every tab to PNG (for checking the layout headlessly).
    func snapshotAndExit(to dir: String) {
        forceFull = true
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
        forceFull = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            self.dump(); exit(0)
        }
    }
}

struct TitleLabel: View {
    @ObservedObject var model: TitleModel
    var body: some View { Text(model.text).monospacedDigit() }
}

@main
struct MacStatsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // @State, not @StateObject: the App must not re-evaluate on every store update.
    // Views that show live data observe the store themselves.
    @State private var store = StatsStore()

    init() {
        if CommandLine.arguments.contains("--dump") { _store.wrappedValue.dumpAndExit() }
        if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), i + 1 < CommandLine.arguments.count {
            _store.wrappedValue.screenshotsAndExit(to: CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            _store.wrappedValue.snapshotAndExit(to: CommandLine.arguments[i + 1])
        }
    }

    var body: some Scene {
        MenuBarExtra {
            StatsView(store: store)
        } label: {
            TitleLabel(model: store.title)
        }
        .menuBarExtraStyle(.window)
    }
}
