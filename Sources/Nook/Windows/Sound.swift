import AppKit

// What Windows says about sound and brightness: the Mac's `Notch/Sound.swift`, over here.

typealias SoundDevice = Int

/// The speakers or headphones in use, and how loud they are.
enum Output {
    static let none = 0
    static var device: SoundDevice { Windows.values("sound.now").whole("device") ?? none }
    /// Everything sound can play on.
    static var all: [SoundDevice] { Windows.list("sound.all").compactMap { $0.whole("device") } }
    static func use(_ device: SoundDevice) { Windows.call("sound.use", ["device": device]) }
    static func read(_ device: SoundDevice) -> (Double?, Bool?) { let v = Windows.values("sound.level", ["device": device]); return (v.number("level"), v["muted"].map { _ in v.yes("muted") }) }
    static func set(_ level: Double, on device: SoundDevice) { Windows.call("sound.set", ["device": device, "level": min(1, max(0, level))]); if level > 0 { mute(false, device) } }
    static func mute(_ on: Bool, _ device: SoundDevice) { Windows.call("sound.mute", ["device": device, "on": on]) }

    static func follow(_ on: Bool, _ ear: SoundListener) { Windows.stop(ear.output); ear.output = on ? Windows.on("sound.device") { _ in ear.act() } : nil }
    static func listen(_ on: Bool, to device: SoundDevice, _ ear: SoundListener) { Windows.stop(ear.level); ear.level = on && device != none ? Windows.on("sound.level") { _ in ear.act() } : nil }
}

/// Something that wants telling when the sound changes.
final class SoundListener {
    fileprivate let act: () -> Void
    fileprivate var output: Windows.Ear?, level: Windows.Ear?
    init(_ act: @escaping @MainActor () -> Void) { self.act = act }
}

/// Where the sound goes.
enum Sound {
    static var output: SoundDevice { Output.device }
    static func describe(_ device: SoundDevice) -> (name: String, symbol: String) {
        let v = Windows.values("sound.name", ["device": device]), name = v.text("name") ?? "Speakers"
        let symbol = switch true {
        case name.contains("AirPods Max"): "airpodsmax"
        case name.contains("AirPods Pro"): "airpodspro"
        case name.contains("AirPods"): "airpods.gen3"
        case v.text("kind") == "headphones": "headphones"
        case v.text("kind") == "screen": "tv"
        default: "speaker.wave.2.fill"
        }
        return (name, symbol)
    }
}

enum Brightness {
    private static var ear: Windows.Ear?
    static func watch(_ on: Bool) {
        Windows.stop(ear); ear = nil
        guard on, let now = Windows.values("screen.brightness").number("level") else { return }
        LevelWatch.shared.brightnessChanged(now)
        ear = Windows.on("screen.brightness") { if let level = $0.number("level") { LevelWatch.shared.brightnessChanged(level) } }
    }
}
