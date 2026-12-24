import AppKit

// The battery and sleep, as Windows has them: the Mac's `Tools/Awake/Power.swift`, over here.

enum Power {
    /// Battery percent (nil on a desktop) and whether it's running on battery.
    static func read() -> (percent: Int?, onBattery: Bool) { let v = Windows.values("power.read"); return (v.whole("percent"), v.yes("onBattery")) }
}
final class PowerListener {
    private var ear: Windows.Ear?
    init(_ act: @escaping () -> Void) { ear = Windows.on("power.changed") { _ in act() } }
    func stop() { Windows.stop(ear); ear = nil }
}
struct KeepAwake {
    let screen: Bool
    init?(screen: Bool) { self.screen = screen; Windows.call("power.awake", ["on": true, "screen": screen]) }
    func stop() { Windows.call("power.awake", ["on": false]) }
}
/// With the lid closed, Windows does what its own power settings say. Nook sets just that one, for this user, and puts it back.
enum LidHelper {
    static var installed: Bool { true }
    @discardableResult static func set(_ on: Bool) -> Bool { Windows.values("power.lid", ["on": on]).yes("ok") }
    static var sleepDisabled: Bool { Windows.values("power.lid").yes("stays") }
    static func install(_ done: @escaping @MainActor (Bool) -> Void) { done(true) }
    static func uninstall(_ done: @escaping @MainActor (Bool) -> Void) { set(false); done(true) }
}
