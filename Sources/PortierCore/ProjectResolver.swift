import Foundation

public struct ProjectResolver: Sendable {
    static let manifests = [
        "package.json", "go.mod", "Cargo.toml", "pyproject.toml", "requirements.txt", "Gemfile", "composer.json",
        "pom.xml", "build.gradle", "build.gradle.kts", "Package.swift", "mix.exs", "deno.json", "compose.yaml",
        "docker-compose.yml",
    ]

    private let home: String
    private let exists: @Sendable (String) -> Bool

    public init(
        home: String = NSHomeDirectory(),
        exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.home = home
        self.exists = exists
    }

    /// The repository containing the directory, else the nearest folder with a manifest, else the folder itself.
    public func projectRoot(for directory: String) -> String? {
        let start = (directory as NSString).standardizingPath
        guard start != "/", start != home, !isPrivate(start) else { return nil }
        var candidates: [String] = []
        var current = start
        while current != "/", current != home, !current.isEmpty {
            candidates.append(current)
            current = (current as NSString).deletingLastPathComponent
        }
        if let repository = candidates.first(where: { exists($0 + "/.git") }) { return repository }
        if let package = candidates.first(where: { folder in Self.manifests.contains { exists("\(folder)/\($0)") } }) {
            return package
        }
        return start.hasPrefix(home + "/") ? start : nil
    }

    /// Tool state such as `~/.paseo` or `~/Library` is never a project.
    private func isPrivate(_ path: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        let first = path.dropFirst(home.count + 1).prefix { $0 != "/" }
        return first.hasPrefix(".") || first == "Library"
    }
}
