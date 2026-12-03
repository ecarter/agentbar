// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentBar",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "AgentBarRunLog"),
        .target(name: "AgentBarCore", dependencies: ["AgentBarRunLog"]),
        .executableTarget(
            name: "AgentBar",
            dependencies: ["AgentBarCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "agentbar-run", dependencies: ["AgentBarRunLog"]),
        .testTarget(
            name: "AgentBarCoreTests",
            dependencies: ["AgentBarCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
