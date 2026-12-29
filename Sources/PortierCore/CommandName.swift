import CryptoKit
import Foundation

public enum CommandName {
    private static let interpreters: Set<String> = [
        "node", "bun", "deno", "python", "ruby", "php", "java", "perl", "sh", "bash", "zsh",
    ]
    private static let genericScripts: Set<String> = [
        "index", "main", "server", "app", "start", "cli", "run", "manage", "dev",
    ]
    private static let scriptExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "mts", "py", "rb", "php"]

    /// A short name such as "next dev" or "http.server" instead of a bare "node" or "python3".
    public static func display(path: String, arguments: [String]) -> String {
        guard let first = arguments.first, !first.isEmpty else { return (path as NSString).lastPathComponent }
        // Some servers replace their arguments with a title such as "next-server (v15.1.0)".
        if first.contains(" ("), !first.hasPrefix("/") { return first.trimmingCharacters(in: .whitespaces) }

        let command = (first as NSString).lastPathComponent
        guard let interpreter = interpreterName(command) else {
            return joined(command, arguments.dropFirst().first)
        }
        var rest = arguments.dropFirst()
        while let argument = rest.first, argument.hasPrefix("-") {
            rest = rest.dropFirst()
            if argument == "-m" { return rest.first ?? interpreter }
            if ["-e", "-c", "--eval", "-p"].contains(argument) { return interpreter }
            if ["-r", "--require", "--import", "--loader", "-cp", "-classpath"].contains(argument) {
                rest = rest.dropFirst()
            }
        }
        guard let script = rest.first else { return interpreter }
        let file = (script as NSString).lastPathComponent
        let isScriptFile = scriptExtensions.contains((file as NSString).pathExtension)
        let name = isScriptFile ? (file as NSString).deletingPathExtension : file
        if genericScripts.contains(name) { return joined("\(interpreter) \(file)", rest.dropFirst().first) }
        return joined(name, rest.dropFirst().first)
    }

    /// Identifies "the same command in the same project" across restarts. Hashed because arguments can hold secrets.
    public static func keepKey(projectPath: String?, path: String, arguments: [String]) -> String {
        let command = arguments.isEmpty ? [path] : arguments
        let text = ([projectPath ?? ""] + command).joined(separator: "\0")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func interpreterName(_ command: String) -> String? {
        let name = command.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789."))
        return interpreters.contains(name) ? name : nil
    }

    private static func joined(_ name: String, _ argument: String?) -> String {
        guard let argument, argument.count <= 20,
            argument.wholeMatch(of: /[a-z][a-z:-]*/) != nil
        else { return name }
        return "\(name) \(argument)"
    }
}
