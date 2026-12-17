// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ekiben",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Ekiben", targets: ["Ekiben"]),
        .executable(name: "ekiben-cli", targets: ["EkibenCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "1.0.0"),
        // Tests only: compares rendered views with their reference images.
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing.git", from: "1.19.7"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.28.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.105.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.8.0"),
    ],
    targets: [
        .target(name: "EkibenCore", resources: [.copy("Resources/Templates")]),
        .target(name: "EkibenMCP", dependencies: [
            "EkibenCore",
            .product(name: "MCP", package: "swift-sdk"),
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "NIOCore", package: "swift-nio"),
        ]),
        .executableTarget(name: "EkibenCLI", dependencies: ["EkibenCore", .product(name: "MCP", package: "swift-sdk")]),
        .executableTarget(name: "Ekiben", dependencies: [
            "EkibenCore", "EkibenMCP", .product(name: "Sparkle", package: "Sparkle"),
        ]),
        .testTarget(name: "EkibenCoreTests", dependencies: ["EkibenCore"]),
        .testTarget(name: "EkibenTests", dependencies: ["Ekiben", "EkibenCore",
                                                        .product(name: "SnapshotTesting", package: "swift-snapshot-testing")],
                    exclude: ["__Snapshots__"]),
        .testTarget(name: "EkibenCLITests", dependencies: ["EkibenCLI", "EkibenMCP", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "EkibenMCPTests", dependencies: ["EkibenMCP", "EkibenCore", .product(name: "MCP", package: "swift-sdk")]),
    ]
)
