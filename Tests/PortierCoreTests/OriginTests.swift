import Foundation
import Testing

@testable import PortierCore

struct OriginTests {
    private func resolver(
        _ records: [ProcessRecord], _ arguments: [Int32: ProcessArguments] = [:]
    ) -> OriginResolver {
        OriginResolver(snapshot: ProcessSnapshot(records)) { arguments[$0.pid] ?? ProcessArguments() }
    }

    @Test func serverStartedFromGhosttyBelongsToTheUser() throws {
        let server = process(5, parent: 4, nodePath)
        let shell = process(3, parent: 2, "/bin/zsh")
        let origin = try #require(
            resolver([
                process(1000, ghosttyPath), process(2, parent: 1000, "/usr/bin/login"), shell,
                process(4, parent: 3, nodePath), server,
            ]).fromParents(of: server))
        #expect(origin.label == "Ghostty")
        #expect(origin.layers.first?.process == shell.key)
    }

    @Test func serverStartedByClaudeInsidePaseoShowsBoth() throws {
        let server = process(5, parent: 4, nodePath)
        let claude = process(3, parent: 2, claudePath)
        let origin = try #require(
            resolver(
                [process(2, paseoPath), claude, process(4, parent: 3, "/bin/zsh"), server],
                [5: ProcessArguments(markers: markers {
                    $0.paseoAgentID = "agent"
                    $0.claudePID = 3
                    $0.claudeSessionID = "session"
                    $0.paseoAgentDirectory = "/Users/me/shop"
                })]
            ).fromParents(of: server))
        #expect(origin.label == "Paseo › Claude Code")
        #expect(origin.layers.map(\.sessionID) == ["agent", "session"])
        #expect(origin.layers.last?.process == claude.key)
        #expect(origin.agentDirectory == "/Users/me/shop")
    }

    @Test func claudeInATerminalIsCreditedToClaudeNotTheUser() throws {
        let server = process(5, parent: 3, nodePath)
        let origin = try #require(
            resolver([
                process(1000, ghosttyPath), process(2, parent: 1000, "/bin/zsh"),
                process(3, parent: 2, claudePath), server,
            ]).fromParents(of: server))
        #expect(origin.label == "Claude Code")
    }

    @Test func paseoTerminalBelongsToTheUser() throws {
        let server = process(5, parent: 3, nodePath)
        let origin = try #require(
            resolver([process(2, paseoPath), process(3, parent: 2, "/bin/zsh"), server]).fromParents(of: server))
        #expect(origin.label == "Paseo")
        #expect(origin.layers.first?.process?.pid == 3)
    }

    @Test func orphanIsTracedThroughItsEnvironment() throws {
        let service = process(25167, opencodePath)
        let subject = resolver(
            [service],
            [25167: ProcessArguments(markers: markers {
                $0.isClaude = true
                $0.claudeSessionID = "session"
                $0.paseoAgentID = "agent"
                $0.paseoAgentDirectory = "/Users/me/shop"
            })])
        #expect(subject.fromParents(of: service) == nil)
        let origin = try #require(subject.fromMarkers(of: service))
        #expect(origin.label == "Paseo › Claude Code")
        #expect(origin.agentDirectory == "/Users/me/shop")
    }

    @Test func sharedOpencodeServiceDoesNotPassOnItsStaleMarkers() throws {
        let stale = markers {
            $0.isOpencode = true
            $0.isClaude = true
            $0.claudeSessionID = "old"
            $0.paseoAgentID = "old"
            $0.paseoAgentDirectory = "/Users/me/other"
        }
        let service = process(2, opencodePath)
        let server = process(5, parent: 2, nodePath)
        let subject = resolver(
            [service, server],
            [
                2: ProcessArguments(arguments: ["opencode", "serve", "--service"]),
                5: ProcessArguments(markers: stale),
            ])
        let live = try #require(subject.fromParents(of: server))
        #expect(live.label == "opencode")
        #expect(live.agentDirectory == nil)
        #expect(live.layers.first?.process == nil, "the shared service outlives sessions, so it proves nothing")

        let orphan = process(6, nodePath)
        let orphanOrigin = resolver([orphan], [6: ProcessArguments(markers: stale)]).fromMarkers(of: orphan)
        #expect(orphanOrigin?.label == "opencode")
    }

    @Test func rememberedClaudeProcessMustPredateTheServer() throws {
        let server = process(5, start: 100, nodePath)
        let reused = process(3, start: 200, claudePath)
        let origin = resolver(
            [server, reused],
            [5: ProcessArguments(markers: markers {
                $0.isClaude = true
                $0.claudePID = 3
                $0.claudeSessionID = "s"
            })]
        ).fromMarkers(of: server)
        #expect(origin?.layers.first?.process == nil)
    }

    @Test func appHelpersAreNotOpenedByTheirOwnApp() {
        let daemon = process(3, parent: 2, paseoPath)
        let subject = resolver([process(2, "/Applications/Paseo.app/Contents/MacOS/Paseo"), daemon])
        #expect(subject.fromParents(of: daemon) == nil)
        #expect(ProcessIdentity.isSystemOrInstalledApp(path: daemon.path))
    }

    @Test func toolsInsideXcodeAreNotApps() {
        #expect(!ProcessIdentity.isSystemOrInstalledApp(
            path: "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Python"))
    }

    @Test func nothingKnownMeansNoOrigin() {
        let server = process(5, nodePath)
        #expect(resolver([server]).fromParents(of: server) == nil)
        #expect(resolver([server]).fromMarkers(of: server) == nil)
    }
}
