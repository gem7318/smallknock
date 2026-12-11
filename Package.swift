// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Smallknock",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SmallknockSocket"),
        // Hook inspection, hook installation and stored settings, shared by the app and the command line tool.
        .target(name: "SmallknockShared"),
        .target(name: "SmallknockCLI", dependencies: ["SmallknockShared", "SmallknockSocket"]),
        .executableTarget(name: "Smallknock", dependencies: ["SmallknockSocket", "SmallknockShared"]),
        .executableTarget(name: "smallknock-hook", dependencies: ["SmallknockSocket", "SmallknockShared"]),
        .executableTarget(name: "smallknock-cli", dependencies: ["SmallknockCLI"]),
        .testTarget(
            name: "SmallknockTests",
            dependencies: ["Smallknock", "SmallknockSocket", "SmallknockShared", "SmallknockCLI"]
        ),
    ]
)
