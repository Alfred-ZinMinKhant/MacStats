import Foundation
import SwiftUI

@MainActor
final class StatsStore: ObservableObject {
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
    private let cpuMon = CPUMonitor()
    private let netMon = NetworkMonitor()
    private let sensorMon = SensorMonitor()
    private let procMon = ProcessMonitor()
    private let alerts = AlertManager()
    private let portQueue = DispatchQueue(label: "ports", qos: .utility)
    private var portTimer: Timer?
    private var timer: Timer?
    private let sensorQueue = DispatchQueue(label: "sensors", qos: .utility)

    init() {
        sensorsAvailable = sensorMon.available
        _ = cpuMon.sample(); _ = netMon.sample(); _ = procMon.sample()   // prime delta counters
        tick()
        refreshPorts()
        portTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPorts() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        cpuSample = cpuMon.sample()
        cpuHistory.append(cpuSample.total); cpuHistory.removeFirst()
        load = SystemInfo.loadAverage()
        uptime = SystemInfo.uptime()
        pressure = SystemInfo.memoryPressure()
        thermal = SystemInfo.thermal()
        alerts.update(pressure: pressure, thermal: thermal)
        memory = MemoryMonitor.sample()
        disk = DiskMonitor.sample()
        (down, up) = netMon.sample()
        // SMC reads are many small IOKit calls; keep them off the main thread.
        let mon = sensorMon, procs = procMon
        sensorQueue.async { [weak self] in
            let s = mon.sample()
            let p = procs.sample()   // ~500 proc_pid_rusage calls; also off the main thread
            Task { @MainActor in
                self?.sensors = s
                self?.topCPU = p.cpu
                self?.topMemory = p.memory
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
        print("smc available: \(sensorsAvailable), keys: \(s.all.count)")
        print("temps cpu=\(Fmt.temp(s.cpu)) (max \(Fmt.temp(s.cpuMax))) gpu=\(Fmt.temp(s.gpu)) ssd=\(Fmt.temp(s.ssd)) batt=\(Fmt.temp(s.battery)) wifi=\(Fmt.temp(s.wifi))")
        print("ports: \(ports.filter { !$0.isNoise }.map { "\($0.command):\($0.port)" })")
        print("fans: \(s.fans.count)")
    }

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
