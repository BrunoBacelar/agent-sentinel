// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentSentinel",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AgentSentinel", targets: ["AgentSentinel"]),
        .executable(name: "agent-sentinel", targets: ["AgentSentinelCLI"]),
        .executable(name: "AgentSentinelHelper", targets: ["AgentSentinelHelper"])
    ],
    targets: [
        .target(name: "AgentSentinelCore"),
        .executableTarget(name: "AgentSentinel", dependencies: ["AgentSentinelCore"], resources: [.process("Resources")]),
        .executableTarget(name: "AgentSentinelCLI", dependencies: ["AgentSentinelCore"]),
        .executableTarget(name: "AgentSentinelHelper", dependencies: ["AgentSentinelCore"]),
        .testTarget(name: "AgentSentinelCoreTests", dependencies: ["AgentSentinelCore"])
    ],
    swiftLanguageModes: [.v5]
)
