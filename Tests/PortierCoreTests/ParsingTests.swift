import Foundation
import Testing

@testable import PortierCore

struct ParsingTests {
    @Test func listeningSocketsMergeAddressFamilies() {
        let sockets = SocketScanner.parse(
            """
            p10
            f3
            n[::1]:3000
            TST=LISTEN
            TQR=0
            f4
            n127.0.0.1:3000
            TST=LISTEN
            f5
            n*:8080
            TST=LISTEN
            p11
            f3
            n192.168.1.5:9000
            TST=LISTEN
            """
        ).listening
        #expect(sockets.map(\.port) == [3000, 8080, 9000])
        #expect(sockets.map(\.pid) == [10, 10, 11])
        #expect(sockets.last?.address == "192.168.1.5")
    }

    @Test func portsInUseIgnoreOutgoingTrafficAndAbandonedConnections() {
        let report = SocketScanner.parse(
            """
            p10
            f3
            n127.0.0.1:4000->127.0.0.1:51980
            TST=ESTABLISHED
            f4
            n[::1]:51982->[::1]:6000
            TST=ESTABLISHED
            f5
            n192.168.1.5:51494->104.18.10.66:443
            TST=ESTABLISHED
            f6
            n127.0.0.1:7000->127.0.0.1:51990
            TST=CLOSE_WAIT
            """)
        #expect(report.listening.isEmpty)
        #expect(report.inUse.isSuperset(of: [4000, 6000]))
        #expect(report.inUse.isDisjoint(with: [443, 7000]))
    }

    @Test func dockerPortsKeepProjectAndSkipUnpublished() {
        let rows = DockerClient.parse(
            "abc\tshop-rabbitmq-1\t127.0.0.1:5672->5672/tcp, 127.0.0.1:15672->15672/tcp\tshop\trabbitmq\t/w/shop/deploy\n"
                + "def\tweb\t0.0.0.0:8000-8001->80-81/tcp, [::]:8000-8001->80-81/tcp, 9000/tcp, 0.0.0.0:53->53/udp\t\t\t\n")
        #expect(rows.map(\.port) == [5672, 15672, 8000, 8001])
        #expect(rows[0].directory == "/w/shop/deploy")
        #expect(rows[0].service == "rabbitmq")
        #expect(rows[2].composeProject == nil)
    }

    @Test func processArgumentsKeepOnlyKnownMarkers() throws {
        var buffer = withUnsafeBytes(of: Int32(2)) { Array($0) }
        buffer += Array("/usr/bin/node\0\0\0node\0server.js\0".utf8)
        buffer += Array("CLAUDECODE=1\0CLAUDE_CODE_MESSAGING_TOKEN=secret\0PASEO_AGENT_CWD=/w/a=b\0OPENCODE=\0\0junk".utf8)
        let parsed = try #require(ProcessArguments.parse(buffer))
        #expect(parsed.arguments == ["node", "server.js"])
        #expect(parsed.markers.isClaude)
        #expect(!parsed.markers.isOpencode)
        #expect(parsed.markers.paseoAgentDirectory == "/w/a=b")
        #expect(!String(describing: parsed).contains("secret"))
        #expect(ProcessArguments.parse([1, 0]) == nil)
    }

    @Test(arguments: [
        (["node", "/w/node_modules/.bin/next", "dev", "-p", "3000"], "next dev"),
        (["node", "/w/node_modules/.bin/vite"], "vite"),
        (["next-server (v15.1.0)"], "next-server (v15.1.0)"),
        (["/usr/bin/python3", "-m", "http.server", "8000"], "http.server"),
        (["python3.12", "manage.py", "runserver"], "python manage.py runserver"),
        (["node", "server.js"], "node server.js"),
        (["node", "-e", "require('http')"], "node"),
        (["node", "--require", "dotenv/config", "api.mjs"], "api"),
        (["/Users/me/.opencode/bin/opencode", "serve", "--service"], "opencode serve"),
        (["./bin/server", "--token", "x"], "server"),
        ([], "tool"),
    ])
    func commandNames(arguments: [String], expected: String) {
        #expect(CommandName.display(path: "/x/tool", arguments: arguments) == expected)
    }

    @Test func keepKeyIsStableAndHidesArguments() {
        let key = CommandName.keepKey(projectPath: "/p", path: "/x", arguments: ["node", "--token=secret"])
        #expect(key == CommandName.keepKey(projectPath: "/p", path: "/other", arguments: ["node", "--token=secret"]))
        #expect(key != CommandName.keepKey(projectPath: "/q", path: "/x", arguments: ["node", "--token=secret"]))
        #expect(!key.contains("secret"))
    }

    @Test func projectRootPrefersTheRepository() {
        let files: Set = ["/Users/me/shop/.git", "/Users/me/shop/web/package.json", "/Users/me/app/package.json"]
        let resolver = ProjectResolver(home: "/Users/me") { files.contains($0) }
        #expect(resolver.projectRoot(for: "/Users/me/shop/web/src") == "/Users/me/shop")
        #expect(resolver.projectRoot(for: "/Users/me/app/src") == "/Users/me/app")
        #expect(resolver.projectRoot(for: "/Users/me/notes") == "/Users/me/notes")
        for path in ["/", "/Users/me", "/Users/me/.paseo", "/Users/me/Library/x", "/tmp/x"] {
            #expect(resolver.projectRoot(for: path) == nil)
        }
    }

    @Test func urls() {
        #expect(PortEntry.sample().url?.absoluteString == "http://localhost:3000")
        #expect(PortEntry.sample { $0.port = 443 }.url?.absoluteString == "https://localhost")
        #expect(PortEntry.sample { $0.port = 80 }.url?.absoluteString == "http://localhost")
    }

    @Test func stateSurvivesARestartAndABrokenFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "state.json")
        let store = StateStore(file: file)
        #expect(store.load() == SavedState())
        var state = SavedState()
        state.idleMinutes = 45
        state.kept = [KeptItem(key: "k", name: "next dev", project: "p")]
        state.origins = [.init(
            process: ProcessKey(pid: 1, startMicros: 2),
            origin: Origin(layers: [OpenerLayer(kind: .terminal("Ghostty"))]))]
        try store.save(state)
        #expect(store.load() == state)

        try Data("broken".utf8).write(to: file)
        #expect(store.load() == SavedState())
        #expect(FileManager.default.fileExists(atPath: file.path + ".unreadable"))
    }
}
