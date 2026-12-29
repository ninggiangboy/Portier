import Foundation
import Testing

@testable import PortierCore

struct StopPlanTests {
    private func plan(_ target: ProcessRecord, _ records: [ProcessRecord]) -> [Int32]? {
        ProcessStopper.plan(for: target.key, snapshot: ProcessSnapshot(records)) { _ in [] }?.processes.map(\.pid)
    }

    @Test func includesTheRunnerButNotTheInteractiveShell() {
        let shell = process(10, "/bin/zsh")
        let npm = process(11, parent: 10, group: 11, nodePath)
        let helper = process(12, parent: 11, group: 11, "/bin/sh")
        let server = process(13, parent: 12, group: 11, nodePath)
        let worker = process(14, parent: 13, group: 11, nodePath)
        #expect(plan(server, [shell, npm, helper, server, worker]) == [11, 12, 13, 14])
    }

    @Test func leavesTheAgentAndItsShellAlone() {
        let claude = process(10, group: 10, claudePath)
        let wrapper = process(11, parent: 10, group: 10, "/bin/zsh")
        let sibling = process(12, parent: 11, group: 10, nodePath)
        let server = process(13, parent: 11, group: 10, nodePath)
        #expect(plan(server, [claude, wrapper, sibling, server]) == [13])
    }

    @Test func stoppingAnAgentServerSparesItsChildren() {
        let service = process(10, opencodePath)
        #expect(plan(service, [service, process(11, parent: 10, nodePath)]) == [10])
    }

    @Test func refusesAReusedPID() {
        let old = process(10, start: 1, nodePath)
        #expect(plan(old, [process(10, start: 2, nodePath)]) == nil)
    }
}

/// These start and stop their own short-lived processes.
@Suite(.serialized)
struct StopProcessTests {
    private func launch(_ path: String, _ arguments: [String]) throws -> (Process, ProcessRecord) {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = arguments
        try child.run()
        Thread.sleep(forTimeInterval: 0.3)
        return (child, try #require(ProcessInspector.record(child.processIdentifier)))
    }

    @Test func stopsAProcessThatCooperates() async throws {
        let (child, record) = try launch("/bin/sleep", ["30"])
        #expect(await ProcessStopper.stop([record]).isEmpty)
        child.waitUntilExit()
        #expect(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGTERM)
    }

    @Test func reportsAProcessThatRefusesThenForcesIt() async throws {
        let (child, record) = try launch("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.2; done"])
        #expect(await ProcessStopper.stop([record], grace: .seconds(1)) == [record])
        #expect(child.isRunning)
        #expect(await ProcessStopper.forceStop([record]).isEmpty)
    }

    @Test func neverSignalsAProcessWithADifferentStartTime() async throws {
        let (child, record) = try launch("/bin/sleep", ["30"])
        defer { child.terminate() }
        let stale = ProcessRecord(
            key: ProcessKey(pid: record.pid, startMicros: record.key.startMicros - 1), parentPID: record.parentPID,
            groupID: record.groupID, path: record.path)
        #expect(await ProcessStopper.stop([stale]).isEmpty)
        #expect(child.isRunning)
    }
}
