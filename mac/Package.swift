// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "InterTwin",
    platforms: [.macOS(.v13)],
    targets: [
        // Everything that can be tested without a screen.
        .target(name: "InterTwinCore"),
        .executableTarget(name: "InterTwin", dependencies: ["InterTwinCore"]),
        .executableTarget(name: "DragProbe", dependencies: ["InterTwinCore"]),
        .testTarget(name: "InterTwinCoreTests", dependencies: ["InterTwinCore"]),
    ]
)
