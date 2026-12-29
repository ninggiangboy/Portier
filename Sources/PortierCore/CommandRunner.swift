import Foundation

public enum CommandRunner {
    /// A Finder-launched app has no shell PATH, and an agent-launched one would leak its markers to children.
    static let environment: [String: String] = {
        let home = NSHomeDirectory()
        return [
            "HOME": home,
            "USER": NSUserName(),
            "TMPDIR": NSTemporaryDirectory(),
            "LC_ALL": "C",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin",
        ]
    }()

    public static func firstExecutable(_ candidates: [String]) -> String? {
        candidates
            .map { ($0 as NSString).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Returns standard output, or nil when the command cannot start, times out, or exits with a code not accepted.
    public static func run(
        _ path: String, _ arguments: [String], timeout: TimeInterval = 5, acceptedExitCodes: Set<Int32> = [0]
    ) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(
                    returning: runBlocking(path, arguments, timeout: timeout, acceptedExitCodes: acceptedExitCodes))
            }
        }
    }

    private static func runBlocking(
        _ path: String, _ arguments: [String], timeout: TimeInterval, acceptedExitCodes: Set<Int32>
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let pid = process.processIdentifier
        let watchdog = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        guard process.terminationReason == .exit, acceptedExitCodes.contains(process.terminationStatus) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}
