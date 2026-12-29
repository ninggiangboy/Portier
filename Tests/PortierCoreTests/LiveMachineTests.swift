import Foundation
import Testing

@testable import PortierCore

/// Reads the real machine, so it only runs on request: `PORTIER_LIVE=1 swift test --filter LiveMachineTests`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PORTIER_LIVE"] != nil))
struct LiveMachineTests {
    private func lsofPorts() async throws -> Set<Int> {
        Set(try #require(await SocketScanner.scan()).listening.map(\.port))
    }

    /// Starts a server that is handed to launchd at once, as happens when the agent that ran it exits.
    private func startOrphan(port: Int, environment: [String: String], folder: String) async throws -> ProcessKey {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c", "cd '\(folder)' && /usr/bin/python3 -m http.server \(port) --bind 127.0.0.1 >/dev/null 2>&1 &",
        ]
        launcher.environment = environment.merging(["PATH": "/usr/bin:/bin"]) { value, _ in value }
        try launcher.run()
        launcher.waitUntilExit()
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            if let socket = await SocketScanner.scan()?.listening.first(where: { $0.port == port }) {
                return try #require(ProcessInspector.record(socket.pid)).key
            }
        }
        throw CancellationError()
    }

    @Test func listsEveryPortLsofSees() async throws {
        let before = try await lsofPorts()
        let result = try #require(await PortScanner().scan(ScanOptions(idleThreshold: 1800)))
        let after = try await lsofPorts()
        let shown = Set(result.entries.map(\.port))
        // Ports that opened or closed during the scan are not comparable.
        #expect(before.intersection(after).subtracting(shown).isEmpty)
        for entry in result.entries {
            print("\(entry.port)\t\(entry.name)\t\(entry.projectName ?? "-")\t\(entry.origin?.label ?? "-")\t\(entry.session)"
                + "\t\((entry.memoryBytes ?? 0) / 1_048_576)MB\tsystem=\(entry.category == .system)")
        }
    }

    @Test func suspectsAnOrphanOnlyWhileNobodyUsesIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "portier-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("{}".utf8).write(to: folder.appending(path: "package.json"))

        let port = 38917
        let key = try await startOrphan(
            port: port, environment: ["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": UUID().uuidString],
            folder: folder.path)
        let scanner = PortScanner()
        let options = ScanOptions(idleThreshold: 1)
        func entry(_ options: ScanOptions) async throws -> PortEntry {
            let result = try #require(await scanner.scan(options))
            return try #require(result.entries.first { $0.port == port })
        }

        let first = try await entry(options)
        #expect(first.origin?.label == "Claude Code")
        #expect(first.projectName == folder.lastPathComponent)
        #expect(!first.isSuspected, "no idle time has passed yet")

        try await Task.sleep(for: .seconds(1.5))
        #expect(try await entry(options).isSuspected)
        #expect(try await !entry(ScanOptions(idleThreshold: 1, keptKeys: [first.keepKey])).isSuspected)
        #expect(try await !entry(ScanOptions(idleThreshold: 1, dismissed: [key])).isSuspected)

        // A browser tab that stays connected, seen by a full scan and by the light check in between.
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        client.arguments = ["127.0.0.1", String(port)]
        client.standardInput = Pipe()
        try client.run()
        try await Task.sleep(for: .seconds(1.5))
        #expect(ProcessInspector.hasClient(key.pid, port: port))
        #expect(!ProcessInspector.hasClient(key.pid, port: port + 1))
        await scanner.sampleConnections()
        client.terminate()
        client.waitUntilExit()
        #expect(try await !entry(options).isSuspected, "a client seen between scans counts as use")

        let plan = try #require(ProcessStopper.currentPlan(for: key))
        #expect(plan.processes.map(\.key) == [key])
        #expect(await ProcessStopper.stop(plan.processes).isEmpty)
        #expect(try await !lsofPorts().contains(port))
    }
}
