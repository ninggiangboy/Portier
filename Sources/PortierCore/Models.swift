import Foundation

/// Identifies one run of a process. macOS reuses PIDs, so the start time is part of the identity.
public struct ProcessKey: Hashable, Codable, Sendable {
    public let pid: Int32
    public let startMicros: Int64

    public init(pid: Int32, startMicros: Int64) {
        self.pid = pid
        self.startMicros = startMicros
    }

    public var startedAt: Date { Date(timeIntervalSince1970: Double(startMicros) / 1_000_000) }
}

public struct ProcessRecord: Hashable, Sendable {
    public let key: ProcessKey
    public let parentPID: Int32
    public let groupID: Int32
    public let userID: UInt32
    public let tty: UInt32?
    public let path: String

    public init(
        key: ProcessKey, parentPID: Int32, groupID: Int32, userID: UInt32 = 501, tty: UInt32? = nil, path: String
    ) {
        self.key = key
        self.parentPID = parentPID
        self.groupID = groupID
        self.userID = userID
        self.tty = tty
        self.path = path
    }

    public var pid: Int32 { key.pid }
    public var executableName: String { (path as NSString).lastPathComponent }
}

public enum OpenerKind: Hashable, Codable, Sendable {
    case claudeCode
    case paseo
    case opencode
    case terminal(String)

    public var isAgent: Bool {
        if case .terminal = self { return false }
        return true
    }
}

/// One link in the chain that opened a process, for example the Paseo agent or the Claude session it ran.
public struct OpenerLayer: Hashable, Codable, Sendable {
    public let kind: OpenerKind
    public let process: ProcessKey?
    public let sessionID: String?

    public init(kind: OpenerKind, process: ProcessKey? = nil, sessionID: String? = nil) {
        self.kind = kind
        self.process = process
        self.sessionID = sessionID
    }
}

/// Who opened a process, ordered from the outermost opener to the one that ran the command.
public struct Origin: Hashable, Codable, Sendable {
    public let layers: [OpenerLayer]
    public let agentDirectory: String?
    public let tty: UInt32?

    public init(layers: [OpenerLayer], agentDirectory: String? = nil, tty: UInt32? = nil) {
        self.layers = layers
        self.agentDirectory = agentDirectory
        self.tty = tty
    }

    public var openedByAgent: Bool { layers.contains { $0.kind.isAgent } }

    public var label: String {
        layers.map { layer in
            switch layer.kind {
            case .claudeCode: "Claude Code"
            case .paseo: "Paseo"
            case .opencode: "opencode"
            case .terminal(let name): name
            }
        }.joined(separator: " › ")
    }
}

public enum SessionState: Equatable, Sendable {
    case alive
    case ended(at: Date?)
    /// The state could not be determined. Never treated as ended.
    case unknown
}

public enum PortOwner: Hashable, Sendable {
    case process(ProcessKey)
    case container(id: String, name: String)
}

public struct PortEntry: Identifiable, Equatable, Sendable {
    public enum Category: Sendable { case user, system }

    public var id: String
    public var port: Int
    public var host: String
    public var name: String
    public var owner: PortOwner
    public var category: Category
    public var projectPath: String?
    public var projectName: String?
    public var origin: Origin?
    public var session: SessionState
    public var startedAt: Date?
    public var memoryBytes: UInt64?
    public var idleSeconds: TimeInterval
    public var keepKey: String
    public var isKept: Bool
    public var isSuspected: Bool
    /// The process is itself an agent, so stopping a whole project must not end it.
    public var isAgentProcess: Bool

    public var isContainer: Bool {
        if case .container = owner { return true }
        return false
    }

    public var url: URL? {
        let scheme = port == 443 ? "https" : "http"
        let isDefaultPort = port == 443 || port == 80
        return URL(string: "\(scheme)://\(host)\(isDefaultPort ? "" : ":\(port)")")
    }
}
