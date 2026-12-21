// swift-tools-version: 6.2
import PackageDescription

// Nook is one app. On a Mac it is drawn by SwiftUI and AppKit. Windows has neither, so there the same source is
// built on `Sources/Port`, which provides the parts of them Nook uses. NOOK_PORT=1 builds that version on a Mac,
// to compare the two (`scripts/port-check.sh`).
#if os(Windows)
let windows = true, port = true
#else
let windows = false, port = Context.environment["NOOK_PORT"] != nil
#endif

let coreGraphics: [Target.Dependency] = windows ? ["CoreGraphics"] : []
var targets: [Target] = [
    // Pure, Sendable logic. No AppKit. Everything here is unit tested.
    .target(name: "NookCore", dependencies: coreGraphics),
    .testTarget(name: "NookTests", dependencies: ["NookCore"]),
]
if windows { targets.append(.target(name: "CoreGraphics", path: "Sources/Port/CoreGraphics")) }
if !port {
    targets += [
        .target(name: "ClipSyncCore"),
        .testTarget(name: "ClipSyncCoreTests", dependencies: ["ClipSyncCore"]),
        // The app and the `nook` CLI (same binary). UI code, so main-actor by default.
        .executableTarget(
            name: "Nook",
            dependencies: ["NookCore", "ClipSyncCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
}

let package = Package(name: "Nook", platforms: [.macOS(.v26)], targets: targets)
