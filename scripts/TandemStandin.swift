import AppKit
// Stands in for the Tandem app: it opens as an app does, runs the same host on the same settings, and takes it along when it quits.
final class Standin: NSObject, NSApplicationDelegate {
    let host = Process(), input = Pipe()
    func applicationDidFinishLaunching(_ n: Notification) {
        host.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Resources/host"); (host.standardInput, host.standardOutput) = (input, FileHandle.nullDevice)
        host.terminationHandler = { _ in exit(1) }
        do { try host.run() } catch { exit(2) }
    }
    func applicationWillTerminate(_ n: Notification) { host.terminationHandler = nil; try? input.fileHandleForWriting.close(); host.waitUntilExit() }
}
let app = NSApplication.shared, me = Standin()
app.delegate = me
app.setActivationPolicy(.accessory)
app.run()
