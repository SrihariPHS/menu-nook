import AppKit
import CoreAudio
import NookCore
import SwiftUI

/// Volume and brightness, shown either side of the camera as they change. Opt-in. CoreAudio and
/// the display tell Nook when a level moves, so there is nothing to poll and nothing runs between
/// changes. With it off, no listener exists.
final class LevelWatch {
    enum Kind { case volume, muted, brightness }
    static let shared = LevelWatch()

    @Observable final class Model {
        var kind = Kind.volume
        var level = 0.0
        var shown = false
    }
    private let model = Model()
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var running = false
    private var panel: NSPanel?
    private var leave: DispatchWorkItem?
    private var lastVolume: Double?, lastMuted: Bool?
    private var lastBrightness: Double?
    private var prefs: NSObjectProtocol?
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.volumeChanged() } }
    private lazy var swapped: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.follow() } }

    func start() {
        sync()
        prefs = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    private func sync() {
        let wanted = Pref.bool(Pref.notchLevels)
        guard wanted != running else { return }
        running = wanted
        var output = Output.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let system = AudioObjectID(kAudioObjectSystemObject)
        if wanted {
            AudioObjectAddPropertyListenerBlock(system, &output, .main, swapped)
            follow()
            Brightness.watch(true)
        } else {
            AudioObjectRemovePropertyListenerBlock(system, &output, .main, swapped)
            listen(false)
            Brightness.watch(false)
            hide()
        }
    }

    private func listen(_ on: Bool) {
        guard device != kAudioObjectUnknown else { return }
        for selector in [Output.volume, kAudioDevicePropertyMute] {
            var a = Output.address(selector)
            if on { AudioObjectAddPropertyListenerBlock(device, &a, .main, changed) } else { AudioObjectRemovePropertyListenerBlock(device, &a, .main, changed) }
        }
    }

    /// The output changed (headphones in): follow the new one, quietly.
    private func follow() {
        listen(false)
        device = Output.device
        (lastVolume, lastMuted) = Output.read(device)
        listen(true)
    }

    private func volumeChanged() {
        let (volume, muted) = Output.read(device)
        guard volume != lastVolume || muted != lastMuted else { return }
        (lastVolume, lastMuted) = (volume, muted)
        show(muted == true ? .muted : .volume, muted == true ? 0 : volume ?? 0)
    }

    /// Ambient light nudges brightness all day by tiny amounts; a key press moves it a sixteenth.
    fileprivate func brightnessChanged(_ level: Double) {
        guard let last = lastBrightness else { lastBrightness = level; return }
        guard abs(level - last) > 0.035 || (panel != nil && model.kind == .brightness) else { return }
        lastBrightness = level
        show(.brightness, level)
    }

    func show(_ kind: Kind, _ level: Double) {
        let notch = AppModel.shared.notch
        if notch.isOpen {
            // Its own slider already shows it.
            if notch.state.page == "media", kind != .brightness, Pref.bool(Pref.musicVolume) { return }
            return notch.confirm("\(kind == .brightness ? "Brightness" : "Volume") \(Int((level * 100).rounded()))%", symbol: Self.symbol(kind, level))
        }
        guard let screen = NSScreen.screens.first(where: { $0.nookCutout != nil }) ?? NSScreen.main else { return }
        let wing: CGFloat = 74
        let cutout = screen.nookCutout
        let base = cutout ?? NSRect(x: screen.frame.midX - 40, y: screen.visibleFrame.maxY - 36, width: 80, height: 30)
        withAnimation(panel == nil ? nil : Motion.spring(0.26, bounce: 0)) { (model.kind, model.level) = (kind, level) }
        if panel == nil {
            let w = NSPanel(contentRect: base.insetBy(dx: -(wing + 12), dy: 0), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .nookShelf
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.hidesOnDeactivate = false
            w.animationBehavior = .none
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: LevelWings(model: model, camera: base.size, wing: wing, floating: cutout == nil))
            panel = w
            w.orderFrontRegardless()
            w.displayIfNeeded()
        }
        DispatchQueue.main.async { [model] in withAnimation(Motion.spring(0.34, bounce: 0.16)) { model.shown = true } }
        leave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    private func hide() {
        leave?.cancel()
        guard let w = panel else { return }
        withAnimation(Motion.notchClose) { model.shown = false }
        let work = DispatchWorkItem { [weak self] in
            guard let self, panel === w, !model.shown else { return }
            w.orderOut(nil)
            w.contentView = nil
            panel = nil
        }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: work)
    }

    static func symbol(_ kind: Kind, _ level: Double) -> String {
        switch kind {
        case .muted: "speaker.slash.fill"
        case .brightness: level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume: level == 0 ? "speaker.fill" : level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        }
    }
}

/// The speakers or headphones in use, and how loud they are.
enum Output {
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
}

/// The Mac's volume, for the Music page. It listens only while the slider is on screen, and some
/// outputs, such as a screen's own speakers, have no level to set.
@Observable
final class SoundLevel {
    private(set) var level: Double?
    private(set) var muted = false
    private(set) var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.read() } }
    @ObservationIgnored private lazy var swapped: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.follow() } }

    func watch(_ on: Bool) {
        var output = Output.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let system = AudioObjectID(kAudioObjectSystemObject)
        if on { AudioObjectAddPropertyListenerBlock(system, &output, .main, swapped); follow() }
        else { AudioObjectRemovePropertyListenerBlock(system, &output, .main, swapped); listen(false); device = kAudioObjectUnknown }
    }
    private func follow() { listen(false); device = Output.device; listen(true); read() }
    private func listen(_ on: Bool) {
        guard device != kAudioObjectUnknown else { return }
        for selector in [Output.volume, kAudioDevicePropertyMute] {
            var a = Output.address(selector)
            if on { AudioObjectAddPropertyListenerBlock(device, &a, .main, changed) } else { AudioObjectRemovePropertyListenerBlock(device, &a, .main, changed) }
        }
    }
    private func read() { let now = Output.read(device); (level, muted) = (now.0, now.1 == true) }
    func set(_ new: Double) { level = new; Output.set(new, on: device) }
    func toggleMute() { Output.mute(!muted, device) }
}

/// macOS has no public call for a display's brightness. If this one ever goes, brightness simply
/// isn't shown.
private enum Brightness {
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

private struct LevelWings: View {
    let model: LevelWatch.Model
    let camera: CGSize
    let wing: CGFloat
    let floating: Bool

    var body: some View {
        WingShape(shown: model.shown, camera: camera, wing: wing, floating: floating) {
            Image(systemName: LevelWatch.symbol(model.kind, model.level)).font(.system(size: 14, weight: .semibold))
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
        } right: {
            LevelLines(value: model.level, count: 8, tall: 20).frame(width: wing - 20).animation(Motion.tick, value: model.level)
        }
        .accessibilityElement()
        .accessibilityLabel(model.kind == .brightness ? "Brightness" : "Volume")
        .accessibilityValue("\(Int(model.level * 100)) percent")
    }
}

/// The camera growing a wing each side, with one thing in each.
struct WingShape<Left: View, Right: View>: View {
    let shown: Bool
    let camera: CGSize
    let wing: CGFloat
    /// The right one, when it isn't as wide as the left.
    var far: CGFloat? = nil
    var floating = false
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    var body: some View {
        let open = shown || !Motion.moves, far = far ?? wing, lean = (far - wing) / 2
        let hood = Hood(width: camera.width + (open ? wing + far : 0), height: camera.height, flare: floating ? 0 : 6, radius: floating ? camera.height / 2 : 10)
        ZStack {
            HoodShape(hood: hood, floating: floating).fill(.black).offset(x: open ? lean : 0)
            HStack(spacing: 0) {
                left().frame(width: wing)
                Color.clear.frame(width: camera.width)
                right().frame(width: far)
            }
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: lean)
            .opacity(shown ? 1 : 0)
            .blur(radius: open ? 0 : 5)
            .scaleEffect(x: open ? 1 : 0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: camera.height)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// What is going on, either side of the camera. Pointing at it opens it.
struct ActivityWings: View {
    let status: IslandShelf.Status
    let camera: CGSize
    @State private var shown = false

    var body: some View {
        let (left, right) = IslandShelf.wings(status.item)
        WingShape(shown: shown, camera: camera, wing: left, far: right) {
            if let timer = status.timer {
                CountdownLabel(timer: timer, compact: false, preview: false, cadence: CountdownCadence(mode: .ring, ringSteps: status.cameraRingSteps)) { date, _ in
                    ZStack {
                        Circle().stroke(.orange.opacity(0.28), lineWidth: 2.6)
                        Circle().trim(from: 0, to: max(0, 1 - timer.progress(at: date))).stroke(.orange, style: .init(lineWidth: 2.6, lineCap: .round)).rotationEffect(.degrees(-90))
                        if timer.state == .paused { Image(systemName: "pause.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(.orange) }
                    }
                    .frame(width: 17, height: 17)
                }
            } else if status.video != nil {
                Image(systemName: "pip.fill").font(.system(size: 14, weight: .semibold))
            } else if let item = status.item {
                LiveFace(item: item, size: 26, wide: false, full: false, preview: true)
            }
        } right: {
            if let timer = status.timer {
                CountdownLabel(timer: timer, compact: true, preview: false) { _, label in
                    Text(label).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .opacity(timer.state == .paused ? 0.55 : 1)
                }
            } else if let video = status.video {
                Image(systemName: video.video.paused ? "pause.fill" : "play.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            } else if let item = status.item {
                Text(item.text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.tail).frame(maxWidth: max(0, right - 20))
            }
        }
        .contentShape(.rect)
        .onAppear { DispatchQueue.main.async { withAnimation(Motion.notchOpen) { shown = true } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
