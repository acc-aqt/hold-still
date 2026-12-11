// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "HoldStill",
    platforms: [.macOS(.v27)],
    targets: [
        .target(name: "HoldStillCore"),
        .executableTarget(name: "HoldStill", dependencies: ["HoldStillCore"]),
        .testTarget(name: "HoldStillCoreTests", dependencies: ["HoldStillCore"]),
    ]
)
