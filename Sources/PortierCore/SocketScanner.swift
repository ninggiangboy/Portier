import Foundation

public struct ListeningSocket: Hashable, Sendable {
    public let pid: Int32
    public let port: Int
    public let address: String

    public init(pid: Int32, port: Int, address: String) {
        self.pid = pid
        self.port = port
        self.address = address
    }
}

public struct SocketReport: Equatable, Sendable {
    public var listening: [ListeningSocket] = []
    /// Local ports that currently have a client.
    public var inUse: Set<Int> = []
}

/// Uses lsof because macOS hides the rows of the system TCP table from other apps, which leaves netstat empty.
public enum SocketScanner {
    public static func scan() async -> SocketReport? {
        // lsof exits with 1 when some processes are not visible to this user.
        await CommandRunner.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-FpnT"], acceptedExitCodes: [0, 1]).map(parse)
    }

    static func parse(_ output: String) -> SocketReport {
        var pid: Int32?
        var name: Substring?
        var listening: [String: ListeningSocket] = [:]
        var inUse: Set<Int> = []
        for line in output.split(separator: "\n") {
            switch line.first {
            case "p": pid = Int32(line.dropFirst())
            case "n": name = line.dropFirst()
            case "T" where line.hasPrefix("TST="):
                guard let pid, let name else { continue }
                let state = line.dropFirst(4)
                if state == "LISTEN" {
                    guard let (address, port) = split(name) else { continue }
                    let key = "\(pid):\(port)"
                    // The same server often listens on IPv4 and IPv6. Prefer the address localhost can reach.
                    if let existing = listening[key], isLocal(existing.address) || !isLocal(address) { continue }
                    listening[key] = ListeningSocket(pid: pid, port: port, address: address)
                } else if state != "CLOSED", state != "CLOSE_WAIT", let arrow = name.range(of: "->"),
                    // In CLOSE_WAIT the client is gone and the server forgot to hang up, which is not use.
                    let local = split(name[..<arrow.lowerBound]), let remote = split(name[arrow.upperBound...])
                {
                    inUse.insert(local.port)
                    // The client's end of a local connection counts too, in case the server's end is not visible.
                    if remote.address == local.address || isLocal(remote.address) { inUse.insert(remote.port) }
                }
            default: break
            }
        }
        return SocketReport(
            listening: listening.values.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }, inUse: inUse)
    }

    static func isLocal(_ address: String) -> Bool {
        ["*", "0.0.0.0", "[::]", "[::1]", "localhost"].contains(address) || address.hasPrefix("127.")
    }

    private static func split(_ text: Substring) -> (address: String, port: Int)? {
        guard let index = text.lastIndex(of: ":"), let port = Int(text[text.index(after: index)...]) else {
            return nil
        }
        return (String(text[..<index]), port)
    }
}
