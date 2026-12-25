// swift-tools-version: 6.2
import PackageDescription

// Nook is one app. On a Mac it is drawn by SwiftUI and AppKit. Windows has neither, so there the same source is
// built on `Sources/Port`, which provides the parts of them Nook uses. NOOK_PORT=1 builds that version on a Mac,
// to compare the two (`scripts/port-check.sh`), and NOOK_PORT=bare leaves out everything of Apple's, as on Windows.
#if os(Windows)
let windows = true, port = true
#else
let windows = Context.environment["NOOK_PORT"] == "bare", port = Context.environment["NOOK_PORT"] != nil
#endif

let coreGraphics: [Target.Dependency] = windows ? ["CoreGraphics"] : []
var targets: [Target] = [
    // Pure, Sendable logic. No AppKit. Everything here is unit tested.
    .target(name: "NookCore", dependencies: coreGraphics),
    .testTarget(name: "NookTests", dependencies: ["NookCore"]),
]
if port {
    let ui: [SwiftSetting] = [.defaultIsolation(MainActor.self), .swiftLanguageMode(.v5)]
    targets.append(.target(name: "PortUI", dependencies: coreGraphics, path: "Sources/Port/PortUI", swiftSettings: ui))
    // How presses are shared out, checked on a Mac: NOOK_PORT=1 swift test --filter PortTests
    if !windows { targets.append(.testTarget(name: "PortTests", dependencies: ["PortUI"], swiftSettings: ui)) }
    // The names Nook imports. A Mac's own drawing brings the real file types with it.
    let names = ["SwiftUI", "AppKit"] + (windows ? ["UniformTypeIdentifiers"] : [])
    for name in names { targets.append(.target(name: name, dependencies: ["PortUI"], path: "Sources/Port/\(name)")) }
}
if port {
    // The app itself, from the Mac's own files. Left out are the ones that are nothing but an Apple service; the file of
    // the same name in `Windows` does that job on Windows.
    let apple = [
        "App/HotkeySystem.swift", "App/StatusItem.swift", "App/Updater.swift", "Notch/DialGlass.swift", "Notch/Sound.swift",
        "Tools/Awake/Power.swift", "Tools/Book/FrameProbe.swift", "Tools/Clipboard/ClipSession.swift", "Tools/Clipboard/ScreenPick.swift",
        "Tools/Float/FloatPlayer.swift", "Tools/Float/WebKey.swift",
        "Tools/Inbox/ChatHistory.swift", "Tools/Inbox/ContactPick.swift", "Tools/MenuBar/AXDump.swift", "Tools/MenuBar/BarScanner.swift",
        "Tools/MenuBar/MenuBarSections.swift", "Tools/MenuBar/MenuBarSettings.swift", "Tools/MenuBar/MenuBarTool.swift",
        "Tools/MenuBar/MenuBarPage.swift", "Tools/MiniCast/MiniCastViewer.swift", "Tools/Mirror/Camera.swift",
        "Tools/Plan/PlanLinks.swift", "Tools/Speak/SpeakCoach.swift", "Tools/Stats/Procs.swift", "Tools/Stats/Readers.swift",
        "Tools/Stats/StatsSampler.swift", "Tools/Wisdom/WisdomJudge.swift",
    ]
    targets.append(.executableTarget(
        name: "Nook", dependencies: ["NookCore"] + (windows ? ["SwiftUI", "AppKit", "UniformTypeIdentifiers"] : ["SwiftUI", "AppKit"]), path: "Sources/Nook", exclude: apple,
        swiftSettings: [.defaultIsolation(MainActor.self), .swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals"), .define("PORT")]
    ))
}
if windows { targets.append(.target(name: "CoreGraphics", path: "Sources/Port/CoreGraphics")) }
if !port {
    targets += [
        .target(name: "ClipSyncCore"),
        .testTarget(name: "ClipSyncCoreTests", dependencies: ["ClipSyncCore"]),
        // The app and the `nook` CLI (same binary). UI code, so main-actor by default.
        .executableTarget(
            name: "Nook",
            dependencies: ["NookCore", "ClipSyncCore"],
            exclude: ["Windows", "Tools/MiniCast/TandemScreen.swift"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // Tandem's windows, in a program that ends with the last of them (scripts/tandem-window.sh puts it together).
        .executableTarget(
            name: "TandemWindow",
            dependencies: ["NookCore"],
            path: "Sources", sources: ["TandemWindow", "Nook/Tools/MiniCast/TandemScreen.swift"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
}

let package = Package(name: "Nook", platforms: [.macOS(.v26)], targets: targets)
