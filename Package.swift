// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacKit",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacKitCore", targets: ["MacKitCore"]),
        .library(name: "MacKitLaunchAtLogin", targets: ["MacKitLaunchAtLogin"]),
        .library(name: "MacKitLifecycle", targets: ["MacKitLifecycle"]),
        .library(name: "MacKitStatusItem", targets: ["MacKitStatusItem"]),
        .library(name: "MacKitOverlay", targets: ["MacKitOverlay"]),
        .library(name: "MacKitSettingsWindow", targets: ["MacKitSettingsWindow"]),
        .library(name: "MacKitUpdater", targets: ["MacKitUpdater"]),
        .library(name: "MacKitGlass", targets: ["MacKitGlass"]),
        .library(name: "MacKitPermissions", targets: ["MacKitPermissions"]),
        .library(name: "MacKitTiming", targets: ["MacKitTiming"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.2")
    ],
    targets: [
        .target(name: "MacKitCore"),
        .target(name: "MacKitLaunchAtLogin", dependencies: ["MacKitCore"]),
        .target(name: "MacKitLifecycle"),
        .target(name: "MacKitStatusItem", dependencies: ["MacKitCore", "MacKitLifecycle"]),
        .target(name: "MacKitOverlay", dependencies: ["MacKitCore"]),
        .target(name: "MacKitSettingsWindow", dependencies: ["MacKitLifecycle"]),
        .target(
            name: "MacKitUpdater",
            dependencies: [
                "MacKitCore",
                "MacKitLifecycle",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            resources: [
                .process("Resources")
            ]
        ),
        .target(name: "MacKitGlass"),
        .target(name: "MacKitTiming"),
        .target(
            name: "MacKitPermissions",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(name: "MacKitCoreTests", dependencies: ["MacKitCore"]),
        .testTarget(name: "MacKitLifecycleTests", dependencies: ["MacKitLifecycle"]),
        .testTarget(name: "MacKitOverlayTests", dependencies: ["MacKitOverlay"]),
        .testTarget(name: "MacKitStatusItemTests", dependencies: ["MacKitCore", "MacKitLifecycle", "MacKitStatusItem"]),
        .testTarget(name: "MacKitUpdaterTests", dependencies: ["MacKitUpdater"]),
        .testTarget(name: "MacKitGlassTests", dependencies: ["MacKitGlass"]),
        .testTarget(name: "MacKitPermissionsTests", dependencies: ["MacKitPermissions"]),
        .testTarget(name: "MacKitSettingsWindowTests", dependencies: ["MacKitSettingsWindow"]),
        .testTarget(name: "MacKitTimingTests", dependencies: ["MacKitTiming"])
    ]
)
