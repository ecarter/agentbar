// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AgentBarRunLog"),
        .target(name: "AgentBarCore", dependencies: ["AgentBarRunLog"]),
        .executableTarget(name: "AgentBar", dependencies: ["AgentBarCore"]),
        .executableTarget(name: "agentbar-run", dependencies: ["AgentBarRunLog"]),
        .testTarget(
            name: "AgentBarCoreTests",
            dependencies: ["AgentBarCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
