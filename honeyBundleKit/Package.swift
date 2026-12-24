// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "honeyBundleKit",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "ToolRegistry", targets: ["ToolRegistry"]),
        .library(name: "ArchiveKit", targets: ["ArchiveKit"]),
        .library(name: "SharedSettings", targets: ["SharedSettings"]),
        .library(name: "PackageKit", targets: ["PackageKit"]),
    ],
    targets: [
        .target(name: "ArchiveKit"),
        .target(name: "ToolRegistry", dependencies: ["ArchiveKit"]),
        .target(name: "SharedSettings", dependencies: ["ArchiveKit"]),
        .target(name: "PackageKit", dependencies: ["ArchiveKit"]),
        .testTarget(name: "ArchiveKitTests", dependencies: ["ArchiveKit"]),
        .testTarget(name: "ToolRegistryTests", dependencies: ["ToolRegistry"]),
        .testTarget(name: "SharedSettingsTests", dependencies: ["SharedSettings"]),
        .testTarget(name: "PackageKitTests", dependencies: ["PackageKit", "ArchiveKit"]),
    ]
)