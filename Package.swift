// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nook",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure, Sendable logic. No AppKit. Everything here is unit tested.
        .target(name: "NookCore"),
        .target(name: "ClipSyncCore"),
        .testTarget(name: "ClipSyncCoreTests", dependencies: ["ClipSyncCore"]),
        // The app and the `nook` CLI (same binary). UI code, so main-actor by default.
        .executableTarget(
            name: "Nook",
            dependencies: ["NookCore", "ClipSyncCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "NookTests", dependencies: ["NookCore"]),
    ]
)
