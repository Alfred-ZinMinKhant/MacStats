import Foundation
import SwiftUI
import os

/// The menu bar title lives in its own tiny observable so the status item is redrawn only when
/// the text actually changes, not every time the store publishes something unrelated.
@MainActor
final class TitleModel: ObservableObject {
    @Published private(set) var text = "CPU --"
    func set(_ new: String) { if new != text { text = new } }
}

@MainActor
final class StatsStore: ObservableObject {
    let title = TitleModel()
    @Published var cpuSample = CPUSample()
    @Published var load: (Double, Double, Double) = (0, 0, 0)
    @Published var uptime: TimeInterval = 0
    @Published var pressure = Pressure.normal
    @Published var thermal = ProcessInfo.ThermalState.nominal
    @Published var topCPU: [ProcessGroup] = []
    @Published var topMemory: [ProcessGroup] = []
    @Published var ports: [ListeningPort] = []
    @Published var memory = MemoryStats()
    @Published var disk = DiskStats()
    @Published var down = 0.0
    @Published var up = 0.0
    @Published var sensors = SensorStats()
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 60)

    let sensorsAvailable: Bool
    /// Set by the popover view (see WindowReader). Nil until the popover has been opened once.
    weak var popoverWindow: NSWindow?
    /// The "All sensors" list is expanded, so read every key instead of just the summary ones.
    var wantRawSensors = false

    private let cpuMon = CPUMonitor()
    private let netMon = NetworkMonitor()
    private let sensorMon = SensorMonitor()
    private let procMon = ProcessMonitor()
    private let alerts = AlertManager()
    private let portQueue = DispatchQueue(label: "ports", qos: .utility)
    private let sensorQueue = DispatchQueue(label: "sensors", qos: .utility)
    private var timer: Timer?
    private var sampleInFlight = false
    private var wasVisible = false
    private var lastDisk = Date.distantPast
    private var lastPorts = Date.distantPast

    /// Disk usage changes slowly and the capacity query is expensive; refresh it at most this often.
    private let diskInterval: TimeInterval = 60
    private let portInterval: TimeInterval = 10

    init() {
        sensorsAvailable = sensorMon.available
        _ = cpuMon.sample(); _ = netMon.sample(); _ = procMon.sample()   // prime delta counters
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer?.tolerance = 0.5   // lets the system coalesce our wakeups with others
        // Show fresh data the moment the popover opens instead of waiting for the next tick.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let w = note.object as? NSWindow, w === self.popoverWindow else { return }
                self.tick()
            }
        }
    }

    /// Debug flags (--dump, --screenshots) have no popover but want every metric sampled.
    var forceFull = false
    var popoverVisible: Bool { forceFull || (popoverWindow?.isVisible ?? false) }

    /// While the popover is closed only the menu bar title (CPU, RAM, CPU temperature) and the
    /// alert conditions are kept fresh. Everything else is sampled when someone can see it.
    private static let log = Logger(subsystem: "dev.zinminkhant.macstats.menubar", category: "popover")

    private func tick() {
        let visible = popoverVisible
        if visible != wasVisible { Self.log.info("popover visible: \(visible, privacy: .public)") }
        defer { wasVisible = visible }

        cpuSample = cpuMon.sample()
        cpuHistory.append(cpuSample.total); cpuHistory.removeFirst()
        pressure = SystemInfo.memoryPressure()
        thermal = SystemInfo.thermal()
        alerts.update(pressure: pressure, thermal: thermal)
        memory = MemoryMonitor.sample()

        updateTitle()

        if visible {
            let now = Date()
            load = SystemInfo.loadAverage()
            uptime = SystemInfo.uptime()
            (down, up) = netMon.sample()
            if now.timeIntervalSince(lastDisk) >= diskInterval {
                disk = DiskMonitor.sample(); lastDisk = now
            }
            if now.timeIntervalSince(lastPorts) >= portInterval {
                lastPorts = now; refreshPorts()
            }
        }

        // SMC reads and the process scan are many small system calls; keep them off the main
        // thread, and skip a tick if the previous one has not finished.
        guard !sampleInFlight else { return }
        sampleInFlight = true
        let depth: SensorDepth = !visible ? .light : (wantRawSensors ? .everything : .summary)
        let mon = sensorMon, procs = procMon
        sensorQueue.async { [weak self] in
            let s = mon.sample(depth)
            let p = visible ? procs.sample() : nil
            Task { @MainActor in
                guard let self else { return }
                self.sampleInFlight = false
                if depth == .light {
                    var merged = self.sensors          // keep the last full reading for the other sensors
                    merged.cpu = s.cpu; merged.cpuMax = s.cpuMax
                    self.sensors = merged
                } else {
                    self.sensors = s
                }
                if let p { self.topCPU = p.cpu; self.topMemory = p.memory }
                self.updateTitle()
            }
        }
    }

    func refreshPorts() {
        portQueue.async { [weak self] in
            let p = PortMonitor.sample()
            Task { @MainActor in self?.ports = p }
        }
    }

    func kill(_ port: ListeningPort) {
        // Refuse if the pid was recycled since the list was built; refresh so the row updates.
        if PortMonitor.stillRunning(port) {
            Darwin.kill(port.pid, SIGTERM)   // polite; the process can clean up
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refreshPorts() }
    }

    func dump() {
        let s = sensors
        print("cpu \(Fmt.pct(cpuSample.total)) user \(Fmt.pct(cpuSample.user)) sys \(Fmt.pct(cpuSample.system)) idle \(Fmt.pct(cpuSample.idle)) E=\(cpuSample.efficiency.map(Fmt.pct) ?? "-") P=\(cpuSample.performance.map(Fmt.pct) ?? "-")")
        print("load \(load) uptime \(Fmt.duration(uptime)) pressure \(pressure) thermal \(thermal.rawValue)")
        print("top cpu: \(topCPU.map { "\($0.name)×\($0.count) \(Int($0.cpu))%" })")
        print("top mem: \(topMemory.map { "\($0.name)×\($0.count) \(Fmt.bytes($0.memory))" })")
        print("mem \(Fmt.bytes(memory.used)) / \(Fmt.bytes(memory.total)) (\(Fmt.pct(memory.fraction)))")
        print("disk \(Fmt.disk(disk.used)) / \(Fmt.disk(disk.total))")
        print("net down \(Fmt.speed(down)) up \(Fmt.speed(up))")
        print("smc available: \(sensorsAvailable)")
        print("temps cpu=\(Fmt.temp(s.cpu)) (max \(Fmt.temp(s.cpuMax))) gpu=\(Fmt.temp(s.gpu)) ssd=\(Fmt.temp(s.ssd)) batt=\(Fmt.temp(s.battery)) wifi=\(Fmt.temp(s.wifi))")
        print("ports: \(ports.filter { !$0.isNoise }.map { "\($0.command):\($0.port)" })")
        print("fans: \(s.fans.count)")
    }

    private func updateTitle() { title.set(menuBarTitle) }

    var menuBarTitle: String {
        var parts = ["CPU \(Int((cpuSample.total * 100).rounded()))%", "RAM \(Fmt.pct(memory.fraction))"]
        if let t = sensors.cpu { parts.append("\(Int(t.rounded()))°") }
        return parts.joined(separator: "  ")
    }
}

enum Fmt {
    static func bytes(_ b: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory)
    }
    static func disk(_ b: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
    }
    static func speed(_ bps: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s"
    }
    static func duration(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        let d = m / 1440, h = (m % 1440) / 60
        return d > 0 ? "\(d)d \(h)h" : "\(h)h \(m % 60)m"
    }
    static func pct(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }
    static func temp(_ t: Double?) -> String { t.map { "\(Int($0.rounded()))°C" } ?? "—" }
}
