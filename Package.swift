// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Turvy",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Turvy"),
        .testTarget(name: "TurvyTests", dependencies: ["Turvy"]),
    ]
)
