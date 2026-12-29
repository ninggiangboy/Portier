import Foundation

public struct ContainerPort: Equatable, Sendable {
    public let containerID: String
    public let containerName: String
    public let port: Int
    public let address: String
    public let composeProject: String?
    public let service: String?
    public let directory: String?
}

public enum DockerClient {
    static let executable = CommandRunner.firstExecutable([
        "~/.kiri/bin/docker", "~/.orbstack/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
        "/Applications/Docker.app/Contents/Resources/bin/docker",
    ])

    private static let format = [
        "{{.ID}}", "{{.Names}}", "{{.Ports}}", "{{.Label \"com.docker.compose.project\"}}",
        "{{.Label \"com.docker.compose.service\"}}", "{{.Label \"com.docker.compose.project.working_dir\"}}",
    ].joined(separator: "\t")

    public static func publishedPorts() async -> [ContainerPort] {
        guard let executable else { return [] }
        let output = await CommandRunner.run(executable, ["ps", "--no-trunc", "--format", format], timeout: 3)
        return output.map(parse) ?? []
    }

    public static func stop(containerID: String) async -> Bool {
        guard let executable else { return false }
        return await CommandRunner.run(executable, ["stop", containerID], timeout: 40) != nil
    }

    static func parse(_ output: String) -> [ContainerPort] {
        output.split(separator: "\n").flatMap { line -> [ContainerPort] in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count == 6 else { return [] }
            func value(_ index: Int) -> String? { columns[index].isEmpty ? nil : columns[index] }
            var seen: Set<Int> = []
            return columns[2].components(separatedBy: ", ").flatMap(hostPorts).compactMap { address, port in
                guard seen.insert(port).inserted else { return nil }
                return ContainerPort(
                    containerID: columns[0], containerName: columns[1], port: port, address: address,
                    composeProject: value(3), service: value(4), directory: value(5))
            }
        }
    }

    /// Reads "127.0.0.1:8000-8002->80-82/tcp". Entries without "->" are not published to the host.
    private static func hostPorts(_ text: String) -> [(String, Int)] {
        guard text.hasSuffix("/tcp"), let arrow = text.range(of: "->") else { return [] }
        let host = text[..<arrow.lowerBound]
        guard let colon = host.lastIndex(of: ":") else { return [] }
        let bounds = host[host.index(after: colon)...].split(separator: "-").compactMap { Int($0) }
        guard let first = bounds.first, let last = bounds.last, first <= last else { return [] }
        return (first...last).map { (String(host[..<colon]), $0) }
    }
}
