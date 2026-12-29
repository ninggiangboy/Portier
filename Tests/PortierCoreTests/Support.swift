import Foundation

@testable import PortierCore

func process(
    _ pid: Int32, parent: Int32 = 1, group: Int32? = nil, start: Int64 = 1_000_000, tty: UInt32? = nil, _ path: String
) -> ProcessRecord {
    ProcessRecord(
        key: ProcessKey(pid: pid, startMicros: start), parentPID: parent, groupID: group ?? pid, tty: tty, path: path)
}

func markers(_ configure: (inout AgentMarkers) -> Void) -> AgentMarkers {
    var value = AgentMarkers()
    configure(&value)
    return value
}

let ghosttyPath = "/Applications/Ghostty.app/Contents/MacOS/ghostty"
let paseoPath = "/Applications/Paseo.app/Contents/Frameworks/Paseo Helper (Plugin).app/Contents/MacOS/Paseo Helper (Plugin)"
let claudePath = "/Users/me/.local/share/claude/versions/2.1.353"
let opencodePath = "/Users/me/.opencode/bin/opencode"
let nodePath = "/opt/homebrew/bin/node"

extension PortEntry {
    static func sample(_ configure: (inout PortEntry) -> Void = { _ in }) -> PortEntry {
        var entry = PortEntry(
            id: "1", port: 3000, host: "localhost", name: "next dev",
            owner: .process(ProcessKey(pid: 1, startMicros: 1)), category: .user, projectPath: "/p", projectName: "p",
            origin: Origin(layers: [OpenerLayer(kind: .claudeCode, sessionID: "s")]), session: .ended(at: nil),
            startedAt: nil, memoryBytes: nil, idleSeconds: 1800, keepKey: "k", isKept: false, isSuspected: false,
            isAgentProcess: false)
        configure(&entry)
        return entry
    }
}
