// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Portier",
    platforms: [.macOS(.v27)],
    targets: [
        .target(name: "PortierCore"),
        .executableTarget(
            name: "Portier", dependencies: ["PortierCore"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "PortierCoreTests", dependencies: ["PortierCore"]),
    ]
)
