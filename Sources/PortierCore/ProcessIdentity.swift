import Foundation

/// Recognises agents, terminals and installed apps from an executable path and its arguments.
public enum ProcessIdentity {
    static let terminalApps: [(bundle: String, name: String)] = [
        ("Ghostty.app", "Ghostty"), ("Terminal.app", "Terminal"), ("iTerm.app", "iTerm2"),
        ("WezTerm.app", "WezTerm"), ("kitty.app", "kitty"), ("Alacritty.app", "Alacritty"),
        ("Warp.app", "Warp"), ("Visual Studio Code.app", "VS Code"), ("Cursor.app", "Cursor"),
        ("Windsurf.app", "Windsurf"), ("Zed.app", "Zed"),
    ]

    static let terminalPrograms: [String: String] = [
        "ghostty": "Ghostty", "Apple_Terminal": "Terminal", "iTerm.app": "iTerm2", "WezTerm": "WezTerm",
        "WarpTerminal": "Warp", "vscode": "VS Code", "zed": "Zed", "tmux": "tmux",
    ]

    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu"]

    static let containerRuntimes: Set<String> = [
        "com.docker.backend", "com.docker.vpnkit", "kiri", "OrbStack Helper", "limactl", "colima",
        "podman", "gvproxy", "docker-proxy", "ssh",
    ]

    public static func isShell(_ record: ProcessRecord) -> Bool { shells.contains(record.executableName) }

    public static func agentKind(path: String, arguments: [String]) -> OpenerKind? {
        let command = ((arguments.first ?? path) as NSString).lastPathComponent
        let executable = (path as NSString).lastPathComponent
        if executable == "claude" || command == "claude" || path.contains("/claude/versions/") { return .claudeCode }
        if arguments.dropFirst().prefix(3).contains(where: { $0.contains("@anthropic-ai/claude-code/") }) {
            return .claudeCode
        }
        if executable == "opencode" || command == "opencode" { return .opencode }
        return nil
    }

    /// opencode runs every session through one background server that outlives the sessions.
    public static func isSharedOpencodeService(_ arguments: [String]) -> Bool {
        arguments.contains("serve") && arguments.contains("--service")
    }

    public static func isPaseo(path: String) -> Bool { path.contains("/Paseo.app/") }

    public static func terminalName(path: String) -> String? {
        if (path as NSString).lastPathComponent == "tmux" { return "tmux" }
        return terminalApps.first { path.contains("/\($0.bundle)/") }?.name
    }

    /// The outermost `.app` bundle containing the executable, ignoring developer tools shipped inside Xcode.
    public static func appBundle(path: String) -> String? {
        guard !path.contains("/Contents/Developer/"), let range = path.range(of: ".app/Contents/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    public static func isSystemOrInstalledApp(path: String, home: String = NSHomeDirectory()) -> Bool {
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/"].contains(where: path.hasPrefix) { return true }
        guard let bundle = appBundle(path: path) else { return false }
        return bundle.hasPrefix("/Applications/") || bundle.hasPrefix(home + "/Applications/")
    }

    public static func isContainerRuntime(_ record: ProcessRecord) -> Bool {
        containerRuntimes.contains(record.executableName)
    }
}
