import Foundation
import Darwin

struct ListeningPort: Identifiable, Hashable {
    var id: String { "\(pid):\(port)" }
    let port: Int
    let pid: Int32
    let command: String
    /// True for system helpers and ephemeral ports that are rarely what you're looking for.
    let isNoise: Bool
}

enum PortMonitor {
    /// The port list can be up to 10 s old, and the OS reuses pids. Before signalling,
    /// confirm the pid still belongs to the process we showed (lsof reports the full name,
    /// proc_name may truncate it, so accept a prefix match either way).
    static func stillRunning(_ port: ListeningPort) -> Bool {
        var buf = [CChar](repeating: 0, count: 256)
        guard proc_name(port.pid, &buf, UInt32(buf.count)) > 0 else { return false }
        let live = String(cString: buf)
        return !live.isEmpty && (port.command.hasPrefix(live) || live.hasPrefix(port.command))
    }

    private static let noisyCommands: Set<String> = [
        "rapportd", "AirPlay Receiver", "ControlCe", "ControlCenter", "logioptionsplus_agent",
        "identityservicesd", "sharingd", "WiFiAgent", "mDNSResponder",
    ]

    /// Uses lsof (one short-lived process, ~50 ms) to list TCP listeners owned by the current user.
    static func sample() -> [ListeningPort] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        return parse(String(decoding: data, as: UTF8.self))
    }

    /// Pure: parses `lsof -F pcn` field output. Lines are tagged p(id), c(ommand), n(ame).
    static func parse(_ output: String) -> [ListeningPort] {
        var result = Set<ListeningPort>()
        var pid: Int32 = 0
        var cmd = ""
        for line in output.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let rest = line.dropFirst()
            switch tag {
            case "p": pid = Int32(rest) ?? 0
            case "c": cmd = String(rest)
            case "n":
                // "*:3000", "127.0.0.1:8080", "[::1]:5173"
                guard let colon = rest.lastIndex(of: ":"), let port = Int(rest[rest.index(after: colon)...]) else { continue }
                let noise = port >= 49152 || noisyCommands.contains(cmd)
                result.insert(ListeningPort(port: port, pid: pid, command: cmd, isNoise: noise))
            default: break
            }
        }
        return result.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }
}
