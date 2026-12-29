import Foundation

public struct KeptItem: Codable, Hashable, Identifiable, Sendable {
    public let key: String
    public let name: String
    public let project: String?

    public init(key: String, name: String, project: String?) {
        self.key = key
        self.name = name
        self.project = project
    }

    public var id: String { key }
}

public struct SavedState: Codable, Equatable, Sendable {
    public struct SavedOrigin: Codable, Equatable, Sendable {
        public let process: ProcessKey
        public let origin: Origin

        public init(process: ProcessKey, origin: Origin) {
            self.process = process
            self.origin = origin
        }
    }

    public var idleMinutes = 30
    public var kept: [KeptItem] = []
    public var origins: [SavedOrigin] = []
    /// Ports already announced, and processes the user chose to ignore, so a restart does not repeat them.
    public var notified: Set<String> = []
    public var dismissed: Set<ProcessKey> = []

    public init() {}
}

public struct StateStore: Sendable {
    let file: URL

    public init(
        file: URL = URL.applicationSupportDirectory.appending(path: "Portier/state.json")
    ) {
        self.file = file
    }

    public func load() -> SavedState {
        guard let data = try? Data(contentsOf: file) else { return SavedState() }
        if let state = try? JSONDecoder().decode(SavedState.self, from: data) { return state }
        // Keep an unreadable file for inspection instead of overwriting the user's list on the next save.
        let backup = file.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: file, to: backup)
        return SavedState()
    }

    public func save(_ state: SavedState) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
