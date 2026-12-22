import AppKit

// One binary, two modes. Run as `nook` (the CLI symlink) or with arguments, it's a short-lived
// CLI client; launched as Nook.app, it's the menu bar app. LaunchServices only passes
// `-`-prefixed flags, so a plain first argument always means the CLI.
let arguments = Array(CommandLine.arguments.dropFirst())
let invokedAsCLI = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "nook"
if invokedAsCLI || arguments.first.map({ !$0.hasPrefix("-") }) == true {
    Pref.register() // so reads see the same defaults as the app
    exit(CLI.run(arguments))
}

#if PORT
if Shots.out != nil {
    Shots.begin()
    #if canImport(Darwin)
    NSApplication.shared.run()
    #endif
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
