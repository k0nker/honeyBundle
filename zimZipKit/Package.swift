// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "zimZipKit",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "ToolRegistry", targets: ["ToolRegistry"]),
        .library(name: "ArchiveKit", targets: ["ArchiveKit"]),
        .library(name: "SharedSettings", targets: ["SharedSettings"]),
    ],
    targets: [
        .target(name: "ArchiveKit"),
        .target(name: "ToolRegistry", dependencies: ["ArchiveKit"]),
        .target(name: "SharedSettings", dependencies: ["ArchiveKit"]),
        .testTarget(name: "ArchiveKitTests", dependencies: ["ArchiveKit"]),
        .testTarget(name: "ToolRegistryTests", dependencies: ["ToolRegistry"]),
        .testTarget(name: "SharedSettingsTests", dependencies: ["SharedSettings"]),
    ]
)