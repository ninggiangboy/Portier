import Foundation
import Testing

@testable import PortierCore

struct SessionStateTests {
    private let server = process(5, nodePath)

    private func state(
        _ layers: [OpenerLayer], running: [ProcessRecord] = [], claude: Set<String>? = [],
        paseo: [String: PaseoAgent]? = [:], opencodeClient: Bool = false, record: ProcessRecord? = nil,
        tty: UInt32? = nil
    ) -> SessionState {
        let record = record ?? server
        return SessionStates(
            snapshot: ProcessSnapshot(running + [record]), liveClaudeSessions: claude, paseoAgents: paseo,
            hasOpencodeClient: opencodeClient
        ).state(of: Origin(layers: layers, tty: tty), for: record)
    }

    @Test func claudeSessionEndsWhenNoProcessHoldsIt() {
        let layer = OpenerLayer(kind: .claudeCode, sessionID: "s")
        #expect(state([layer], claude: ["s"]) == .alive)
        #expect(state([layer], claude: []) == .ended(at: nil))
        #expect(state([layer], claude: nil) == .unknown)
    }

    @Test func clearedClaudeSessionIsStillAliveThroughItsProcess() {
        let claude = process(3, claudePath)
        let layer = OpenerLayer(kind: .claudeCode, process: claude.key, sessionID: "before-clear")
        #expect(state([layer], running: [claude], claude: ["after-clear"]) == .alive)
    }

    @Test func reusedPIDDoesNotKeepASessionAlive() {
        let layer = OpenerLayer(kind: .claudeCode, process: ProcessKey(pid: 3, startMicros: 1))
        #expect(state([layer], running: [process(3, start: 2, nodePath)]) == .ended(at: nil))
    }

    @Test func paseoAgentStates() {
        let layer = OpenerLayer(kind: .paseo, sessionID: "a")
        let closed = Date(timeIntervalSince1970: 10)
        func agent(_ status: String, _ archived: Date? = nil) -> [String: PaseoAgent] {
            ["a": PaseoAgent(id: "a", status: status, archivedAt: archived)]
        }
        #expect(state([layer], paseo: agent("running")) == .alive)
        #expect(state([layer], paseo: agent("idle")) == .alive)
        #expect(state([layer], paseo: agent("closed", closed)) == .ended(at: closed))
        #expect(state([layer], paseo: [:]) == .ended(at: nil))
        #expect(state([layer], paseo: nil) == .unknown)
    }

    @Test func everyLayerMustHaveEnded() {
        let layers = [
            OpenerLayer(kind: .paseo, sessionID: "a"), OpenerLayer(kind: .claudeCode, sessionID: "s"),
        ]
        let closed = ["a": PaseoAgent(id: "a", status: "closed")]
        #expect(state(layers, claude: ["s"], paseo: closed) == .alive)
        #expect(state(layers, claude: nil, paseo: closed) == .unknown)
        #expect(state(layers, claude: [], paseo: closed) == .ended(at: nil))
    }

    @Test func opencodeEndsWithItsLastClient() {
        #expect(state([OpenerLayer(kind: .opencode)], opencodeClient: true) == .alive)
        #expect(state([OpenerLayer(kind: .opencode)]) == .ended(at: nil))
    }

    @Test func closedTerminalEndsItsServers() {
        let shell = process(3, "/bin/zsh")
        let layer = OpenerLayer(kind: .terminal("Ghostty"), process: shell.key)
        #expect(state([layer], running: [shell]) == .alive)
        #expect(state([layer]) == .ended(at: nil))
    }

    @Test func terminalKnownOnlyByNameNeedsStrongerEvidence() {
        let layer = OpenerLayer(kind: .terminal("Ghostty"))
        let orphan = process(5, tty: 9, nodePath)
        #expect(state([layer], record: orphan) == .ended(at: nil))
        #expect(state([layer], running: [process(3, tty: 9, "/bin/zsh")], record: orphan) == .unknown)
    }

    @Test func runnerThatOutlivedItsTerminalCountsAsEnded() {
        let layer = OpenerLayer(kind: .terminal("Ghostty"))
        let runner = [process(3, tty: 9, nodePath), process(4, parent: 3, tty: 9, "/bin/sh")]
        let server = process(5, parent: 4, tty: 9, nodePath)
        #expect(state([layer], running: runner, record: server) == .ended(at: nil))
    }

    @Test func unfamiliarTerminalAppIsNotMistakenForAClosedOne() {
        let layer = OpenerLayer(kind: .terminal("Tabby"))
        let running = [
            process(3, "/Applications/Tabby.app/Contents/MacOS/Tabby"), process(4, parent: 3, "/bin/zsh"),
        ]
        #expect(state([layer], running: running, record: process(5, parent: 4, nodePath)) == .unknown)
    }

    @Test func parsesPaseoOutput() throws {
        let agents = try #require(PaseoAgent.parse(
            #"[{"id":"a","status":"closed","archivedAt":"2026-12-19T12:01:22.840Z","updatedAt":null,"extra":1}]"#))
        #expect(agents["a"]?.archivedAt?.timeIntervalSince1970.rounded() == 1_797_681_683)
        #expect(PaseoAgent.parse("daemon not running") == nil)
    }

    @Test func claudeRecordsAreCheckedAgainstTheProcess() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = try #require(ClaudeSessionFiles.parseStart("Tue Dec  1 15:45:55 2026"))
        let micros = Int64(start.timeIntervalSince1970) * 1_000_000 + 400_000
        func write(_ pid: Int, _ id: String) throws {
            try Data(#"{"pid":\#(pid),"sessionId":"\#(id)","procStart":"Tue Dec  1 15:45:55 2026"}"#.utf8)
                .write(to: folder.appending(path: "\(pid).json"))
        }
        try write(3, "live")
        try write(4, "pid-reused")
        try write(6, "crashed")
        let snapshot = ProcessSnapshot([process(3, start: micros, claudePath), process(4, start: 1, nodePath)])
        #expect(ClaudeSessionFiles.liveSessions(in: folder, snapshot: snapshot) == ["live"])

        try Data("{}".utf8).write(to: folder.appending(path: "7.json"))
        #expect(ClaudeSessionFiles.liveSessions(in: folder, snapshot: snapshot) == nil)
        #expect(ClaudeSessionFiles.liveSessions(in: folder.appending(path: "none"), snapshot: snapshot) == nil)
    }
}

struct SuspicionRuleTests {
    private let rule = SuspicionRule(idleThreshold: 1800)

    @Test func suspectsOnlyWhenEveryConditionHolds() {
        #expect(rule.isSuspected(.sample(), isDismissed: false))
        #expect(!rule.isSuspected(.sample(), isDismissed: true))
        #expect(!rule.isSuspected(.sample { $0.idleSeconds = 1799 }, isDismissed: false))
        #expect(!rule.isSuspected(.sample { $0.session = .alive }, isDismissed: false))
        #expect(!rule.isSuspected(.sample { $0.session = .unknown }, isDismissed: false))
        #expect(!rule.isSuspected(.sample { $0.isKept = true }, isDismissed: false))
    }

    @Test func neverSuspectsWhatCannotBeTraced() {
        #expect(!rule.isSuspected(.sample { $0.origin = nil }, isDismissed: false))
        #expect(!rule.isSuspected(.sample { $0.owner = .container(id: "c", name: "db") }, isDismissed: false))
        #expect(!rule.isSuspected(.sample { $0.category = .system }, isDismissed: false))
    }
}
