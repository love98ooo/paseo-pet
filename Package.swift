// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PaseoPet",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "PaseoPet", resources: [.copy("Resources/codex.webp")]),
        .testTarget(name: "PaseoPetTests", dependencies: ["PaseoPet"], resources: [.copy("Fixtures")]),
    ]
)
