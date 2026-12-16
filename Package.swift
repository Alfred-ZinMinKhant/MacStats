// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacStats",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "MacStats", dependencies: ["CSMC"]),
        .testTarget(name: "MacStatsTests", dependencies: ["MacStats"]),
    ]
)
