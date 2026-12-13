// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MomentumKit",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10)],
    products: [
        .library(name: "MomentumCore", targets: ["MomentumCore"]),
        // Momentum's MCP server, so Claude can read and change goals (scripts/install-mcp.sh).
        .executable(name: "momentum-mcp", targets: ["MomentumMCP"]),
    ],
    targets: [
        .target(name: "MomentumCore"),
        .target(name: "MomentumTools", dependencies: ["MomentumCore"]),
        .executableTarget(name: "MomentumMCP", dependencies: ["MomentumCore", "MomentumTools"]),
        .testTarget(
            name: "MomentumCoreTests",
            dependencies: ["MomentumCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "MomentumToolsTests", dependencies: ["MomentumCore", "MomentumTools"]),
    ]
)
