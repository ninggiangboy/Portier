import Foundation

public struct ScanOptions: Sendable {
    public var idleThreshold: TimeInterval
    public var keptKeys: Set<String>
    /// Processes whose warning the user dismissed.
    public var dismissed: Set<ProcessKey>

    public init(idleThreshold: TimeInterval, keptKeys: Set<String> = [], dismissed: Set<ProcessKey> = []) {
        self.idleThreshold = idleThreshold
        self.keptKeys = keptKeys
        self.dismissed = dismissed
    }
}

public struct ScanResult: Sendable {
    public let entries: [PortEntry]
    /// Origins worth persisting, limited to processes that are still running.
    public let origins: [ProcessKey: Origin]
}

/// Combines every source into one list, and remembers what a single scan cannot see: parents that have since exited
/// and when each port last had a client.
public actor PortScanner {
    private static let paseoExecutable = CommandRunner.firstExecutable([
        "~/.local/bin/paseo", "/Applications/Paseo.app/Contents/Resources/bin/paseo", "/opt/homebrew/bin/paseo",
        "/usr/local/bin/paseo",
    ])
    private static let paseoRefreshInterval: TimeInterval = 60

    private var origins: [ProcessKey: Origin]
    private var arguments: [ProcessKey: ProcessArguments] = [:]
    private var lastActivity: [String: TimeInterval] = [:]
    /// Ports whose session has ended, so only their use still decides whether they are forgotten.
    private var watched: [(id: String, port: Int, processes: [ProcessKey])] = []
    private var endedAt: [ProcessKey: Date] = [:]
    private var paseoAgents: [String: PaseoAgent]?
    private var paseoCheckedAt: TimeInterval?

    public init(origins: [ProcessKey: Origin] = [:]) {
        self.origins = origins
    }

    /// Returns nil when the open ports cannot be listed, so callers keep the previous result.
    public func scan(_ options: ScanOptions) async -> ScanResult? {
        async let socketReport = SocketScanner.scan()
        async let publishedPorts = DockerClient.publishedPorts()
        guard let sockets = await socketReport else { return nil }
        let containers = await publishedPorts

        let snapshot = ProcessInspector.snapshot()
        // Does not advance while the Mac sleeps, so closing the lid overnight does not make every port look idle.
        let now = ProcessInfo.processInfo.systemUptime
        arguments = arguments.filter { snapshot.contains($0.key) }

        let listeners = Self.withoutSharedSockets(sockets.listening, snapshot: snapshot)
        let resolver = OriginResolver(snapshot: snapshot) { self.arguments(of: $0) }
        var currentOrigins: [ProcessKey: Origin] = [:]
        for (_, record) in listeners {
            currentOrigins[record.key] =
                resolver.fromParents(of: record)
                ?? (Self.isInstalledApp(record) ? nil : origins[record.key] ?? resolver.fromMarkers(of: record))
        }
        origins = currentOrigins

        await refreshPaseoAgents(now: now)
        let states = SessionStates(
            snapshot: snapshot,
            liveClaudeSessions: ClaudeSessionFiles.liveSessions(snapshot: snapshot),
            paseoAgents: paseoAgents,
            hasOpencodeClient: snapshot.records.values.contains { isOpencodeClient($0) })
        let projects = ProjectResolver()
        let rule = SuspicionRule(idleThreshold: options.idleThreshold)
        let containerPorts = Set(containers.map(\.port))

        var entries = containers.map { containerEntry($0, projects: projects, options: options) }
        for (socket, record) in listeners {
            if containerPorts.contains(socket.port),
                Self.isInstalledApp(record) || ProcessIdentity.isContainerRuntime(record)
            { continue }
            var entry = processEntry(
                socket, record, projects: projects, states: states, options: options,
                isBusy: sockets.inUse.contains(socket.port), now: now)
            entry.isSuspected = rule.isSuspected(entry, isDismissed: options.dismissed.contains(record.key))
            entries.append(entry)
        }

        watched = entries.compactMap { entry in
            guard case .ended = entry.session, case .process(let key) = entry.owner, let record = snapshot[key.pid]
            else { return nil }
            // Worker processes accept connections on behalf of the parent that owns the port.
            return (entry.id, entry.port, snapshot.tree(from: record) { _ in false }.map(\.key))
        }
        let ids = Set(entries.map(\.id))
        lastActivity = lastActivity.filter { ids.contains($0.key) }
        endedAt = endedAt.filter { origins[$0.key] != nil }
        return ScanResult(entries: entries.sorted { ($0.port, $0.id) < ($1.port, $1.id) }, origins: origins)
    }

    /// Catches connections that come and go between scans. Cheap enough to run every couple of seconds.
    public func sampleConnections() {
        for item in watched {
            let hasClient = item.processes.contains {
                ProcessInspector.isRunning($0) && ProcessInspector.hasClient($0.pid, port: item.port)
            }
            if hasClient { lastActivity[item.id] = ProcessInfo.processInfo.systemUptime }
        }
    }

    private func processEntry(
        _ socket: ListeningSocket, _ record: ProcessRecord, projects: ProjectResolver, states: SessionStates,
        options: ScanOptions, isBusy: Bool, now: TimeInterval
    ) -> PortEntry {
        let id = "\(record.pid):\(record.key.startMicros):\(socket.port)"
        if isBusy || lastActivity[id] == nil { lastActivity[id] = now }

        let origin = origins[record.key]
        let command = arguments(of: record).arguments
        let isSystem = origin == nil && Self.isInstalledApp(record)
        let project = isSystem
            ? nil
            : ProcessInspector.workingDirectory(record.pid).flatMap(projects.projectRoot)
                ?? origin?.agentDirectory.flatMap(projects.projectRoot)
        let keepKey = CommandName.keepKey(projectPath: project, path: record.path, arguments: command)

        return PortEntry(
            id: id, port: socket.port, host: Self.browserHost(socket.address),
            name: isSystem ? Self.appName(record) : CommandName.display(path: record.path, arguments: command),
            owner: .process(record.key), category: isSystem ? .system : .user,
            projectPath: project, projectName: project.map { ($0 as NSString).lastPathComponent },
            origin: origin, session: sessionState(origin, record, states),
            startedAt: record.key.startedAt, memoryBytes: ProcessInspector.memoryFootprint(record.pid),
            idleSeconds: now - (lastActivity[id] ?? now),
            keepKey: keepKey, isKept: options.keptKeys.contains(keepKey), isSuspected: false,
            isAgentProcess: ProcessIdentity.agentKind(path: record.path, arguments: command) != nil)
    }

    private func containerEntry(
        _ container: ContainerPort, projects: ProjectResolver, options: ScanOptions
    ) -> PortEntry {
        let project = container.directory.flatMap(projects.projectRoot)
        let keepKey = "container:\(container.containerName)"
        return PortEntry(
            id: "\(container.containerID):\(container.port)", port: container.port,
            host: Self.browserHost(container.address), name: container.service ?? container.containerName,
            owner: .container(id: container.containerID, name: container.containerName), category: .user,
            projectPath: project,
            projectName: project.map { ($0 as NSString).lastPathComponent } ?? container.composeProject,
            origin: nil, session: .unknown, startedAt: nil, memoryBytes: nil, idleSeconds: 0,
            keepKey: keepKey, isKept: options.keptKeys.contains(keepKey), isSuspected: false, isAgentProcess: false)
    }

    /// Fills in the time Portier first noticed the session was gone when no better date is known.
    private func sessionState(_ origin: Origin?, _ record: ProcessRecord, _ states: SessionStates) -> SessionState {
        guard let origin else { return .unknown }
        let state = states.state(of: origin, for: record)
        guard case .ended(let date) = state else {
            endedAt[record.key] = nil
            return state
        }
        let known = date ?? endedAt[record.key] ?? Date()
        endedAt[record.key] = known
        return .ended(at: known)
    }

    private func refreshPaseoAgents(now: TimeInterval) async {
        let isNeeded = origins.values.contains { $0.layers.contains { $0.kind == .paseo && $0.sessionID != nil } }
        guard isNeeded, let executable = Self.paseoExecutable else { return }
        if let checked = paseoCheckedAt, now - checked < Self.paseoRefreshInterval { return }
        paseoCheckedAt = now
        // A failed query clears old answers: stale data must not mark a session as closed.
        paseoAgents = await CommandRunner.run(executable, ["ls", "--all", "--global", "--json"], timeout: 8)
            .flatMap(PaseoAgent.parse)
    }

    private func arguments(of record: ProcessRecord) -> ProcessArguments {
        if let cached = arguments[record.key] { return cached }
        let value = ProcessInspector.arguments(record.pid) ?? ProcessArguments()
        arguments[record.key] = value
        return value
    }

    private func isOpencodeClient(_ record: ProcessRecord) -> Bool {
        record.executableName == "opencode"
            && !ProcessIdentity.isSharedOpencodeService(arguments(of: record).arguments)
    }

    /// Forked workers inherit their parent's socket. Only the parent is listed.
    static func withoutSharedSockets(
        _ sockets: [ListeningSocket], snapshot: ProcessSnapshot
    ) -> [(ListeningSocket, ProcessRecord)] {
        let owners = Dictionary(grouping: sockets, by: \.port).mapValues { Set($0.map(\.pid)) }
        return sockets.compactMap { socket in
            guard let record = snapshot[socket.pid] else { return nil }
            let sharesWithParent = snapshot.ancestors(of: record).contains {
                owners[socket.port]?.contains($0.pid) == true
            }
            return sharesWithParent ? nil : (socket, record)
        }
    }

    private static func isInstalledApp(_ record: ProcessRecord) -> Bool {
        ProcessIdentity.isSystemOrInstalledApp(path: record.path)
    }

    private static func appName(_ record: ProcessRecord) -> String {
        guard let bundle = ProcessIdentity.appBundle(path: record.path) else { return record.executableName }
        return ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func browserHost(_ address: String) -> String {
        SocketScanner.isLocal(address) ? "localhost" : address
    }
}
