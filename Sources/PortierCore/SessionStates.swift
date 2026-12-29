import Foundation

public struct PaseoAgent: Equatable, Sendable {
    public let id: String
    public let status: String
    public let archivedAt: Date?
    public let updatedAt: Date?

    public init(id: String, status: String, archivedAt: Date? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.status = status
        self.archivedAt = archivedAt
        self.updatedAt = updatedAt
    }

    public static func parse(_ json: String) -> [String: PaseoAgent]? {
        struct Row: Decodable {
            let id: String
            let status: String
            let archivedAt: String?
            let updatedAt: String?
        }
        guard let rows = try? JSONDecoder().decode([Row].self, from: Data(json.utf8)) else { return nil }
        func date(_ text: String?) -> Date? {
            text.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
        }
        let agents = rows.map {
            PaseoAgent(
                id: $0.id, status: $0.status, archivedAt: date($0.archivedAt), updatedAt: date($0.updatedAt))
        }
        return Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Decides whether the session that opened a port is still open. Anything it cannot establish stays `.unknown`.
public struct SessionStates {
    let snapshot: ProcessSnapshot
    /// Session IDs of running Claude processes, or nil when the records cannot be read.
    let liveClaudeSessions: Set<String>?
    /// All Paseo agents including archived ones, or nil when Paseo cannot be asked.
    let paseoAgents: [String: PaseoAgent]?
    /// Whether any opencode client is running, not counting its shared background service.
    let hasOpencodeClient: Bool

    public init(
        snapshot: ProcessSnapshot, liveClaudeSessions: Set<String>?, paseoAgents: [String: PaseoAgent]?,
        hasOpencodeClient: Bool
    ) {
        self.snapshot = snapshot
        self.liveClaudeSessions = liveClaudeSessions
        self.paseoAgents = paseoAgents
        self.hasOpencodeClient = hasOpencodeClient
    }

    public func state(of origin: Origin, for record: ProcessRecord) -> SessionState {
        let states = origin.layers.compactMap { state(of: $0, origin: origin, record: record) }
        if states.contains(.alive) { return .alive }
        if states.isEmpty || states.contains(.unknown) { return .unknown }
        let dates = states.compactMap { state -> Date? in
            if case .ended(let date) = state { return date }
            return nil
        }
        return .ended(at: dates.min())
    }

    private func state(of layer: OpenerLayer, origin: Origin, record: ProcessRecord) -> SessionState? {
        if let process = layer.process, snapshot.contains(process) { return .alive }
        switch layer.kind {
        case .paseo:
            // Without an agent ID the inner layer is the only evidence there is.
            guard let id = layer.sessionID else { return nil }
            guard let paseoAgents else { return .unknown }
            guard let agent = paseoAgents[id] else { return .ended(at: nil) }
            guard agent.status == "closed" || agent.archivedAt != nil else { return .alive }
            return .ended(at: agent.archivedAt ?? agent.updatedAt)
        case .claudeCode:
            if let id = layer.sessionID {
                guard let liveClaudeSessions else { return .unknown }
                return liveClaudeSessions.contains(id) ? .alive : .ended(at: nil)
            }
            return layer.process == nil ? .unknown : .ended(at: nil)
        case .opencode:
            return hasOpencodeClient ? .alive : .ended(at: nil)
        case .terminal:
            if layer.process != nil { return .ended(at: nil) }
            return lostItsTerminal(record) ? .ended(at: nil) : .unknown
        }
    }

    /// Used when the shell itself was never seen, only the terminal's name in the environment.
    private func lostItsTerminal(_ record: ProcessRecord) -> Bool {
        let command = [record] + snapshot.ancestors(of: record)
        // A terminal Portier does not know by name still shows up as an app or a login process above the command.
        let hasWindow = command.contains {
            ProcessIdentity.appBundle(path: $0.path) != nil || $0.executableName == "login"
        }
        guard !hasWindow else { return false }
        // Runners such as npm start helper shells of their own, which say nothing about the user's shell.
        let own = Set(command.map(\.pid))
        let isShellWaiting = snapshot.records.values.contains {
            record.tty != nil && $0.tty == record.tty && !own.contains($0.pid) && ProcessIdentity.isShell($0)
        }
        return !isShellWaiting
    }
}

public enum ClaudeSessionFiles {
    private struct Session: Decodable {
        let pid: Int32
        let sessionId: String
        let procStart: String?
    }

    /// Reads the per-process records Claude Code keeps while running. A crash can leave one behind, so each is
    /// checked against the live process.
    public static func liveSessions(
        in directory: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/sessions"),
        snapshot: ProcessSnapshot
    ) -> Set<String>? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return nil }
        var live: Set<String> = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file) else { continue }
            // An unreadable record could belong to a live session, so no session may be declared ended.
            guard let session = try? JSONDecoder().decode(Session.self, from: data) else { return nil }
            guard let process = snapshot[session.pid] else { continue }
            if let start = session.procStart.flatMap(parseStart),
                abs(start.timeIntervalSince(process.key.startedAt)) > 2
            { continue }
            live.insert(session.sessionId)
        }
        return live
    }

    static func parseStart(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter.date(from: text.split(separator: " ").joined(separator: " "))
    }
}
