import Darwin
import Foundation

public struct StopPlan: Equatable, Sendable {
    /// Parents come first so a watcher cannot restart the server it supervises.
    public let processes: [ProcessRecord]

    public var pids: Set<Int32> { Set(processes.map(\.pid)) }
}

public enum ProcessStopper {
    /// Covers the whole command that runs the server, such as `npm run dev` and everything below it, but stops short
    /// of the shell, agent or terminal it was typed into.
    public static func plan(
        for key: ProcessKey, snapshot: ProcessSnapshot, argumentsOf: (ProcessRecord) -> [String]
    ) -> StopPlan? {
        guard let listener = snapshot[key.pid], listener.key == key else { return nil }

        func isAgent(_ record: ProcessRecord) -> Bool {
            ProcessIdentity.agentKind(path: record.path, arguments: argumentsOf(record)) != nil
        }
        // An agent's children are other people's work, not part of the agent's own server.
        if isAgent(listener) { return StopPlan(processes: [listener]) }

        func isBoundary(_ record: ProcessRecord) -> Bool {
            record.pid <= 1 || record.groupID != listener.groupID || record.userID != listener.userID
                || isAgent(record) || ProcessIdentity.isPaseo(path: record.path)
                || ProcessIdentity.terminalName(path: record.path) != nil
                || ProcessIdentity.isSystemOrInstalledApp(path: record.path)
        }

        var root = listener
        for ancestor in snapshot.ancestors(of: listener) {
            if isBoundary(ancestor) { break }
            // A shell only belongs to the command when something in the command started it, as npm does with `sh -c`.
            // The loop then reaches that starter and includes the shell through the tree.
            if !ProcessIdentity.isShell(ancestor) { root = ancestor }
        }
        return StopPlan(processes: snapshot.tree(from: root, excluding: isAgent))
    }

    public static func currentPlan(for key: ProcessKey) -> StopPlan? {
        plan(for: key, snapshot: ProcessInspector.snapshot()) {
            ProcessInspector.arguments($0.pid)?.arguments ?? []
        }
    }

    /// Asks every process to exit and returns the ones still running after the grace period.
    public static func stop(_ processes: [ProcessRecord], grace: Duration = .seconds(5)) async -> [ProcessRecord] {
        send(SIGTERM, to: processes)
        let deadline = ContinuousClock.now + grace
        var remaining = processes
        while ContinuousClock.now < deadline {
            remaining = remaining.filter { ProcessInspector.isRunning($0.key) }
            if remaining.isEmpty { return [] }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return remaining.filter { ProcessInspector.isRunning($0.key) }
    }

    public static func forceStop(_ processes: [ProcessRecord]) async -> [ProcessRecord] {
        send(SIGKILL, to: processes)
        try? await Task.sleep(for: .milliseconds(500))
        return processes.filter { ProcessInspector.isRunning($0.key) }
    }

    /// The PID may have been reused since the scan, so identity is checked right before each signal.
    private static func send(_ signal: Int32, to processes: [ProcessRecord]) {
        for process in processes where process.pid > 1 && ProcessInspector.isRunning(process.key) {
            kill(process.pid, signal)
        }
    }
}
