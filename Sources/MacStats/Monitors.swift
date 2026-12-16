import Foundation
import CSMC
import Darwin

// MARK: - CPU

struct CPUSample {
    var total = 0.0
    var cores: [Double] = []
    var user = 0.0, system = 0.0, idle = 1.0
    /// Average load of efficiency / performance cores (Apple Silicon only).
    var efficiency: Double?
    var performance: Double?
}

final class CPUMonitor {
    private var prev: [[UInt32]] = []
    private let eCores: Int
    private let pCores: Int

    init() {
        func sysctlInt(_ name: String) -> Int {
            var v: Int32 = 0; var l = MemoryLayout<Int32>.size
            return sysctlbyname(name, &v, &l, nil, 0) == 0 ? Int(v) : 0
        }
        // perflevel0 = performance, perflevel1 = efficiency. Efficiency cores
        // are numbered first on Apple Silicon.
        pCores = sysctlInt("hw.perflevel0.logicalcpu")
        eCores = sysctlInt("hw.perflevel1.logicalcpu")
    }

    func sample() -> CPUSample {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &count, &info, &infoCount) == KERN_SUCCESS, let info else { return CPUSample() }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        var current: [[UInt32]] = []
        for i in 0..<Int(count) {
            let base = Int(CPU_STATE_MAX) * i
            current.append([UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])])
        }
        defer { prev = current }
        guard prev.count == current.count else { return CPUSample(cores: Array(repeating: 0, count: current.count)) }

        var out = CPUSample()
        var sums = [Double](repeating: 0, count: 4)
        for (p, c) in zip(prev, current) {
            let d = (0..<4).map { Double(c[$0] &- p[$0]) }
            let total = d.reduce(0, +)
            out.cores.append(total > 0 ? (total - d[2]) / total : 0)
            for i in 0..<4 { sums[i] += d[i] }
        }
        let all = sums.reduce(0, +)
        if all > 0 {
            out.user = (sums[0] + sums[3]) / all
            out.system = sums[1] / all
            out.idle = sums[2] / all
            out.total = 1 - out.idle
        }
        if eCores > 0, pCores > 0, out.cores.count == eCores + pCores {
            out.efficiency = out.cores[..<eCores].reduce(0, +) / Double(eCores)
            out.performance = out.cores[eCores...].reduce(0, +) / Double(pCores)
        }
        return out
    }
}

// MARK: - Memory

struct MemoryStats {
    var used: UInt64 = 0
    var total: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var swapUsed: UInt64 = 0
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum MemoryMonitor {
    static func sample() -> MemoryStats {
        var stats = vm_statistics64()
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        var total: UInt64 = 0
        var len = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &total, &len, nil, 0)
        guard kr == KERN_SUCCESS else { return MemoryStats(total: total) }

        let page = UInt64(vm_kernel_page_size)
        // Matches Activity Monitor: App memory + Wired + Compressed.
        let app = UInt64(stats.internal_page_count &- stats.purgeable_count) * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page

        var swap = xsw_usage()
        var swapLen = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapLen, nil, 0)

        return MemoryStats(used: app + wired + compressed, total: total, wired: wired,
                           compressed: compressed, swapUsed: swap.xsu_used)
    }
}

// MARK: - Disk

struct DiskStats {
    var used: UInt64 = 0
    var total: UInt64 = 0
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum DiskMonitor {
    static func sample() -> DiskStats {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = v.volumeTotalCapacity,
              let free = v.volumeAvailableCapacityForImportantUsage else { return DiskStats() }
        return DiskStats(used: UInt64(max(0, Int64(total) - free)), total: UInt64(total))
    }
}

// MARK: - Network

final class NetworkMonitor {
    private var prevIn: UInt32 = 0, prevOut: UInt32 = 0
    private var prevTime: Date?

    private func counters() -> (UInt32, UInt32) {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return (0, 0) }
        defer { freeifaddrs(first) }
        var rx: UInt32 = 0, tx: UInt32 = 0
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let name = String(cString: cur.pointee.ifa_name)
            if name.hasPrefix("en"), let addr = cur.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK), let data = cur.pointee.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                rx = rx &+ d.ifi_ibytes
                tx = tx &+ d.ifi_obytes
            }
            p = cur.pointee.ifa_next
        }
        return (rx, tx)
    }

    /// Bytes/second (down, up).
    func sample() -> (Double, Double) {
        let now = Date()
        let (rx, tx) = counters()
        defer { prevIn = rx; prevOut = tx; prevTime = now }
        guard let t = prevTime else { return (0, 0) }
        let dt = now.timeIntervalSince(t)
        guard dt > 0 else { return (0, 0) }
        // ifi_ibytes is 32-bit; wrapping subtraction handles rollover.
        return (Double(rx &- prevIn) / dt, Double(tx &- prevOut) / dt)
    }
}

// MARK: - Sensors (SMC)

struct Fan: Identifiable {
    let id: Int
    var rpm: Double
    var min: Double
    var max: Double
}

struct SensorStats {
    var cpu: Double?
    var cpuMax: Double?
    var gpu: Double?
    var ssd: Double?
    var battery: Double?
    var wifi: Double?
    var fans: [Fan] = []
    var all: [(key: String, value: Double)] = []
}

final class SensorMonitor: @unchecked Sendable {
    private var keys: [String] = []
    private var fanCount = 0
    let available: Bool
    private static let cpuCoreKeys: Set<String> = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
    private static let gpuCoreKeys: Set<String> = ["Tg0f", "Tg0j"]

    init() {
        available = smc_open() == 0
        guard available else { return }
        var buf = [CChar](repeating: 0, count: 4096)
        if smc_temp_keys_joined(&buf, Int32(buf.count)) > 0 {
            keys = String(cString: buf).split(separator: ",").map(String.init)
        }
        fanCount = Int(smc_fan_count())
    }

    private func read(_ key: String) -> Double? {
        var v = 0.0
        return smc_read_double(key, &v) == 0 ? v : nil
    }

    func sample() -> SensorStats {
        guard available else { return SensorStats() }
        var s = SensorStats()
        var cpu: [Double] = [], gpu: [Double] = [], ssd: [Double] = [], batt: [Double] = []
        var cpuLoose: [Double] = [], gpuLoose: [Double] = []
        for k in keys {
            guard let v = read(k), v > 0, v < 130 else { continue }
            s.all.append((k, v))
            // Apple Silicon: Tp* perf cores, Te* efficiency cores. Intel: TC* package/cores.
            // Curated core-die sensors (M1/M2 family) match what Stats reports; the
            // broad prefix match is only a fallback for chips we haven't mapped.
            if Self.cpuCoreKeys.contains(k) { cpu.append(v) }
            else if Self.gpuCoreKeys.contains(k) { gpu.append(v) }
            else if k.hasPrefix("Tp") || k.hasPrefix("TC0") || k.hasPrefix("TCXC") { cpuLoose.append(v) }
            else if k.hasPrefix("Tg") || k.hasPrefix("TG0") { gpuLoose.append(v) }
            else if k.hasPrefix("TH0") { ssd.append(v) }
            else if k.hasPrefix("TB") && k.hasSuffix("T") { batt.append(v) }
            else if k == "TW0P" { s.wifi = v }
        }
        func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }
        if cpu.isEmpty { cpu = cpuLoose }
        if gpu.isEmpty { gpu = gpuLoose }
        s.cpu = avg(cpu); s.cpuMax = cpu.max()
        s.gpu = avg(gpu); s.ssd = ssd.max(); s.battery = avg(batt)

        for i in 0..<fanCount {
            if let rpm = read("F\(i)Ac") {
                s.fans.append(Fan(id: i, rpm: rpm, min: read("F\(i)Mn") ?? 0, max: read("F\(i)Mx") ?? 0))
            }
        }
        return s
    }
}


// MARK: - Processes

struct ProcessGroup: Identifiable {
    var id: String { name }
    let name: String
    var count: Int
    var cpu: Double      // percent of one core (can exceed 100)
    var memory: UInt64   // physical footprint, matches Activity Monitor
}

final class ProcessMonitor: @unchecked Sendable {
    private var prevCPU: [pid_t: UInt64] = [:]
    private var prevTime: Date?
    private let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t
    }()

    /// "Brave Browser Helper (Renderer)" -> "Brave Browser", so helpers roll up into their app.
    private static func groupName(_ raw: String) -> String {
        if let r = raw.range(of: " Helper") { return String(raw[..<r.lowerBound]) }
        return raw
    }

    func sample() -> (cpu: [ProcessGroup], memory: [ProcessGroup]) {
        let now = Date()
        let elapsed = prevTime.map { now.timeIntervalSince($0) } ?? 0
        defer { prevTime = now }

        var pids = [pid_t](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard n > 0 else { return ([], []) }

        var groups: [String: ProcessGroup] = [:]
        var cpuNow: [pid_t: UInt64] = [:]
        var nameBuf = [CChar](repeating: 0, count: 256)

        for pid in pids.prefix(n) where pid > 0 {
            var ri = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &ri) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard ok == 0, proc_name(pid, &nameBuf, UInt32(nameBuf.count)) > 0 else { continue }

            let ticks = ri.ri_user_time &+ ri.ri_system_time
            let ns = ticks &* UInt64(timebase.numer) / UInt64(timebase.denom)
            cpuNow[pid] = ns
            var pct = 0.0
            if elapsed > 0, let before = prevCPU[pid], ns >= before {
                pct = Double(ns - before) / (elapsed * 1_000_000_000) * 100
            }
            let name = Self.groupName(String(cString: nameBuf))
            var g = groups[name] ?? ProcessGroup(name: name, count: 0, cpu: 0, memory: 0)
            g.count += 1; g.cpu += pct; g.memory += ri.ri_phys_footprint
            groups[name] = g
        }
        prevCPU = cpuNow
        let all = Array(groups.values)
        return (Array(all.sorted { $0.cpu > $1.cpu }.prefix(5)),
                Array(all.sorted { $0.memory > $1.memory }.prefix(5)))
    }
}

// MARK: - System info

enum Pressure { case normal, warning, critical }

enum SystemInfo {
    static func loadAverage() -> (Double, Double, Double) {
        var l = [Double](repeating: 0, count: 3)
        getloadavg(&l, 3)
        return (l[0], l[1], l[2])
    }

    static func uptime() -> TimeInterval {
        var tv = timeval(); var size = MemoryLayout<timeval>.size
        var mib = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - TimeInterval(tv.tv_sec)
    }

    static func memoryPressure() -> Pressure {
        var level: Int32 = 1; var l = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &l, nil, 0)
        switch level { case 2: return .warning; case 4: return .critical; default: return .normal }
    }

    static func thermal() -> ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }
}
