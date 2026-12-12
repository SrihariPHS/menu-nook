// Entry point for scripts/float-check.sh in a temporary copy of the package.
import AppKit
import NookCore
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Pref.register()
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
UserDefaults.standard.setVolatileDomain(
    [
        Pref.floatBlockAds: false, Pref.floatSnap: false, Pref.floatSubSource: "nook", Pref.floatSubPlace: "inside",
        Pref.floatPauseHidden: true,
    ], forName: UserDefaults.argumentDomain)
var issues = 0
func check(_ value: Bool, _ label: String) {
    print(value ? "PASS" : "FAIL", label)
    if !value { issues += 1 }
}
func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
@MainActor
func eventually(_ ready: () -> Bool) async {
    for _ in 0..<60 {
        if ready() { return }
        await wait(0.1)
    }
}

Task { @MainActor in
    let state = FloatWindowState(
        kind: .video, url: root.appending(path: "clip.mp4").absoluteString, title: "Nook · Playback test", x: 100,
        y: 150, width: 480, height: 270, subtitles: root.appending(path: "clip.srt").path)
    var closed = false
    var c: FloatController? = FloatController(state: state, onChange: { _ in }, onClose: { _ in closed = true })
    weak var weakWindow = c
    func hover(_ c: FloatController) {
        (c.panel.contentView as? FloatContainer)?.onHover?(true)
    }
    hover(c!)
    await eventually { c!.video.time > 0 && c!.cue.contains("First") }
    check(
        c!.video.time > 0 && c!.video.duration != nil && c!.failure == nil, "Native video playing with a duration")
    check(c!.cue.contains("First"), "SRT visible")
    func hit(_ x: Double, _ y: Double) -> NSView? {
        let view = c!.panel.contentView!
        return view.hitTest(view.convert(NSPoint(x: x, y: y), to: view.superview))
    }
    check(hit(240, 140) != nil && hit(240, 140) !== hit(240, 40), "Video and timeline have separate hit targets")
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: 240, y: 140), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c!.panel.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!
        c!.panel.sendEvent(event)
    }
    await wait(0.25)
    check(c!.video.paused, "Pause")
    c!.seek(to: 7, final: true)
    await eventually { c!.cue.contains("Second") && abs(c!.video.time - 7) < 0.25 }
    check(c!.cue.contains("Second") && abs(c!.video.time - 7) < 0.25, "Scrub and refresh subtitle")
    c!.setPinned(false)
    check(c!.panel.level == .normal, "Unpin")
    c!.setPinned(true)
    check(c!.panel.level == .floating, "Pin")
    c!.toggleMute()
    c!.setRate(1.5)
    func key(_ char: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        c!.panel.sendEvent(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c!.panel.windowNumber, context: nil,
                characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)!)
    }
    key(" ", 49)
    await wait(0.35)
    check(c!.video.muted && c!.video.rate == 1.5 && c!.video.time > 7, "Mute, rate and resume")
    c!.panel.setFrame(NSRect(x: 100, y: 150, width: 240, height: 145), display: true)
    hover(c!)
    await wait(0.45)
    let bounds = c!.panel.contentView!.bounds
    check(bounds.width < 345 && c!.controlsShown && !c!.cue.isEmpty, "Compact layout with captions")
    var pastes = 0
    c!.panel.onPaste = {
        pastes += 1
        return true
    }
    key("v", 9, .command)
    key("v", 9, .control)
    check(pastes == 2, "Command-V and Control-V routing")
    key("l", 37, .command)
    await wait(0.25)
    check(c!.linkOpen, "Command-L shows the link field")
    c!.setHidden(true)
    await wait(0.2)
    check(c!.player?.player.rate == 0 && !c!.panel.isVisible, "Hide pauses player")
    c!.setHidden(false)
    c!.close()
    c = nil
    await wait(0.5)
    check(closed && weakWindow == nil, "Window released on close")
    let invalid = FloatWindowState(kind: .video, url: root.appending(path: "absent.mp4").absoluteString)
    let failed = FloatController(state: invalid, onChange: { _ in }, onClose: { _ in })
    await eventually { failed.failure != nil }
    check(failed.failure != nil, "Missing file shows a recovery action")
    failed.close()
    let web = FloatWeb(video: true, mobile: false, nookSubtitles: true)
    let panel = FloatingPanel(resizable: true)
    panel.contentView = web.view
    panel.setFrame(NSRect(x: 80, y: 130, width: 480, height: 270), display: true)
    panel.orderFrontRegardless()
    var webStatus = VideoStatus()
    web.onState = { webStatus = $0 }
    let clip = try! Data(contentsOf: root.appending(path: "clip.mp4")).base64EncodedString()
    web.view.loadHTMLString(
        "<html><body><video muted autoplay playsinline controls src='data:video/mp4;base64,\(clip)'></video></body></html>",
        baseURL: nil)
    web.watch(true)
    await eventually { webStatus.duration != nil }
    // WebKit may load paused. Exercise the same Play command as the visible controller.
    if webStatus.paused { web.playPause() }
    await eventually { webStatus.time > 0 }
    check(webStatus.duration != nil && webStatus.time > 0, "WebKit video discovery and playback")
    web.pauseMedia()
    web.seek(to: 9)
    web.setRate(1.25)
    await eventually { webStatus.paused && abs(webStatus.time - 9) < 0.4 && webStatus.rate == 1.25 }
    check(
        webStatus.paused && abs(webStatus.time - 9) < 0.4 && webStatus.rate == 1.25, "WebKit pause, scrub and speed"
    )
    web.tearDown()
    panel.orderOut(nil)
    exit(issues == 0 ? 0 : 1)
}
app.run()
