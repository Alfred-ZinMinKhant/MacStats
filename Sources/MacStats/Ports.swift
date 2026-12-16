import Foundation

struct ListeningPort: Identifiable, Hashable {
    var id: String { "\(pid):\(port)" }
    let port: Int
    let pid: Int32
    let command: String
    /// True for system helpers and ephemeral ports that are rarely what you're looking for.
    let isNoise: Bool
}

enum PortMonitor {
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

        var result = Set<ListeningPort>()
        var pid: Int32 = 0
        var cmd = ""
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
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
