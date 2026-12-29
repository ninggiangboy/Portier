import Foundation

/// Works out who opened a process.
///
/// A live parent chain is the strongest evidence. Environment markers survive the parent's death but are inherited,
/// so they are only used when the chain leads nowhere.
public struct OriginResolver {
    let snapshot: ProcessSnapshot
    let argumentsOf: (ProcessRecord) -> ProcessArguments

    public init(snapshot: ProcessSnapshot, argumentsOf: @escaping (ProcessRecord) -> ProcessArguments) {
        self.snapshot = snapshot
        self.argumentsOf = argumentsOf
    }

    public func fromParents(of record: ProcessRecord) -> Origin? {
        let markers = argumentsOf(record).markers
        let ownBundle = ProcessIdentity.appBundle(path: record.path)
        var agents: [OpenerLayer] = []
        var closest: ProcessRecord?

        func terminal(_ name: String) -> Origin {
            Origin(layers: [OpenerLayer(kind: .terminal(name), process: closest?.key)], tty: record.tty)
        }

        for ancestor in snapshot.ancestors(of: record) {
            // An app's own helpers are not "opened by" that app.
            if let ownBundle, ProcessIdentity.appBundle(path: ancestor.path) == ownBundle { continue }
            let arguments = argumentsOf(ancestor).arguments

            if ProcessIdentity.isPaseo(path: ancestor.path) {
                if agents.isEmpty, markers.paseoAgentID == nil { return terminal("Paseo") }
                agents.append(OpenerLayer(kind: .paseo, sessionID: markers.paseoAgentID))
                break
            }
            if let kind = ProcessIdentity.agentKind(path: ancestor.path, arguments: arguments) {
                if kind == .opencode, ProcessIdentity.isSharedOpencodeService(arguments) {
                    // Whoever started the shared service did not open the servers it runs later.
                    agents.append(OpenerLayer(kind: .opencode))
                    break
                }
                let sessionID =
                    kind == .claudeCode && markers.claudePID == ancestor.pid ? markers.claudeSessionID : nil
                if agents.last?.kind != kind {
                    agents.append(OpenerLayer(kind: kind, process: ancestor.key, sessionID: sessionID))
                }
            } else if let name = ProcessIdentity.terminalName(path: ancestor.path) {
                if agents.isEmpty { return terminal(name) }
                break
            }
            if ancestor.executableName != "login" { closest = ancestor }
        }

        guard !agents.isEmpty else { return nil }
        let openedByOpencode = agents.first?.kind == .opencode
        return Origin(
            layers: agents.reversed(),
            agentDirectory: openedByOpencode ? nil : markers.paseoAgentDirectory,
            tty: record.tty)
    }

    public func fromMarkers(of record: ProcessRecord) -> Origin? {
        let markers = argumentsOf(record).markers
        if markers.isOpencode {
            // Claude and Paseo markers may be left over from whoever first started opencode's shared service.
            return Origin(layers: [OpenerLayer(kind: .opencode)], tty: record.tty)
        }
        var layers: [OpenerLayer] = []
        if let agentID = markers.paseoAgentID {
            layers.append(OpenerLayer(kind: .paseo, sessionID: agentID))
        }
        if markers.isClaude {
            layers.append(
                OpenerLayer(
                    kind: .claudeCode, process: claudeProcess(markers, startedBefore: record),
                    sessionID: markers.claudeSessionID))
        }
        if layers.isEmpty, let program = markers.terminalProgram {
            layers.append(OpenerLayer(kind: .terminal(ProcessIdentity.terminalPrograms[program] ?? program)))
        }
        guard !layers.isEmpty else { return nil }
        return Origin(layers: layers, agentDirectory: markers.paseoAgentDirectory, tty: record.tty)
    }

    /// `/clear` gives a running Claude process a new session ID, so the process itself is also worth remembering.
    private func claudeProcess(_ markers: AgentMarkers, startedBefore record: ProcessRecord) -> ProcessKey? {
        guard let pid = markers.claudePID, let process = snapshot[pid],
            process.key.startMicros <= record.key.startMicros,
            ProcessIdentity.agentKind(path: process.path, arguments: argumentsOf(process).arguments) == .claudeCode
        else { return nil }
        return process.key
    }
}
