// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Smallknock",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SmallknockSocket"),
        .executableTarget(name: "Smallknock", dependencies: ["SmallknockSocket"]),
        .executableTarget(name: "smallknock-hook", dependencies: ["SmallknockSocket"]),
        .testTarget(name: "SmallknockTests", dependencies: ["Smallknock", "SmallknockSocket"]),
    ]
)
