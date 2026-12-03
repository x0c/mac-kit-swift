// swift-tools-version: 6.0
import Foundation
import PackageDescription

guard let revision = ProcessInfo.processInfo.environment["MACKIT_TEST_REVISION"],
      revision.count == 40,
      revision.allSatisfy({ $0.isHexDigit }) else {
    fatalError("Run scripts/check-external-permissions.sh with a full Git revision.")
}

let package = Package(
    name: "MacKitExternalPermissionConsumer",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/x0c/mac-kit-swift", revision: revision)
    ],
    targets: [
        .testTarget(
            name: "PermissionConsumerTests",
            dependencies: [.product(name: "MacKitPermissions", package: "mac-kit-swift")]
        )
    ]
)
