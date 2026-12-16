import SwiftUI
import AppKit

// MARK: - Palette & helpers

private enum Palette {
    static let user = Color.blue
    static let system = Color.red
    static let app = Color.blue
    static let wired = Color.orange
    static let compressed = Color.pink
}

func usageColor(_ f: Double) -> Color { f < 0.7 ? .blue : (f < 0.9 ? .orange : .red) }
func heat(_ t: Double?) -> Color {
    guard let t else { return .secondary }
    return t < 60 ? .green : (t < 80 ? .orange : .red)
}

// MARK: - Small components

struct Ring: View {
    let fraction: Double
    let tint: Color
    let value: String
    let title: String

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: fraction)
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            .frame(width: 52, height: 52)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct Bar: View {
    let fraction: Double
    var tint: Color = .accentColor
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint).frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: height)
    }
}

/// Multi-colour bar for composition (memory, CPU split).
struct StackedBar: View {
    struct Segment: Identifiable { let id = UUID(); let fraction: Double; let color: Color }
    let segments: [Segment]
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1) {
                ForEach(segments) { s in
                    Rectangle().fill(s.color).frame(width: max(0, s.fraction) * g.size.width)
                }
                Spacer(minLength: 0)
            }
            .background(Color.secondary.opacity(0.18))
            .clipShape(Capsule())
        }
        .frame(height: 8)
    }
}

struct Sparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { g in
            let pts: [CGPoint] = values.enumerated().map { i, v in
                CGPoint(x: g.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
                        y: g.size.height * (1 - CGFloat(min(max(v, 0), 1))))
            }
            ZStack {
                Path { p in
                    guard let f = pts.first, let l = pts.last else { return }
                    p.move(to: CGPoint(x: f.x, y: g.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: l.x, y: g.size.height))
                }.fill(LinearGradient(colors: [Color.accentColor.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                Path { p in
                    for (i, pt) in pts.enumerated() { i == 0 ? p.move(to: pt) : p.addLine(to: pt) }
                }.stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
        .frame(height: 44)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || trailing != nil {
                HStack {
                    Text((title ?? "").uppercased())
                    Spacer()
                    if let trailing { Text(trailing).textCase(nil) }
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
    }
}

struct KV: View {
    let key: String
    let value: String
    var valueColor: Color = .primary
    var body: some View {
        HStack {
            Text(key).foregroundStyle(.secondary)
            Spacer()
            Text(value).foregroundStyle(valueColor).monospacedDigit()
        }
        .font(.system(size: 12))
    }
}

struct Legend: View {
    let color: Color
    let name: String
    let value: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

/// Row with a proportional bar behind it, so heavy processes stand out.
struct ProcessRow: View {
    let name: String
    let value: String
    let fraction: Double
    var body: some View {
        HStack {
            Text(name).lineLimit(1)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(alignment: .leading) {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.accentColor.opacity(0.18))
                    .frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
    }
}

/// Hands the popover's NSWindow to the store so it can tell whether anyone is looking at the data.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { onWindow(v.window) }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(v.window) }
    }
}

// MARK: - Main view

/// Set by `--snapshot`: ImageRenderer cannot draw AppKit-backed controls (ScrollView, Picker).
nonisolated(unsafe) var snapshotMode = false

enum Tab: String, CaseIterable, Identifiable {
    case overview = "Overview", processes = "Processes", dev = "Dev", sensors = "Sensors"
    var id: String { rawValue }
}

struct StatsView: View {
    @ObservedObject var store: StatsStore
    @State private var tab: Tab

    init(store: StatsStore, initialTab: Tab = .overview) {
        self.store = store
        _tab = State(initialValue: initialTab)
    }
    @State private var showAllPorts = false
    @State private var showRaw = false
    @State private var pendingKill: Int32?
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        VStack(spacing: 12) {
            header
            if snapshotMode {
                HStack { ForEach(Tab.allCases) { Text($0.rawValue).font(.system(size: 11, weight: $0 == tab ? .bold : .regular)).frame(maxWidth: .infinity) } }
                    .padding(4).background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.1)))
            } else {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if snapshotMode {
                tabContent.frame(height: 410, alignment: .top).clipped()
            } else {
                ScrollView(showsIndicators: false) { tabContent }.frame(height: 410)
            }

            footer
        }
        .padding(14)
        .frame(width: 340)
        .background(WindowReader { store.popoverWindow = $0 })
        .onAppear { store.refreshPorts(); pendingKill = nil; launchAtLogin = LoginItem.isEnabled }
        .onChange(of: showRaw) { _, on in store.wantRawSensors = on }
    }

    private var tabContent: some View {
        VStack(spacing: 10) {
            switch tab {
            case .overview: overview
            case .processes: processes
            case .dev: dev
            case .sensors: sensors
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            Ring(fraction: store.cpuSample.total, tint: usageColor(store.cpuSample.total),
                 value: Fmt.pct(store.cpuSample.total), title: "CPU")
            Ring(fraction: store.memory.fraction, tint: pressureColor,
                 value: Fmt.pct(store.memory.fraction), title: "RAM")
            Ring(fraction: (store.sensors.cpu ?? 0) / 100, tint: heat(store.sensors.cpu),
                 value: store.sensors.cpu.map { "\(Int($0.rounded()))°" } ?? "—", title: "TEMP")
            Ring(fraction: store.disk.fraction, tint: usageColor(store.disk.fraction),
                 value: Fmt.pct(store.disk.fraction), title: "DISK")
        }
    }

    // MARK: Tabs

    private var overview: some View {
        VStack(spacing: 10) {
            Card(title: "CPU", trailing: "Load " + String(format: "%.2f · %.2f · %.2f", store.load.0, store.load.1, store.load.2)) {
                Sparkline(values: store.cpuHistory)
                HStack(spacing: 3) {
                    ForEach(Array(store.cpuSample.cores.enumerated()), id: \.offset) { _, c in
                        Bar(fraction: c, tint: usageColor(c), height: 5)
                    }
                }
                HStack {
                    Legend(color: Palette.system, name: "System", value: Fmt.pct(store.cpuSample.system))
                    Spacer()
                    Legend(color: Palette.user, name: "User", value: Fmt.pct(store.cpuSample.user))
                    Spacer()
                    Legend(color: .gray, name: "Idle", value: Fmt.pct(store.cpuSample.idle))
                }
                if let e = store.cpuSample.efficiency, let p = store.cpuSample.performance {
                    KV(key: "Efficiency / Performance cores", value: "\(Fmt.pct(e)) / \(Fmt.pct(p))")
                }
            }
            Card(title: "Memory", trailing: "\(Fmt.bytes(store.memory.used)) of \(Fmt.bytes(store.memory.total))") {
                let t = Double(max(store.memory.total, 1))
                let app = Double(store.memory.used &- min(store.memory.used, store.memory.wired + store.memory.compressed))
                StackedBar(segments: [
                    .init(fraction: app / t, color: Palette.app),
                    .init(fraction: Double(store.memory.wired) / t, color: Palette.wired),
                    .init(fraction: Double(store.memory.compressed) / t, color: Palette.compressed),
                ])
                HStack {
                    Legend(color: Palette.app, name: "App", value: Fmt.bytes(UInt64(app)))
                    Spacer()
                    Legend(color: Palette.wired, name: "Wired", value: Fmt.bytes(store.memory.wired))
                    Spacer()
                    Legend(color: Palette.compressed, name: "Comp.", value: Fmt.bytes(store.memory.compressed))
                }
                KV(key: "Memory pressure", value: pressureText, valueColor: pressureColor)
                KV(key: "Swap used", value: Fmt.bytes(store.memory.swapUsed))
            }
            HStack(alignment: .top, spacing: 10) {
                Card(title: "Network") {
                    Label(Fmt.speed(store.down), systemImage: "arrow.down").font(.system(size: 12)).monospacedDigit()
                    Label(Fmt.speed(store.up), systemImage: "arrow.up").font(.system(size: 12)).monospacedDigit()
                }
                Card(title: "System") {
                    KV(key: "Thermal", value: thermalText, valueColor: thermalColor)
                    KV(key: "Uptime", value: Fmt.duration(store.uptime))
                    KV(key: "Disk free", value: Fmt.disk(store.disk.total &- min(store.disk.used, store.disk.total)))
                }
            }
        }
    }

    private var processes: some View {
        VStack(spacing: 10) {
            Card(title: "Top CPU", trailing: "% of one core") {
                let top = max(store.topCPU.first?.cpu ?? 1, 1)
                ForEach(store.topCPU) { g in
                    ProcessRow(name: label(g), value: String(format: "%.0f%%", g.cpu), fraction: g.cpu / top)
                }
                if store.topCPU.isEmpty { empty("Sampling…") }
            }
            Card(title: "Top memory", trailing: "includes compressed") {
                let top = Double(max(store.topMemory.first?.memory ?? 1, 1))
                ForEach(store.topMemory) { g in
                    ProcessRow(name: label(g), value: Fmt.bytes(g.memory), fraction: Double(g.memory) / top)
                }
                if store.topMemory.isEmpty { empty("Sampling…") }
            }
        }
    }

    private var dev: some View {
        let shown = store.ports.filter { showAllPorts || !$0.isNoise }
        return VStack(spacing: 10) {
            Card(title: "Listening ports", trailing: "\(shown.count)") {
                if shown.isEmpty { empty("Nothing listening") }
                ForEach(shown) { p in
                    HStack(spacing: 8) {
                        Button { copy("localhost:\(p.port)") } label: {
                            Text(":" + String(p.port)).monospacedDigit().fontWeight(.medium)
                        }
                        .buttonStyle(.plain)
                        .help("Copy localhost:\(p.port)")
                        Text(p.command).lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        Text("pid " + String(p.pid)).font(.system(size: 10)).foregroundStyle(.tertiary)
                        Button(pendingKill == p.pid ? "Kill?" : "Stop") {
                            if pendingKill == p.pid { store.kill(p); pendingKill = nil } else { pendingKill = p.pid }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)
                        .tint(pendingKill == p.pid ? .red : nil)
                        .help("Send the process a stop signal (click twice to confirm)")
                    }
                    .font(.system(size: 12))
                }
            }
            Toggle("Show system & ephemeral ports", isOn: $showAllPorts)
                .toggleStyle(.checkbox).font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            Text("Click a port to copy localhost:port.").font(.system(size: 10)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sensors: some View {
        VStack(spacing: 10) {
            Card(title: "Temperatures") {
                if !store.sensorsAvailable {
                    empty("SMC unavailable")
                } else {
                    let s = store.sensors
                    tempRow("CPU", s.cpu, note: s.cpuMax.map { "max \(Fmt.temp($0))" })
                    tempRow("GPU", s.gpu)
                    tempRow("SSD", s.ssd)
                    tempRow("Battery", s.battery)
                    tempRow("Wi-Fi", s.wifi)
                }
            }
            Card(title: "Fans") {
                if store.sensors.fans.isEmpty { empty("No fans (this Mac is fanless)") }
                ForEach(store.sensors.fans) { f in
                    let range = f.max - f.min
                    KV(key: "Fan \(f.id + 1)", value: "\(Int(f.rpm)) rpm")
                    Bar(fraction: range > 0 ? (f.rpm - f.min) / range : 0)
                }
            }
            if store.sensorsAvailable {
                DisclosureGroup("All sensors (\(store.sensors.all.count))", isExpanded: $showRaw) {
                    VStack(spacing: 2) {
                        ForEach(store.sensors.all, id: \.key) { item in
                            HStack {
                                Text(item.key).font(.system(size: 11, design: .monospaced))
                                Spacer()
                                Text(String(format: "%.1f°C", item.value)).font(.system(size: 11)).monospacedDigit()
                            }
                        }
                    }.padding(.top, 4)
                }
                .font(.system(size: 11))
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11))
                .onChange(of: launchAtLogin) { _, on in
                    LoginItem.set(on)
                    launchAtLogin = LoginItem.isEnabled   // reflect what macOS actually accepted
                }
            Spacer()
            Button("Activity Monitor") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }.buttonStyle(.link)
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q").buttonStyle(.link)
        }
        .font(.system(size: 11))
    }

    // MARK: Helpers

    private func label(_ g: ProcessGroup) -> String { g.count > 1 ? "\(g.name) ×\(g.count)" : g.name }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @ViewBuilder
    private func tempRow(_ name: String, _ t: Double?, note: String? = nil) -> some View {
        if let t {
            VStack(spacing: 3) {
                HStack {
                    Text(name).foregroundStyle(.secondary)
                    Spacer()
                    if let note { Text(note).font(.system(size: 10)).foregroundStyle(.tertiary) }
                    Text(Fmt.temp(t)).monospacedDigit().foregroundStyle(heat(t))
                }
                .font(.system(size: 12))
                Bar(fraction: t / 100, tint: heat(t), height: 4)
            }
        }
    }

    private var pressureText: String {
        switch store.pressure { case .normal: "Normal"; case .warning: "Warning"; case .critical: "Critical" }
    }
    private var pressureColor: Color {
        switch store.pressure { case .normal: .blue; case .warning: .orange; case .critical: .red }
    }
    private var thermalText: String {
        switch store.thermal {
        case .nominal: "Normal"; case .fair: "Warm"; case .serious: "Throttling"; case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }
    private var thermalColor: Color {
        switch store.thermal {
        case .nominal: .green; case .fair: .yellow; case .serious: .orange; case .critical: .red
        @unknown default: .secondary
        }
    }
}
