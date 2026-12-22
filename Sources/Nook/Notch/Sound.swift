import AppKit
import CoreAudio

// What macOS says about sound and brightness. Windows has its own of this file.

typealias SoundDevice = AudioObjectID

/// The speakers or headphones in use, and how loud they are.
enum Output {
    static let none = AudioObjectID(kAudioObjectUnknown)
    /// 'vmvc': the level the volume keys move, on every kind of output.
    static let volume = AudioObjectPropertySelector(0x766D7663)
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static var device: AudioObjectID {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }
    /// Everything sound can play on: what System Settings lists.
    static var all: [AudioObjectID] {
        var a = address(kAudioHardwarePropertyDevices, scope: kAudioObjectPropertyScopeGlobal), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var can = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size), a = address(kAudioDevicePropertyDeviceCanBeDefaultDevice)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &can) == noErr && can != 0
        }
    }
    static func use(_ device: AudioObjectID) {
        var id = device, a = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
    }
    static func read(_ device: AudioObjectID) -> (Double?, Bool?) {
        var level = Float32(0), muted = UInt32(0)
        var size = UInt32(MemoryLayout<Float32>.size), a = address(volume)
        let v = AudioObjectGetPropertyData(device, &a, 0, nil, &size, &level) == noErr ? Double(level) : nil
        size = UInt32(MemoryLayout<UInt32>.size)
        a = address(kAudioDevicePropertyMute)
        let m = AudioObjectGetPropertyData(device, &a, 0, nil, &size, &muted) == noErr ? muted != 0 : nil
        return (v, m)
    }
    static func set(_ level: Double, on device: AudioObjectID) {
        var value = Float32(min(1, max(0, level))), a = address(volume)
        AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        if level > 0 { mute(false, device) }
    }
    static func mute(_ on: Bool, _ device: AudioObjectID) {
        var value = UInt32(on ? 1 : 0), a = address(kAudioDevicePropertyMute)
        AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    // MARK: Hearing it change

    /// The output itself: headphones in or out.
    static func follow(_ on: Bool, _ ear: SoundListener) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let system = AudioObjectID(kAudioObjectSystemObject)
        if on { AudioObjectAddPropertyListenerBlock(system, &a, .main, ear.block) } else { AudioObjectRemovePropertyListenerBlock(system, &a, .main, ear.block) }
    }
    /// How loud one is, and whether it is muted.
    static func listen(_ on: Bool, to device: AudioObjectID, _ ear: SoundListener) {
        guard device != none else { return }
        for selector in [volume, kAudioDevicePropertyMute] {
            var a = address(selector)
            if on { AudioObjectAddPropertyListenerBlock(device, &a, .main, ear.block) } else { AudioObjectRemovePropertyListenerBlock(device, &a, .main, ear.block) }
        }
    }
}

/// Something that wants telling when the sound changes.
final class SoundListener {
    fileprivate let block: AudioObjectPropertyListenerBlock
    init(_ act: @escaping @MainActor () -> Void) { block = { _, _ in MainActor.assumeIsolated { act() } } }
}

/// Where the Mac's sound goes.
enum Sound {
    static var output: AudioObjectID { read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(kAudioObjectUnknown)) }

    static func describe(_ device: AudioObjectID) -> (name: String, symbol: String) {
        let raw: Unmanaged<CFString>? = read(device, kAudioObjectPropertyName, nil)
        let name = raw.map { $0.takeRetainedValue() as String } ?? "Speakers"
        let way: UInt32 = read(device, kAudioDevicePropertyTransportType, 0)
        let symbol = switch true {
        case name.contains("AirPods Max"): "airpodsmax"
        case name.contains("AirPods Pro"): "airpodspro"
        case name.contains("AirPods"): "airpods.gen3"
        case way == kAudioDeviceTransportTypeBuiltIn && !name.contains("eadphone"): "speaker.wave.2.fill"
        case way == kAudioDeviceTransportTypeHDMI, way == kAudioDeviceTransportTypeDisplayPort: "tv"
        case way == kAudioDeviceTransportTypeAirPlay: "airplay.audio"
        default: "headphones"
        }
        return (name, symbol)
    }
    private static func read<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ none: T) -> T {
        var value = none, size = UInt32(MemoryLayout<T>.size)
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : none
    }
}

/// macOS has no public call for a display's brightness. If this one ever goes, brightness simply
/// isn't shown.
enum Brightness {
    private typealias Callback = @convention(c) (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void
    private typealias Register = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, Callback) -> Int32
    private typealias Unregister = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static func call<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
    private static var watching: CGDirectDisplayID?

    static func level(_ id: CGDirectDisplayID) -> Double? {
        var value = Float(0)
        guard let get = call("DisplayServicesGetBrightness", Get.self), get(id, &value) == 0 else { return nil }
        return Double(value)
    }

    static func watch(_ on: Bool) {
        if let id = watching { _ = call("DisplayServicesUnregisterForBrightnessChangeNotifications", Unregister.self)?(id, nil); watching = nil }
        guard on, let id = NSScreen.screens.compactMap({ $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              let now = level(id), let register = call("DisplayServicesRegisterForBrightnessChangeNotifications", Register.self) else { return }
        LevelWatch.shared.brightnessChanged(now)
        _ = register(id, nil) { _, _, _, _, info in
            let value = ((info as NSDictionary?)?["value"] as? NSNumber)?.doubleValue
            DispatchQueue.main.async { if let value { LevelWatch.shared.brightnessChanged(value) } }
        }
        watching = id
    }
}
