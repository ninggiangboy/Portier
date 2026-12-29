import Darwin
import Foundation

/// The only environment values Portier ever keeps. Everything else, including tokens, is dropped while parsing.
public struct AgentMarkers: Equatable, Sendable {
    public var claudeSessionID: String?
    public var claudePID: Int32?
    public var isClaude = false
    public var isOpencode = false
    public var paseoAgentID: String?
    public var paseoAgentDirectory: String?
    public var terminalProgram: String?

    public init() {}

    mutating func absorb(_ entry: Substring) {
        guard let separator = entry.firstIndex(of: "=") else { return }
        let value = String(entry[entry.index(after: separator)...])
        guard !value.isEmpty else { return }
        switch entry[..<separator] {
        case "CLAUDECODE": isClaude = true
        case "CLAUDE_CODE_SESSION_ID": claudeSessionID = value
        case "CLAUDE_PID": claudePID = Int32(value)
        case "OPENCODE": isOpencode = true
        case "PASEO_AGENT_ID": paseoAgentID = value
        case "PASEO_AGENT_CWD": paseoAgentDirectory = value
        case "TERM_PROGRAM": terminalProgram = value
        default: break
        }
    }
}

public struct ProcessArguments: Equatable, Sendable {
    public var arguments: [String]
    public var markers: AgentMarkers

    public init(arguments: [String] = [], markers: AgentMarkers = AgentMarkers()) {
        self.arguments = arguments
        self.markers = markers
    }

    /// Parses the `KERN_PROCARGS2` layout: argc, executable path, NUL padding, arguments, environment.
    public static func parse(_ buffer: [UInt8]) -> ProcessArguments? {
        let headerSize = MemoryLayout<Int32>.size
        guard buffer.count > headerSize else { return nil }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard count >= 0 else { return nil }
        var index = headerSize
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }

        func nextString() -> String? {
            guard index < buffer.count else { return nil }
            let start = index
            while index < buffer.count, buffer[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: buffer[start..<index], as: UTF8.self)
        }

        var result = ProcessArguments()
        for _ in 0..<count {
            guard let argument = nextString() else { break }
            result.arguments.append(argument)
        }
        while let entry = nextString(), !entry.isEmpty {
            result.markers.absorb(entry[...])
        }
        return result
    }
}

public enum ProcessInspector {
    public static func snapshot() -> ProcessSnapshot {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 128)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return ProcessSnapshot(pids.prefix(Int(max(count, 0))).compactMap(record))
    }

    public static func record(_ pid: Int32) -> ProcessRecord? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        // An exited process waiting for its parent holds no port and cannot be signalled.
        guard info.pbi_status != UInt32(SZOMB) else { return nil }
        var path = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        return ProcessRecord(
            key: ProcessKey(
                pid: pid, startMicros: Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)),
            parentPID: Int32(info.pbi_ppid),
            groupID: Int32(info.pbi_pgid),
            userID: info.pbi_uid,
            tty: info.e_tdev == UInt32.max ? nil : info.e_tdev,
            path: String(decoding: path.prefix(Int(max(length, 0))), as: UTF8.self))
    }

    public static func isRunning(_ key: ProcessKey) -> Bool { record(key.pid)?.key == key }

    public static func workingDirectory(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// Matches the Memory column of Activity Monitor. Resident size hides memory that was compressed or swapped out.
    public static func memoryFootprint(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? info.ri_phys_footprint : nil
    }

    /// Whether the process holds a connection a client opened to the given local port.
    static func hasClient(_ pid: Int32, port: Int) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        return files.prefix(Int(max(used, 0)) / stride).contains { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                info.psi.soi_kind == Int32(SOCKINFO_TCP)
            else { return false }
            let tcp = info.psi.soi_proto.pri_tcp
            // The kernel stores the port in network byte order.
            let localPort = Int(UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport).byteSwapped)
            return localPort == port && tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED)
        }
    }

    public static func arguments(_ pid: Int32) -> ProcessArguments? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return ProcessArguments.parse(Array(buffer.prefix(size)))
    }
}

public struct ProcessSnapshot: Sendable {
    public let records: [Int32: ProcessRecord]
    private let children: [Int32: [Int32]]

    public init(_ records: [ProcessRecord]) {
        self.records = Dictionary(records.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        children = Dictionary(grouping: records, by: \.parentPID).mapValues { $0.map(\.pid) }
    }

    public subscript(pid: Int32) -> ProcessRecord? { records[pid] }

    public func contains(_ key: ProcessKey) -> Bool { records[key.pid]?.key == key }

    /// Parents from nearest to farthest, excluding launchd.
    public func ancestors(of record: ProcessRecord) -> [ProcessRecord] {
        var result: [ProcessRecord] = []
        var seen: Set<Int32> = [record.pid]
        var next = record.parentPID
        while next > 1, seen.insert(next).inserted, let parent = records[next] {
            result.append(parent)
            next = parent.parentPID
        }
        return result
    }

    /// The process followed by everything below it, parents before children. Excluded processes hide their children.
    public func tree(from root: ProcessRecord, excluding isExcluded: (ProcessRecord) -> Bool) -> [ProcessRecord] {
        var result = [root]
        var seen: Set<Int32> = [root.pid]
        var index = 0
        while index < result.count {
            for pid in children[result[index].pid] ?? [] where seen.insert(pid).inserted {
                if let record = records[pid], !isExcluded(record) { result.append(record) }
            }
            index += 1
        }
        return result
    }
}
