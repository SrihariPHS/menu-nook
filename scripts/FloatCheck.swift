// Entry point for scripts/float-check.sh in a temporary copy of the package.
import AppKit
import PDFKit
import AVFoundation
import SwiftUI
import NookCore
import WebKit
import Network

let app = NSApplication.shared
let qaPasteboard = NSPasteboard.withUniqueName()
app.setActivationPolicy(.accessory)
Pref.register()
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
UserDefaults.standard.setVolatileDomain(
    [
        Pref.floatBlockAds: false, Pref.floatSnap: false, Pref.floatSubSource: "nook", Pref.floatSubPlace: "inside",
        Pref.floatPauseHidden: true,
        Pref.timerBanner: false, Pref.timerMenuBar: MenuBarCountdown.seconds.rawValue, Pref.notchOpen: "click", Pref.notchType: false, Pref.onboarded: true,
        Pref.preferIsland: false, Pref.notchActivity: true,
        Pref.planAgenda: false, Pref.planReminders: false, Pref.menuBarHide: false, Pref.miniCastShow: true, Pref.awakeShow: true,
        Pref.floatShow: true, Pref.feedsShow: true, Pref.feedSites: "x,pinterest",
        Pref.liveKinds: "timer,video", Pref.liveShape: "notch", Pref.liveTimers: "next",
        Pref.floatRestore: false, "float.edgeDrop": true,
        Pref.clipboardShow: true, Pref.clipboardKeep: "large", Pref.clipboardWatch: "often",
    ], forName: UserDefaults.argumentDomain)
var issues = 0
/// ONLY="island hover" runs just those parts of the notch checks, and nothing before them.
let only = (ProcessInfo.processInfo.environment["ONLY"] ?? "").split(separator: " ").map(String.init)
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

@MainActor
func inspectCorners(_ view: NSView, _ name: String, glass: Bool = false) {
    let w = Int(view.bounds.width), h = Int(view.bounds.height)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if view.isFlipped { ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1) }
    view.layer!.render(in: ctx)
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    let clear = [1, w - 2].allSatisfy { x in
        [1, h - 2].allSatisfy { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.01 }
    }
    // A software CALayer snapshot omits the Window Server's glass. Check the visible
    // foreground and the entire transparent gutter around that card instead of its tint.
    let filled = (bitmap.colorAt(x: w / 2, y: h / 2)?.alphaComponent ?? 0) > 0.9
    let visible = !glass ? filled : stride(from: 20, to: h - 20, by: 4).contains { y in
        stride(from: 28, to: w - 28, by: 4).contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9 }
    }
    let gutter = !glass || (0..<h).allSatisfy { y in
        [2, 8, w - 9, w - 3].allSatisfy { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.01 }
    }
    check(clear && visible && gutter, name + " has transparent corners")
    try? bitmap.representation(using: .png, properties: [:])?.write(to: root.appending(path: name + ".png"))
}

final class DragInfo: NSObject, NSDraggingInfo {
    var springLoadingHighlight: NSSpringLoadingHighlight = .none
    func resetSpringLoading() {}
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage? = nil
    var draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSource: Any? = nil
    var draggingSequenceNumber = 10
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor
func click(_ window: NSWindow, _ point: NSPoint) {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        window.sendEvent(event)
    }
}

@MainActor
func keyPress(_ panel: NSWindow, _ key: UInt16, _ char: String, modifiers: NSEvent.ModifierFlags = []) {
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                    context: nil, characters: char, charactersIgnoringModifiers: char,
                                    isARepeat: false, keyCode: key)!)
}

@MainActor
func checkAutomaticDrops() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    func offers() -> Set<DropSpot> { FloatDrop.offers(board, internalDrag: false) }
    let clip = root.appending(path: "clip.mp4"), document = root.appending(path: "Notes.pdf")
    for name in ["Notes.pdf", "Photo.png", "Data.zip", "Track.mp3", "Captions.srt", "Manual.txt"] {
        board.clearContents()
        board.writeObjects([root.appending(path: name) as NSURL])
        check(offers() == [.tray, .airdrop], "\(name) can be kept or sent, never floated")
    }
    board.clearContents()
    board.writeObjects([clip as NSURL, document as NSURL])
    check(offers() == [.tray, .airdrop] && FloatDrop.urls(board).count == 2, "A mixed drag stays together and off Float")
    board.clearContents()
    board.writeObjects([clip as NSURL])
    check(offers() == [.float, .tray, .airdrop], "A movie can go anywhere")
    check(FloatDrop.offers(board, internalDrag: true) == [.tray, .airdrop], "A drag from inside Nook can't float itself")
    for value in ["selected words", "Notes.pdf", "/tmp/test.mov", "user@example.org", "file:///tmp/private", "not a URL", "portrait.png", ""] {
        board.clearContents()
        board.setString(value, forType: .string)
        check(offers().isEmpty, "Ordinary text and paths don't open the notch")
    }
    for value in ["https://example.org/article", "https://youtu.be/aqz-KE-bpKQ", "x.com/NASA"] {
        board.clearContents()
        board.setString(value, forType: .string)
        check(offers() == [.float] && FloatDrop.urls(board).first == FloatURL.pastedLink(value), "A complete link can float")
    }
    board.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
    check(offers().isEmpty, "Concealed text is ignored on drag")
}

@MainActor
func testButton(_ view: NSView?) -> NSStatusBarButton? {
    guard let view else { return nil }
    if let b = view as? NSStatusBarButton { return b }
    for child in view.subviews {
        if let found = testButton(child) { return found }
    }
    return nil
}

@MainActor
func sheet(_ notch: NotchController) -> NSWindow? { NSApp.windows.first { $0.isVisible && notch.owns($0) } }

/// The windows that would get a click there, the front one first. Other apps' windows are left out: a notification, a menu or the
/// Nook you use can be in front at any moment, and says nothing about this one.
@MainActor
func under(_ point: NSPoint) -> [Int] {
    let ours = Set(NSApp.windows.map(\.windowNumber))
    var found: [Int] = [], n = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
    for _ in 0..<400 where n != 0 { if ours.contains(n) { found.append(n) }; n = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: n) }
    return found
}
/// Every page, every way in, and typing.
@MainActor
func checkNotchPages(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch, plan = model.tool("plan") as! PlanTool, timers = model.tool("timer") as! TimerTool
    notch.show(on: screen, keyboard: true)
    defer { notch.hide(animated: false); timers.stopAll() }
    await wait(0.3)
    guard let w = sheet(notch) else { return check(false, "Notch is visible for navigation") }
    let frame = w.frame
    check(w.isKeyWindow && notch.state.page == "home" && notch.state.progress == 1, "A shortcut opens Home at once with the keyboard")
    check(frame.maxY == (screen.nookConnection == nil ? screen.visibleFrame.maxY - 6 : screen.frame.maxY) &&
          abs(frame.midX - (screen.nookConnection?.midX ?? screen.frame.midX)) <= 1, "It hangs from the camera")
    check(w.level == .nookShelf && w.level.rawValue < NSWindow.Level.popUpMenu.rawValue, "It doesn't count as an open macOS menu")
    let places = NotchController.places
    // Mirror would switch the camera on.
    for (i, place) in places.enumerated() where place.id != "mirror" {
        if i < 9 { keyPress(w, UInt16(18 + i), String(i + 1), modifiers: .command) } else { notch.select(place.id, keyboard: true) }
        await wait(0.16)
        let size = notch.state.size
        check(notch.state.page == place.id && w.frame == frame && size.width >= 240 && size.height > 60 &&
              size.width <= NotchController.canvas.width, place.name + " opens in place")
    }
    notch.select("home", keyboard: true)
    await wait(0.15)
    func type(_ text: String) async -> NSTextView? {
        keyPress(w, 0, String(text.prefix(1)))
        await wait(0.2)
        let field = w.firstResponder as? NSTextView
        field?.insertText(String(text.dropFirst()), replacementRange: NSRange(location: NSNotFound, length: 0))
        await wait(0.08)
        return field
    }
    let field = await type("25m tea")
    check(field?.string == "25m tea" && notch.state.query == "25m tea", "Typing on Home keeps every letter")
    keyPress(w, 36, "\r")
    await wait(0.2)
    check(timers.soonest?.duration == 1500 && timers.soonest?.name == "tea" && notch.state.query.isEmpty && notch.isOpen, "Return starts the timer that was typed")
    _ = await type("Review a draft")
    keyPress(w, 36, "\r")
    await wait(0.2)
    check(plan.todos.first?.title == "Review a draft", "Other words become a to-do")
    _ = await type("awake")
    keyPress(w, 36, "\r")
    await wait(0.25)
    check(notch.state.page == "awake" && notch.state.query.isEmpty, "A tool's name opens it")
    _ = await type("half a thought")
    keyPress(w, 53, "\u{1B}")
    await wait(0.15)
    check(notch.state.query.isEmpty && notch.state.page == "awake" && plan.todos.count == 1, "Escape drops the line and nothing else")
    keyPress(w, 53, "\u{1B}")
    await wait(0.15)
    check(notch.state.page == "home" && notch.isOpen, "Escape goes back to Home")
    keyPress(w, 45, "n", modifiers: .command)
    await wait(0.3)
    check(notch.state.page == "plan" && plan.tab == .note && w.firstResponder is NSTextView, "Command-N is ready for a note"); if !(w.firstResponder is NSTextView) || plan.tab != .note { print("  page", notch.state.page, "tab", plan.tab, "first", String(describing: w.firstResponder)) }
    keyPress(w, 53, "\u{1B}")
    await wait(0.15)
    // Clear parts of the window belong to what's behind it.
    await wait(0.3)
    let hood = NSPoint(x: frame.midX, y: frame.maxY - notch.state.size.height + 8), clear = NSPoint(x: frame.midX, y: frame.minY + 40)
    if CGSessionCopyCurrentDictionary().map({ ($0 as NSDictionary)["CGSSessionScreenIsLocked"] != nil }) == true { print("SKIP Click-through, behind a lock screen") }
    else {
        let solid = under(hood), empty = under(clear)
        check(solid.first == w.windowNumber && !empty.contains(w.windowNumber), "Clicks pass through where nothing is drawn")
    }
    keyPress(w, 53, "\u{1B}")
    await wait(0.5)
    check(!notch.isOpen && sheet(notch) == nil, "Escape on Home puts the notch away")
    notch.show(on: screen)
    await wait(0.12)
    notch.hide()
    await wait(0.06)
    notch.show(on: screen)
    await wait(0.5)
    check(notch.isOpen && sheet(notch) != nil && notch.state.progress == 1, "An interrupted dismissal reopens")
    notch.hide()
    await wait(0.6)
    check(sheet(notch) == nil && !notch.isOpen, "Closed, nothing is mounted")
}

/// A timer beside the camera, then under it.
@MainActor
func checkAttached(_ model: AppModel, _ screen: NSScreen) async {
    guard let gap = screen.nookCutout else { return print("SKIP Physical camera not available") }
    let notch = model.notch, timers = model.tool("timer") as! TimerTool, prefs = UserDefaults.standard
    LiveCenter.shared.start()
    let initial = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    let t = timers.add(seconds: 1225, name: "")
    defer {
        timers.stop(t.id)
        notch.hide(animated: false)
        prefs.setVolatileDomain(initial, forName: UserDefaults.argumentDomain)
        notch.configureIslands(on: [], mode: "never")
    }
    for place in ["beside", "below"] {
        var config = initial
        config[Pref.notchPlace] = place
        prefs.setVolatileDomain(config, forName: UserDefaults.argumentDomain)
        notch.configureIslands(on: [screen], mode: "always", integrateCamera: true)
        await wait(0.45)
        guard let live = NSApp.windows.first(where: { $0.title == "Nook Live Activity" && $0.isVisible }) else { check(false, "Activity shows " + place); continue }
        check(live.frame.midX == gap.midX && (place == "beside" ? live.frame.maxY == gap.maxY && live.frame.width > gap.width : live.frame.maxY == gap.minY),
              "The timer sits \(place) the camera")
        let wasOpen = notch.isOpen
        click(live, NSPoint(x: live.frame.width - 19, y: live.frame.height / 2))
        await wait(0.3)
        print("INFO right side pressed:", timers.soonest?.state == .paused ? "paused" : notch.isOpen ? "opened" : "nothing")
        check(!wasOpen && (timers.soonest?.state == .paused || notch.isOpen), "Pressing the activity does something " + place)
        if timers.soonest?.state == .paused { timers.resume(t.id) }
        notch.hide(animated: false)
        notch.show(on: screen)
        await wait(0.4)
        check(!live.isVisible, "The open notch replaces the activity")
        notch.hide(animated: false)
        await wait(0.2)
        check(notch.islands?.hasAttachedActivity(on: screen) == true, "Closing brings it back")
    }
}

/// Music and videos: only the page on screen watches playback.
@MainActor
func checkMedia(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch, tool = model.tool("float") as! FloatTool
    defer { notch.hide(animated: false); tool.closeAll() }
    _ = tool.open(root.appending(path: "clip.mp4").absoluteString, kind: .video)
    await eventually { tool.activeVideo?.player?.player.currentItem?.status == .readyToPlay }
    guard let video = tool.activeVideo, let movie = video.player else { return check(false, "Video is ready") }
    (video.panel.contentView as? FloatContainer)?.onHover?(false)
    notch.show(on: screen, keyboard: true, page: "media")
    await wait(0.6)
    check(movie.watchingTime, "Music follows the video's timeline while it's open")
    notch.hide(animated: false)
    await wait(0.3)
    check(!movie.watchingTime, "Closing releases the timeline")
}

/// AirDrop names what it can't send instead of beeping. Sends nothing: an app is never sendable.
@MainActor func checkAirDrop(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    defer { notch.hide(animated: false) }
    // A file nobody may read: AirDrop is never even asked, so its window can't appear.
    let locked = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "locked.txt")
    try? "x".write(to: locked, atomically: true, encoding: .utf8)
    chmod(locked.path, 0)
    defer { chmod(locked.path, 0o644); try? FileManager.default.removeItem(at: locked) }
    AirDrop.send([locked])
    await eventually { notch.state.page == "alert" }
    let card = notch.ringing.items.first?.card
    check(notch.state.page == "alert" && card?.title.contains("locked.txt") == true && card?.subtitle.contains("permission") == true,
          "AirDrop says why it can't send a file (\(card?.title ?? "nothing"): \(card?.subtitle ?? ""))")
}

/// NOOK_LOOK=<folder> saves a picture of the top middle of the screen at each moment worth looking at.
@MainActor func look(_ name: String, _ screen: NSScreen, settle: Double = 0.9) async {
    guard let dir = ProcessInfo.processInfo.environment["NOOK_LOOK"] else { return }
    await wait(settle)
    let f = screen.frame, w: CGFloat = 900, h: CGFloat = 420, mid = f.midX - (ProcessInfo.processInfo.environment["NO_CAMERA"] == nil ? 0 : 200)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-R", "\(Int(mid - w / 2)),0,\(Int(w)),\(Int(h))", "\(dir)/\(name).png"]
    try? p.run(); p.waitUntilExit()
}

/// Each island shape at rest, pointed at, with a timer, and opening into Nook. NO_CAMERA=1 NOOK_LOOK=<folder> ONLY=looks.
@MainActor func checkLooks(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch, timers = model.tool("timer") as! TimerTool
    LiveCenter.shared.start()
    func island() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Island" && $0.isVisible } }
    let prefs = UserDefaults.standard, usual = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { prefs.setVolatileDomain(usual, forName: UserDefaults.argumentDomain); notch.hide(animated: false); notch.configureIslands(on: [], mode: "never"); timers.stopAll() }
    // A light menu bar and page behind it, as on a Mac without a notch, so nothing else on screen shows in the pictures.
    let back = NSPanel(contentRect: NSRect(x: screen.frame.midX - 650, y: screen.frame.maxY - 220, width: 900, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    back.level = NSWindow.Level(rawValue: NSWindow.Level.nookShelf.rawValue - 1); back.ignoresMouseEvents = true
    let page = NSView(); page.wantsLayer = true; page.layer?.backgroundColor = CGColor(gray: 0.97, alpha: 1)
    let bar = CALayer(); bar.backgroundColor = CGColor(red: 0.86, green: 0.87, blue: 0.9, alpha: 1); bar.frame = CGRect(x: 0, y: 196, width: 900, height: 24)
    let photo = CAGradientLayer(); photo.colors = [CGColor(red: 0.2, green: 0.45, blue: 0.8, alpha: 1), CGColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 1)]
    (photo.startPoint, photo.endPoint) = (CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)); photo.frame = CGRect(x: 380, y: 0, width: 520, height: 196)
    page.layer?.addSublayer(photo); page.layer?.addSublayer(bar); back.contentView = page
    if ProcessInfo.processInfo.environment["NOOK_LOOK"] != nil { back.orderFrontRegardless() }
    defer { back.orderOut(nil) }
    for form in IslandForm.allCases {
        prefs.setVolatileDomain(usual.merging([Pref.islandShape: form.rawValue, Pref.island: "always"]) { $1 }, forName: UserDefaults.argumentDomain)
        notch.configureIslands(on: [screen], mode: "always")
        await wait(0.4)
        guard let pill = island() else { check(false, "\(form): the island shows"); continue }
        check((pill.contentView as? IslandBody)?.face.look.form == form, "\(form): selected shape reaches the live panel")
        check(pill.hasShadow == false, "\(form): no shadow")
        await look("\(form)-1-rest", screen)
        (pill.contentView as? IslandBody)?.hover(true); await look("\(form)-2-pointed", screen); (pill.contentView as? IslandBody)?.hover(false)
        let timer = timers.add(seconds: 1255, name: "Tea")
        await wait(0.6)
        let live = model.notch.islands?.frame(on: screen) ?? .zero
        check(live.width > 90 && live.width < 220, "\(form): grows to fit the timer (\(live.width))")
        await look("\(form)-3-timer", screen)
        notch.clickTopEdge(on: screen, modifiers: [])
        await wait(0.08); await look("\(form)-4-opening", screen, settle: 0)
        await wait(0.6); await look("\(form)-5-open", screen)
        check(notch.isOpen, "\(form): opens out of it")
        notch.hide(); await wait(0.9)
        timers.stop(timer.id); await wait(0.6)
        await look("\(form)-6-back", screen)
        check(island()?.isVisible == true, "\(form): comes back after closing")
    }
}

@MainActor func checkIsland(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let tool = model.tool("float") as! FloatTool
    let timers = model.tool("timer") as! TimerTool
    LiveCenter.shared.start()
    func island() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Island" && $0.isVisible } }
    func sheet() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Notch" && $0.isVisible } }
    defer {
        notch.hide(animated: false)
        notch.configureIslands(on: [], mode: "never")
        timers.stopAll()
        tool.closeAll()
    }
    // On a camera display this is the floating island, so the notch opens from there too.
    let prefs = UserDefaults.standard, usual = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    prefs.setVolatileDomain(usual.merging([Pref.preferIsland: true]) { $1 }, forName: UserDefaults.argumentDomain)
    defer { prefs.setVolatileDomain(usual, forName: UserDefaults.argumentDomain) }
    notch.configureIslands(on: [screen], mode: "activity")
    await wait(0.25)
    check(island() == nil, "Activity mode keeps an idle screen clear")
    let timer = timers.add(seconds: 1255, name: "Private title")
    await wait(0.45)
    guard let pill = island() else { return check(false, "Timer wakes island") }
    await look("island-timer", screen)
    check(!pill.isKeyWindow && pill.frame == NotchLayout.island(screen: screen.frame, visible: screen.visibleFrame, form: IslandShelf.form, camera: screen.nookCutout != nil),
          "Island stays below menus and never takes focus")
    // Where its button and its body are drawn now: it grows to fit what is in it.
    func button(_ w: NSWindow) -> CGPoint {
        let r = notch.islands?.frame(on: screen) ?? w.frame
        return CGPoint(x: r.maxX - w.frame.minX - IslandShelf.pillTransportInset - IslandShelf.pillTransportWidth / 2, y: w.frame.height / 2)
    }
    func body(_ w: NSWindow) -> CGPoint { CGPoint(x: (notch.islands?.frame(on: screen) ?? w.frame).minX - w.frame.minX + 24, y: w.frame.height / 2) }
    check(pill.level == .nookShelf && pill.level.rawValue < NSWindow.Level.popUpMenu.rawValue,
          "Island doesn't count as an open macOS menu")
    click(pill, button(pill))
    await wait(0.3)
    check(timers.soonest?.state == .paused && !notch.isOpen, "Island pauses a timer without expanding")
    click(pill, button(pill))
    await wait(0.3)
    check(timers.soonest?.state == .running, "Island resumes a timer")
    click(pill, body(pill))
    await wait(0.52)
    // NO_CAMERA moves the island aside so it can be seen; the notch still opens in the middle.
    let aside = ProcessInfo.processInfo.environment["NO_CAMERA"] != nil
    check(notch.isOpen && sheet()?.frame.maxY == pill.frame.maxY && (aside || sheet()?.frame.midX == pill.frame.midX) && !pill.isVisible,
          "Island expands in place with its top edge fixed")
    await look("island-open", screen)
    notch.hide()
    await wait(0.8)
    check(pill.isVisible && sheet() == nil, "Closing Quick Actions restores the island")
    timers.stop(timer.id)
    await wait(0.25)
    check(island() == nil, "Island disappears when the last timer ends")
    _ = tool.open(root.appending(path: "clip.mp4").absoluteString, kind: .video)
    await eventually { tool.activeVideo?.player?.player.currentItem?.status == .readyToPlay && island() != nil }
    guard let player = tool.activeVideo, let movie = player.player, let media = island() else {
        return check(false, "Video wakes island")
    }
    (player.panel.contentView as? FloatContainer)?.onHover?(false)
    await wait(0.42)
    await look("island-video", screen)
    check(movie.watchingPlayback && !movie.watchingTime, "A compact media island observes play state without a time observer")
    click(media, button(media))
    await wait(0.25)
    check(movie.player.rate == 0 && player.video.paused && !notch.isOpen, "Island pauses a movie in one click")
    click(media, body(media))
    await wait(0.4)
    check(!movie.watchingTime && notch.isOpen, "Opening Home from the island follows no timeline, since it shows none")
    notch.hide()
    await wait(0.8)
    check(!movie.watchingTime && movie.watchingPlayback, "Collapsing the island releases its timeline")
    notch.configureIslands(on: [screen], mode: "never")
    await wait(0.28)
    check(island() == nil && !movie.watchingPlayback, "Turning off the island stops all its media observers")
    tool.closeAll()
    notch.configureIslands(on: [screen], mode: "always")
    await wait(0.28)
    check(island() != nil, "Always mode keeps a small launcher available")
    await look("island-idle", screen)
}

@MainActor
func checkCameraHover(_ model: AppModel, _ screen: NSScreen) async {
    guard let gap = screen.nookCutout else { return }
    let notch = model.notch
    let prefs = UserDefaults.standard
    let settings = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    defer {
        notch.hide(animated: false)
        prefs.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    }
    let top = NSPoint(x: gap.midX, y: gap.maxY)
    notch.entered(screen, pointer: { top })
    await wait(0.24)
    check(!notch.isOpen, "Click-only mode ignores a parked pointer")
    var hover = settings
    hover[Pref.notchOpen] = "hover"
    hover[Pref.notchHoverDelay] = 0.11
    prefs.setVolatileDomain(hover, forName: UserDefaults.argumentDomain)
    await wait(0.2)
    notch.entered(screen, pointer: { top })
    notch.left()
    await wait(0.2)
    check(!notch.isOpen, "Crossing the camera briefly cancels hover")
    let previous = NSApp.keyWindow
    notch.entered(screen, pointer: { top })
    await wait(0.35)
    check(notch.isOpen && NSApp.keyWindow === previous, "Dwelling at the screen edge opens Home without taking keyboard focus")
    notch.clickLauncher(on: screen)
    await wait(0.2)
    check(notch.owns(NSApp.keyWindow), "Clicking a hover preview takes keyboard focus")
    notch.clickLauncher(on: screen)
    await wait(0.3)
    check(!notch.isOpen, "Clicking the camera again dismisses the panel")
}

@MainActor
func checkNotchAndDrops() async {
    let model = AppModel.shared
    let tool = model.tool("float") as! FloatTool
    let timers = model.tool("timer") as! TimerTool
    let notch = model.notch
    let board = DragInfo()
    tool.start()
    defer {
        board.draggingPasteboard.releaseGlobally()
        notch.hide(animated: false)
        tool.edge?.stop()
        tool.closeAll()
    }
    guard let target = tool.edge, let screen = NSScreen.main else { return check(false, "Float has a drop destination") }
    board.draggingPasteboard.writeObjects([root.appending(path: "clip.mp4") as NSURL])
    let status = NSStatusBar.system.statusItem(withLength: 24)
    target.attach(to: status.button!)
    let receiver = status.button!.subviews.last!
    board.draggingSourceOperationMask = .move
    check(receiver.draggingEntered(board).isEmpty && !receiver.performDragOperation(board), "Move-only drops cannot move a file")
    board.draggingSourceOperationMask = .copy
    board.draggingSource = target
    check(!FloatDrop.offers(board.draggingPasteboard, internalDrag: true).contains(.float), "A drag inside Nook cannot float a movie again")
    board.draggingSource = nil
    check(receiver.draggingEntered(board) == .copy, "The menu bar icon accepts a copied movie")
    receiver.draggingExited(board)
    board.draggingSourceOperationMask = .link
    check(receiver.draggingEntered(board) == .link && receiver.performDragOperation(board), "Link-only drag sources are supported")
    NSStatusBar.system.removeStatusItem(status)
    await eventually { tool.state.windows.count == 1 }
    check(tool.state.windows.count == 1, "The drop opens one window")
    guard let id = tool.state.windows.first?.id, let video = tool.controller(id) else { return check(false, "Drop produced a video window") }
    await eventually { video.player?.player.currentItem?.status == .readyToPlay }
    check(video.isVideo && video.player?.player.currentItem?.status == .readyToPlay, "Movie drop reaches the native decoder")
    let keyBefore = NSApp.keyWindow
    notch.show(on: screen)
    await wait(0.5)
    guard let panel = sheet(notch) else { return check(false, "Notch appears on command") }
    check(keyBefore === NSApp.keyWindow && !panel.isKeyWindow, "A preview leaves keyboard focus in place (\(keyBefore?.title ?? "none") → \(NSApp.keyWindow.map { "\(type(of: $0)) \($0.title) \($0.frame)" } ?? "none"), notch \(panel.isKeyWindow), held \(notch.state.held))")
    notch.clickLauncher(on: screen)
    await wait(0.15)
    check(panel.isKeyWindow && notch.state.held && !notch.state.pinned, "A click keeps it open and takes the keyboard")
    notch.hide(animated: false)
    for progress in stride(from: CGFloat(0), through: 1, by: 0.125) {
        let hood = Hood.at(progress, rest: CGSize(width: 179, height: 32), open: CGSize(width: 780, height: 232))
        let path = HoodShape(hood: hood).path(in: CGRect(x: 0, y: 0, width: 940, height: 720))
        check(path.contains(CGPoint(x: 470 - 88, y: 1)) && path.contains(CGPoint(x: 470 + 88, y: 1)) && path.boundingRect.minY == 0,
              "The camera stays covered at \(progress)")
    }
    tool.close(id)
    let parts: [(String, () async -> Void)] = [
        ("media", { await checkMedia(model, screen) }), ("pages", { await checkNotchPages(model, screen) }),
        ("attached", { await checkAttached(model, screen) }), ("island", { await checkIsland(model, screen) }), ("looks", { await checkLooks(model, screen) }), ("airdrop", { await checkAirDrop(model, screen) }),
        ("shelf", { await checkShelfGestures(model, screen) }), ("parking", { await checkParking(model, screen) }),
        ("clipboard", { await checkClipboardPanel(model) }),
    ]
    for (name, run) in parts where only.isEmpty ? name != "looks" : only.contains(name) { await run() }
}

/// Dragging onto the closed camera and the open notch.
@MainActor
func checkParking(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch, tool = model.tool("float") as! FloatTool
    notch.hide(animated: false)
    guard let gap = screen.nookCutout else { return print("SKIP No hardware camera") }
    guard let camera = NSApp.windows.first(where: { $0.isVisible && $0.frame.insetBy(dx: -1, dy: -1).contains(gap) && $0.frame.width < gap.width + 3 && $0.level == .nookShelf }),
          let receiver = camera.contentView else { return check(false, "Camera drop receiver is mounted: \(gap) in \(NSApp.windows.filter { $0.level == .nookShelf }.map { ($0.frame, $0.isVisible) })") }
    let document = root.appending(path: "clip.srt"), movie = root.appending(path: "clip.mp4")
    let drag = DragInfo()
    drag.draggingDestinationWindow = camera
    defer {
        drag.draggingPasteboard.releaseGlobally()
        notch.tray.items.clear()
        notch.hide(animated: false)
        tool.closeAll()
    }
    notch.tray.items.clear()
    drag.draggingPasteboard.writeObjects([document as NSURL])
    check(receiver.draggingEntered(drag) == .copy && notch.state.page == "drop" && notch.state.spot == .tray, "A document over the camera opens the notch on the tray")
    check(receiver.performDragOperation(drag), "It can be let go right there")
    await wait(0.4)
    check(notch.state.page == "tray" && NotchController.Tray().items.files == [document.standardizedFileURL], "The tray keeps it across a fresh load")
    guard let w = sheet(notch), let host = w.contentView else { return check(false, "The tray is showing") }
    notch.pin()
    keyPress(w, 51, "\u{7F}")
    await wait(0.15)
    check(notch.tray.items.files.isEmpty && FileManager.default.fileExists(atPath: document.path), "Delete forgets the file and leaves the original")
    keyPress(w, 6, "z", modifiers: .command)
    await wait(0.15)
    check(notch.tray.items.files.count == 1, "Command-Z brings it back")
    drag.draggingSequenceNumber += 1
    drag.draggingDestinationWindow = w
    drag.draggingPasteboard.clearContents()
    drag.draggingPasteboard.writeObjects([movie as NSURL])
    func over(_ spot: Int) -> NSDragOperation {
        drag.draggingLocation = NSPoint(x: w.frame.width / 2 + [-122, 108, 230][spot] * notch.state.scale, y: w.frame.height - 90)
        return host.draggingUpdated(drag)
    }
    _ = host.draggingEntered(drag)
    await wait(0.4)
    check(over(0) == .copy && notch.state.spot == .float && over(1) == .copy && notch.state.spot == .tray && over(2) == .copy && notch.state.spot == .airdrop,
          "A movie can float, stay or be sent, by where it's held")
    drag.draggingLocation = NSPoint(x: w.frame.width / 2, y: w.frame.height - 90)
    check(host.draggingUpdated(drag) == .copy && notch.state.spot == .float, "Let go straight under the camera, a movie plays")
    host.draggingExited(drag)
    await wait(0.4)
    check(notch.state.page == "tray" && notch.isOpen && notch.state.spot == nil, "Leaving goes back to where you were")
    drag.draggingSequenceNumber += 1
    _ = host.draggingEntered(drag)
    await wait(0.3)
    _ = over(0)
    check(host.performDragOperation(drag), "Float accepts the movie")
    await eventually { tool.state.windows.count == 1 }
    check(tool.state.windows.count == 1 && !notch.isOpen, "It plays in its own window and the notch makes way")
}

@MainActor
func checkClipboardPanel(_ model: AppModel) async {
    let store = JSONStore<ClipHistory>.appSupport("clipboard")
    precondition(store.url.path.hasPrefix(root.path + "/") && qaPasteboard.name != NSPasteboard.general.name)
    let history = ClipHistory(clips: (0..<1000).map { Clip(text: "Sample \($0)", app: nil, bundle: nil, at: .now) })
    try! store.save(history)
    let tool = ClipboardTool()
    tool.start()
    let before = CACurrentMediaTime()
    let host = NSHostingView(rootView: ClipboardPage(tool: tool).frame(width: 720, height: 420).background(.black))
    let window = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    window.contentView = host
    window.center()
    window.orderFrontRegardless()
    window.display()
    print("Clipboard 1000 rows first display ms", Int((CACurrentMediaTime() - before) * 1000))
    await wait(0.3)
    let start = CACurrentMediaTime()
    qaPasteboard.clearContents()
    qaPasteboard.setString("Fresh sample", forType: .string)
    for _ in 0..<40 {
        if tool.history.clips.first?.text == "Fresh sample" { break }
        await wait(0.01)
    }
    print("Clipboard visible capture ms", Int((CACurrentMediaTime() - start) * 1000))
    check(tool.history.clips.first?.text == "Fresh sample", "Open clipboard notices a copy without an app switch")
    if let id = tool.history.clips.first?.id { tool.togglePin(id) }
    check(tool.history.clips.first?.pinned == true, "A clip can be pinned")
    qaPasteboard.clearContents()
    qaPasteboard.setString("Excluded", forType: .string)
    qaPasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    tool.check()
    check(tool.history.clips.first?.text == "Fresh sample", "Concealed copies stay out of history")
    tool.clear()
    window.orderOut(nil)
    window.contentView = nil
    tool.willTerminate()
    check(store.load().value?.clips.map(\.text) == ["Fresh sample"], "Only the pinned copy survives Clear and reload")
}

nonisolated final class ScrollSample: NSEvent, @unchecked Sendable {
    var part: NSEvent.Phase = .began
    var dx: CGFloat = 0
    var point: NSPoint = .zero
    override var type: NSEvent.EventType { .scrollWheel }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var isDirectionInvertedFromDevice: Bool { true }
    override var locationInWindow: NSPoint { point }
    override var phase: NSEvent.Phase { part }
    override var momentumPhase: NSEvent.Phase { [] }
    override var scrollingDeltaX: CGFloat { dx }
    override var scrollingDeltaY: CGFloat { 0 }
}

@MainActor
func checkShelfGestures(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let book = model.tool("book") as! BookTool
    for title in ["Blue skies", "A quiet morning", "Reading"] {
        let url = root.appending(path: title + ".pdf")
        var rect = CGRect(x: 0, y: 0, width: 320, height: 480)
        let ctx = CGContext(url as CFURL, mediaBox: &rect, nil)!
        ctx.beginPDFPage(nil)
        ctx.fill(rect)
        ctx.endPDFPage()
        ctx.closePDF()
        book.add(url: url)
    }
    notch.show(on: screen)
    defer { notch.hide(animated: false) }
    await wait(0.5)
    guard let w = NSApp.windows.first(where: { notch.owns($0) && $0.isVisible }) as? FloatingPanel,
          let host = w.contentView else { return check(false, "Home opens for shelf gestures") }
    // Book is wherever its catcher answers.
    var spot = NSPoint.zero
    for x in stride(from: CGFloat(20), to: host.bounds.width, by: 6) {
        let p = host.convert(NSPoint(x: x, y: host.isFlipped ? 100 : host.bounds.height - 100), to: nil)
        if (host.hitTest(host.superview?.convert(p, from: nil) ?? p) as? TileCatcher.CatcherView)?.handlers?.id == "book" { spot = NSPoint(x: p.x + 30, y: p.y); break }
    }
    check(spot != .zero, "Home shows the book")
    @MainActor func swipe(_ pt: NSPoint, cancelled: Bool = false) {
        let event = ScrollSample()
        event.point = pt
        _ = w.onScroll?(event)
        event.part = .changed
        event.dx = -60
        _ = w.onScroll?(event)
        event.part = cancelled ? .cancelled : .ended
        event.dx = 0
        _ = w.onScroll?(event)
    }
    let initial = book.state.currentID
    swipe(spot, cancelled: true)
    await wait(0.15)
    check(book.state.currentID == initial && notch.state.page == "home", "Cancelled swipe keeps selection")
    swipe(spot)
    await wait(0.4)
    check(book.state.currentID != initial && notch.state.page == "home", "Horizontal Book swipe advances shelf only")
    let second = book.state.currentID
    for (kind, dx) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseDragged, 44.0), (.leftMouseUp, 44.0)] {
        w.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: spot.x + dx, y: spot.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!)
    }
    await wait(0.4)
    check(book.state.currentID != second && notch.state.page == "home", "Pointer drag switches book")
    // The day, left of the timer, belongs to no list or dial.
    swipe(NSPoint(x: w.frame.width / 2 - notch.state.size.width / 2 + 60, y: w.frame.height - 100))
    await wait(0.4)
    check(notch.state.page == NotchController.places[1].id, "A two-finger swipe elsewhere turns the page")
}

@MainActor
func checkWindowMovement(_ c: FloatController) async {
    let panel = c.panel
    let start = panel.frame
    c.beginMove()
    c.move(by: CGSize(width: 34, height: 17), flags: [])
    let free = panel.frame
    check(c.snapHint == nil && free.origin != start.origin, "Drag freely when automatic snapping is off")
    panel.onModifiersChanged?(.command)
    let preview = c.snapHint?.frame
    check(c.snapHint?.isVisible == true && c.snapHint?.ignoresMouseEvents == true, "Command previews the nearest corner without stealing clicks")
    panel.onModifiersChanged?([.command, .option])
    check(c.snapHint?.isVisible == false, "Option removes a preview during the drag")
    c.endMove(flags: .option)
    check(panel.frame == free && c.state.x == free.minX && panel.onModifiersChanged == nil && c.snapHint == nil,
          "Free placement persists and releases the preview")
    c.beginMove()
    c.move(by: .zero, flags: .command)
    c.endMove(flags: .command)
    await wait(0.45)
    check(panel.frame == preview && c.state.y == panel.frame.minY, "Release lands at the preview and saves the position")
    let landed = panel.frame
    c.beginMove()
    c.move(by: CGSize(width: 50, height: 25), flags: .command)
    keyPress(panel, 53, "\u{1B}")
    await wait(0.45)
    check(panel.frame == landed && c.snapHint == nil, "Cancelling a drag restores the last position")
    panel.setFrame(start, display: true)
}

@MainActor
func checkPlayerOptions(_ c: FloatController) async {
    let panel = c.panel
    guard let safe = panel.screen?.visibleFrame else { return check(false, "Visible screen for player options") }
    let previous = panel.frame, minimum = panel.minSize
    panel.minSize = NSSize(width: 230, height: 128)
    c.player?.player.pause()
    await eventually { c.video.paused }
    for i in [3, 1, 0, 2] {
        let name = FloatTool.cornerNames[i].lowercased()
        let (x, y) = FloatURL.corner(i, size: (237, 133), screen: (safe.minX, safe.minY, safe.width, safe.height), margin: 0)
        panel.setFrame(NSRect(x: x, y: y, width: 237, height: 133), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        await wait(0.2)
        (panel.contentView as? FloatContainer)?.onHover?(true)
        await wait(0.35)
        check(c.controlsShown, "Playback controls are visible at " + name)
        click(panel, NSPoint(x: panel.frame.width - 26, y: panel.frame.height - 24))
        await wait(0.48)
        check(c.optionsOpen, "Ellipsis opens at " + name)
        if let popup = NSApp.windows.first(where: { $0.isVisible && $0.parent === panel }), let body = popup.contentView {
            let controls = body.subviews.filter { !$0.isHidden && !$0.bounds.isEmpty }
            let inside = body.bounds.insetBy(dx: 12, dy: 8)
            check(safe.contains(popup.frame) && !controls.isEmpty && controls.allSatisfy { inside.contains($0.frame) },
                  "All playback options fit the glass at the " + name + " screen edge")
            if i == 3 {
                for (index, rate) in [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2].enumerated() {
                    click(popup, body.convert(NSPoint(x: 52.5 + CGFloat(index) * 42.8, y: 72.5), to: nil))
                    await wait(0.22)
                    check(c.video.rate == rate && c.player?.player.defaultRate == Float(rate) && c.optionsOpen,
                          "Speed " + VideoTime.rate(rate) + " is clickable")
                }
                c.setRate(1)
            }
        } else { check(false, "Playback options appear at " + name) }
        c.optionsOpen = false
        await wait(0.4)
    }
    panel.minSize = minimum
    panel.setFrame(previous, display: true)
}

Task { @MainActor in
    if !only.isEmpty { await checkNotchAndDrops(); print("\(issues) failed"); exit(issues == 0 ? 0 : 1) }
    check(MenuBarSections.smallLength >= 20, "Menu bar divider has room for a comfortable target")
    check(!(MenuBarTool().menu()?.items.contains { $0.title == "Show Hidden Icons" } ?? true), "Inactive divider omits the reveal action")
    check(FeedsTool().name == "Websites" && FeedsTool.primary == .x, "Websites' first site is the one its shortcut opens")
    let mark = NSBitmapImageRep(data: Brand.x.image.tiffRepresentation!)!
    check((mark.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05, "The X symbol has no outer square")
    check(Shortcut(stored: Pref.string(Pref.shortcutX))?.label == "⌥↑", "X shortcut defaults to Option-Up")
    check(Brand.x.image.isTemplate, "X uses a tintable symbol without a background")
    checkAutomaticDrops()
    let dropTool = FloatTool()
    for corner in FloatTool.cornerKeys {
        if case .forward = dropTool.cli(NookCommand(tool: "float", action: "corner", args: [corner, "2"])) {
            check(true, "CLI accepts " + corner)
        } else { check(false, "CLI accepts " + corner) }
    }
    for args in [[], ["north"], ["top-left", "0"], ["top-left", "1", "2"]] {
        if case .failure = dropTool.cli(NookCommand(tool: "float", action: "corner", args: args)) {
            check(true, "CLI rejects invalid corner or window number")
        } else { check(false, "CLI rejects invalid corner or window number") }
    }
    check(!dropTool.acceptsDrop([root.appending(path: "notes.pdf")]), "Float rejects unrelated drops")
    check(dropTool.acceptsDrop([root.appending(path: "clip.mp4")]), "Float accepts movie drops")
    let board = NSPasteboard.withUniqueName()
    board.setString("https://youtu.be/dQw4w9WgXcQ", forType: .string)
    check(FloatDrop.links(board).first.map(FloatURL.looksLikeVideo) == true, "Dragged YouTube text becomes video")
    board.clearContents()
    board.setString("private text", forType: .string)
    check(FloatDrop.links(board).isEmpty, "Unrelated drag text stays local")
    board.clearContents()
    board.writeObjects([root.appending(path: "clip.mp4") as NSURL])
    check(FloatDrop.links(board).first?.isFileURL == true, "Finder movie drops reach Float")
    board.releaseGlobally()
    let sampleMail = MailReader.script + """
    \nconst messages = Array.from({length:50}, (_,i) => ({dateReceived:()=>new Date(),
        sender:()=>'Channel', readStatus:()=>i>0, subject:()=> i === 10 || i === 40 ? 'Creator is live' : 'News',
        messageId:()=>{if(i===1)throw Error('missing');return 'fixture-'+i;}}));
    JSON.stringify([JSON.parse(headers({messages},false,false)),JSON.parse(headers({messages},true,false))])
    """
    let mail = Process(), pipe = Pipe()
    mail.executableURL = URL(filePath: "/usr/bin/osascript")
    mail.arguments = ["-l", "JavaScript", "-e", sampleMail]
    mail.standardOutput = pipe
    try! mail.run()
    let results = try! JSONDecoder().decode([[MailHeader]].self, from: pipe.fileHandleForReading.readDataToEndOfFile())
    check(results[0].count == 8 && results[0][0].unread && results[0][1].messageID == "", "Mail previews tolerate missing IDs")
    check(results[1].map(\.messageID) == ["fixture-10"], "Stream alerts search only recent subjects")
    let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Exercise the visible player")
    let state = FloatWindowState(
        kind: .video, url: root.appending(path: "clip.mp4").absoluteString, title: "Nook · Playback test", x: 100,
        y: 150, width: 480, height: 270, subtitles: root.appending(path: "clip.srt").path)
    var closed = false
    var c: FloatController? = FloatController(state: state, onChange: { _ in }, onClose: { _ in closed = true })
    weak var weakWindow = c
    @MainActor func hover(_ c: FloatController) {
        (c.panel.contentView as? FloatContainer)?.onHover?(true)
    }
    hover(c!)
    await eventually { c!.player!.player.currentTime().seconds > 0 && c!.player!.player.rate > 0 }
    hover(c!)
    if c!.player!.player.rate == 0 { c!.togglePlay() }
    c!.seek(to: 1, final: true)
    await eventually { c!.video.time > 0 && c!.cue.contains("First") }
    hover(c!)
    check(
        c!.video.time > 0 && c!.video.duration != nil && c!.failure == nil, "Native video playing with a duration")
    check(c!.cue.contains("First"), "SRT visible")
    @MainActor func hit(_ x: Double, _ y: Double) -> NSView? {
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
    hover(c!)
    check(c!.video.paused && c!.player!.player.rate == 0, "Pause")
    hover(c!)
    inspectCorners(c!.panel.contentView!, "Player")
    c!.seek(to: 7, final: true)
    await eventually { c!.cue.contains("Second") && abs(c!.video.time - 7) < 0.25 }
    check(c!.cue.contains("Second") && abs(c!.video.time - 7) < 0.25, "Scrub and refresh subtitle")
    c!.setPinned(false)
    check(c!.panel.level == .normal, "Unpin")
    c!.setPinned(true)
    check(c!.panel.level == .floating, "Pin")
    c!.toggleMute()
    c!.setRate(1.5)
    @MainActor func key(_ char: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        c!.panel.sendEvent(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c!.panel.windowNumber, context: nil,
                characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)!)
    }
    key(" ", 49)
    await eventually { c!.player!.player.currentTime().seconds > 7.1 }
    hover(c!)
    await wait(0.15)
    check(c!.video.muted && c!.video.rate == 1.5 && c!.video.time > 7, "Mute, rate and resume")
    c!.panel.setFrame(NSRect(x: 100, y: 150, width: 240, height: 145), display: true)
    hover(c!)
    await wait(0.45)
    hover(c!)
    let bounds = c!.panel.contentView!.bounds
    check(bounds.width < 345 && c!.controlsShown && !c!.cue.isEmpty, "Compact layout with captions")
    await wait(0.3)
    inspectCorners(c!.panel.contentView!, "Compact")
    await checkWindowMovement(c!)
    await checkPlayerOptions(c!)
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
    check(!Motion.moves || c!.panel.alphaValue == 0, "Window resumes through Book flight")
    await wait(0.55)
    check(c!.panel.isVisible && c!.panel.alphaValue == 1, "Window lands at full opacity")
    c!.setHidden(true)
    await wait(0.08)
    c!.setHidden(false)
    await wait(0.55)
    check(c!.panel.isVisible && c!.panel.alphaValue == 1 && !c!.state.hidden, "Reversing a flight keeps the window visible")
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
    _ = try? await web.view.evaluateJavaScript("window.dispatchEvent(new Event('yt-navigate-finish'))")
    await wait(0.55)
    check(webStatus.paused, "Reapplying the video layout preserves a deliberate pause")
    web.suspendMedia(true)
    web.suspendMedia(true)
    await wait(0.16)
    _ = try? await web.view.evaluateJavaScript("document.querySelector('video').play().catch(() => {}); true")
    await wait(0.4)
    let mediaStopped = try? await web.view.evaluateJavaScript("document.querySelector('video').currentTime") as? Double
    check(abs((mediaStopped ?? 0) - 9) < 0.25, "Hidden media cannot restart itself")
    web.suspendMedia(false)
    await wait(0.25)
    if webStatus.paused { web.playPause() }
    await eventually { webStatus.time > 9.25 }
    check(webStatus.time > 9.25, "Web playback is available again when shown")
    web.tearDown()
    panel.orderOut(nil)
    let feed = FloatWeb(video: false, mobile: true, nookSubtitles: false)
    panel.contentView = feed.view
    panel.orderFrontRegardless()
    feed.view.loadHTMLString("""
        <body style="margin:0;overflow:hidden"><main style="height:100vh;overflow-y:auto">
        <section style="height:3500px">Nested feed</section></main></body>
        """, baseURL: nil)
    await eventually { !feed.view.isLoading }
    feed.autoScroll(110)
    await wait(0.8)
    let position = try? await feed.view.evaluateJavaScript("document.querySelector('main').scrollTop") as? Double
    check((position ?? 0) > 15, "Nested feed moves")
    FloatWeb.downloads = root.appending(path: "Landed"); try? FileManager.default.createDirectory(at: FloatWeb.downloads, withIntermediateDirectories: true)
    for _ in 0..<2 {
        _ = try? await feed.view.evaluateJavaScript("(function(){const a=document.createElement('a');a.download='hello.txt';a.href='data:text/plain,hi there';document.body.append(a);a.click();a.remove()})()")
        await wait(1)
    }
    let landed = (try? FileManager.default.contentsOfDirectory(atPath: FloatWeb.downloads.path))?.sorted() ?? []
    check(landed == ["hello 2.txt", "hello.txt"] && (try? String(contentsOf: FloatWeb.downloads.appending(path: "hello.txt"), encoding: .utf8)) == "hi there", "A site's downloads land, and never over another file: \(landed)")
    check(!feed.view.isLoading && feed.view.url?.scheme != "data", "Downloading leaves the page where it was")
    // It has kept moving during the downloads, so look again at the moment of the scroll.
    let held = try? await feed.view.evaluateJavaScript("window.dispatchEvent(new WheelEvent('wheel'));document.querySelector('main').scrollTop") as? Double
    await wait(0.35)
    let stopped = try? await feed.view.evaluateJavaScript("document.querySelector('main').scrollTop") as? Double
    check((held ?? 0) > (position ?? 0) && abs((stopped ?? -100) - (held ?? 0)) < 9, "Manual scrolling takes over")
    _ = try? await feed.view.evaluateJavaScript("""
        document.body.innerHTML = '<article data-testid="tweet"><div data-testid="tweetText">SPOILER post</div></article><article data-testid="tweet"><div data-testid="User-Name">@ok</div></article>';
        """)
    _ = try? await feed.view.evaluateJavaScript(XFilter.script(enabled:true, words:"spoiler, @notok", reposts:false))
    let matches = try? await feed.view.evaluateJavaScript("document.querySelectorAll('[data-nook-exclude]').length") as? Int
    check(matches == 1, "Only matching posts are hidden")
    _ = try? await feed.view.evaluateJavaScript("""
        document.body.insertAdjacentHTML('beforeend', '<article data-testid="tweet"><div data-testid="User-Name">@notok</div></article><article data-testid="tweet"><div data-testid="User-Name">@notokay</div></article>');
        """)
    let updated = try? await feed.view.evaluateJavaScript("document.querySelectorAll('[data-nook-exclude]').length") as? Int
    check(updated == 2, "New posts are filtered by exact account")
    _ = try? await feed.view.evaluateJavaScript(XFilter.script(enabled:false, words:"", reposts:false))
    let restored = try? await feed.view.evaluateJavaScript("document.querySelectorAll('[data-nook-exclude]').length") as? Int
    check(restored == 0, "Disabling filters restores all posts")
    feed.tearDown()
    panel.orderOut(nil)
    let file = root.appending(path: "test-page.html")
    try! "<input placeholder='Search'>".write(to: file, atomically: true, encoding: .utf8)
    let page = FloatController(state: .init(kind:.web, url:file.absoluteString), onChange:{_ in}, onClose:{_ in})
    await wait(0.7)
    let pageView = page.panel.contentView!
    check(page.panel.resizeIncrements == NSSize(width: 1, height: 1), "Page has nonzero system resize increments")
    page.panel.setFrame(NSRect(x: 786, y: 93, width: 397, height: 700), display: true)
    check(page.panel.frame.height == 700 && page.panel.frame.minY.isFinite, "Single-point resize keeps finite height")
    for width in [396.0, 252.0, 720.0] {
        page.panel.setContentSize(CGSize(width:width, height:530))
        pageView.layoutSubtreeIfNeeded()
        (pageView as? FloatContainer)?.onHover?(false)
        await wait(0.25)
        if width == 252 { inspectCorners(pageView, "Page") }
        let bar = pageView.subviews.first { $0 is NSHostingView<FloatBar> }
        check(bar?.isHidden == false && page.web!.view.frame.maxY == bar?.frame.minY &&
              bar?.frame.maxY == pageView.bounds.maxY, "Page header clears search at \(width)pt")
    }
    let beforeSignIn = page.state.url
    _ = try? await page.web!.view.evaluateJavaScript("""
        location.href = 'https://accounts.google.com/gsi/select?origin=https%3A%2F%2Fx.com'
        """)
    await eventually { page.xHelp }
    check(page.xHelp && page.state.url == beforeSignIn, "X popup leaves the timeline intact")
    page.panel.setContentSize(CGSize(width: 396, height: 700))
    await wait(0.45)
    inspectCorners(pageView, "XHelp")
    page.dismissXHelp()
    check(!page.xHelp && page.state.url == beforeSignIn, "X sign-in help dismisses without navigation")
    // X can request a native app while a normal, interactive page is already loaded.
    _ = try? await page.web!.view.evaluateJavaScript("document.querySelector('input').value='draft'; location.href = 'twitter://timeline'")
    await wait(0.5)
    let inputRemains = try? await page.web!.view.evaluateJavaScript("!!document.querySelector('input')") as? Bool
    check(page.failure == nil && page.state.url == beforeSignIn && inputRemains == true, "Unsupported app URL leaves the document usable")
    let unsupported = URLError(.unsupportedURL)
    page.web!.webView(page.web!.view, didFailProvisionalNavigation: nil, withError: unsupported)
    check(page.failure == nil, "Late unsupported URL error preserves the page")
    page.web!.webView(page.web!.view, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
    await wait(0.4)
    let header = pageView.subviews.first { $0 is NSHostingView<FloatBar> }
    check(page.failure?.contains("internet connection") == true && header?.isHidden == false &&
          page.web!.view.isHidden, "Real network error keeps the toolbar and covers the page")
    inspectCorners(pageView, "PageError")
    page.setWebFailure(nil)
    let draft = try? await page.web!.view.evaluateJavaScript("document.querySelector('input').value") as? String
    check(!page.web!.view.isHidden && draft == "draft", "Show page preserves typed text")
    page.web!.webView(page.web!.view, didFailProvisionalNavigation: nil, withError: URLError(.timedOut))
    page.web!.view.reload()
    await eventually { !page.web!.view.isLoading && page.failure == nil }
    check(page.failure == nil && header?.isHidden == false, "Successful navigation clears the error")
    page.close()
    let first = ClipSession(), second = ClipSession()
    let secret = "AB12CD34EF56AB789012"
    check(ClipSession.pairingKey("ab12 cd34-ef56 AB78 9012", legacy: false) == secret &&
          ClipSession.pairingKey("ab12", legacy: false) == nil &&
          ClipSession.pairingKey("  two Words  ", legacy: true) == "two Words", "ClipSync checks grouped codes and preserves legacy codes")
    let params = ClipSession.parameters(secret, legacy: false)
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try! NWListener(using: params)
    first.listen(listener, code: secret)
    check(first.displayedCode == "AB12 CD34 EF56 AB78 9012", "ClipSync code is easy to transcribe")
    await eventually { (listener.port?.rawValue ?? 0) > 0 }
    if let port = listener.port {
        let mismatch = NWConnection(host: "127.0.0.1", port: port, using: ClipSession.parameters("AB12CD34EF56AB789013", legacy: false))
        var paired = false
        first.onPair = { paired = true }
        second.onPair = { paired = true }
        second.attach(mismatch)
        await eventually { !second.active }
        check(!paired && !second.active && !first.connected && !second.connected &&
              second.status.contains("Pairing failed"), "ClipSync rejects incorrect code promptly")
        await eventually { first.status.contains("Pairing failed") || !first.active }
        check(first.active && first.hostCode == secret, "Host keeps the code available for retry")
        let client = NWConnection(host:"127.0.0.1", port:port, using:ClipSession.parameters(secret,legacy:false))
        second.attach(client)
        await eventually { first.connected && second.connected }
        check(first.connected && second.connected, "Encrypted ClipSync handshake")
        var received = "", picture = Data()
        first.receive = { text, _ in received = text ?? "" }
        second.receive = { _, image in picture = image ?? Data() }
        second.share(text: "Nook local transfer")
        let sample = try! Data(contentsOf: root.appending(path: "Player.png"))
        first.share(png: sample)
        await eventually { received == "Nook local transfer" && picture == sample }
        check(received == "Nook local transfer" && picture == sample && NSBitmapImageRep(data: picture) != nil, "Two-way text and image transport")
        first.stop()
        await eventually { !second.connected }
        check(!second.connected, "ClipSync disconnect")
    } else { check(false,"Loopback listener") }
    listener.cancel()
    let frame = try! Data(contentsOf: root.appending(path: "frame.h264"))
    let screen = CastScreen(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
    check(!screen.enqueue(frame, key: false), "MiniCast waits for a keyframe")
    check(screen.enqueue(frame, key: true), "MiniCast accepts H.264")
    await eventually { screen.display.sampleBufferRenderer.status == .rendering }
    check(screen.display.sampleBufferRenderer.status == .rendering, "MiniCast renderer starts")
    let tcp = NWParameters.tcp
    tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let host = try! NWListener(using: tcp)
    let auth = CastStream.packet(0x10, Data("demo".utf8))
    host.newConnectionHandler = { link in
        link.start(queue: .main)
        link.receive(minimumIncompleteLength: auth.count, maximumLength: 512) { bytes, _, _, _ in
            let response = bytes == auth
                ? CastStream.packet(0x11, Data()) + CastStream.packet(1, Data(repeating: 0, count: 8) + frame)
                : CastStream.packet(0x12, Data())
            link.send(content: response, completion: .contentProcessed { _ in
                link.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in link.cancel() }
            })
        }
    }
    host.start(queue: .main)
    await eventually { (host.port?.rawValue ?? 0) > 0 }
    if let port = host.port {
        let viewer = MiniCastViewer()
        viewer.start(NWConnection(host: "127.0.0.1", port: port, using: .tcp), token: "nope")
        await eventually { !viewer.active }
        check(viewer.status.contains("Pairing failed"), "MiniCast refuses invalid pairing")
        viewer.start(NWConnection(host: "127.0.0.1", port: port, using: .tcp), token: "demo")
        await eventually { viewer.status == "Connected · View only" }
        check(viewer.status == "Connected · View only", "MiniCast authenticates and displays local video")
        viewer.disconnect()
        check(!viewer.active, "MiniCast disconnect")
    } else { check(false, "MiniCast loopback listener") }
    host.cancel()
    let bookFile = root.appending(path: "BookDemo.pdf")
    var paper = CGRect(x: 0, y: 0, width: 400, height: 560)
    let writer = CGContext(bookFile as CFURL, mediaBox: &paper, nil)!
    for _ in 0..<2 {
        writer.beginPDFPage(nil)
        writer.setFillColor(NSColor.white.cgColor)
        writer.fill(paper)
        writer.setFillColor(NSColor.systemIndigo.cgColor)
        writer.fill(CGRect(x: 36, y: 400, width: 232, height: 56))
        writer.endPDFPage()
    }
    writer.closePDF()
    let demo = BookTool(store: JSONStore(url: root.appending(path: "demo-book.json")))
    demo.open(url: bookFile, animated: false)
    await eventually { demo.reader.isOpen && demo.reader.pdfView.document?.pageCount == 2 }
    check(demo.reader.isOpen && demo.reader.pdfView.document?.pageCount == 2, "Book loads a temporary PDF")
    demo.toggleFromKeyboard()
    await wait(0.12)
    demo.toggleFromKeyboard()
    await eventually {
        guard let w = demo.reader.pdfView.window else { return false }
        return demo.reader.isOpen && w.isVisible && w.alphaValue > 0.9
    }
    let readerWindow = demo.reader.pdfView.window
    check(demo.reader.isOpen && readerWindow?.isVisible == true && (readerWindow?.alphaValue ?? 0) > 0.9,
          "Book shortcut reverses an interrupted close")
    demo.toggleFromKeyboard()
    await wait(0.65)
    check(!demo.reader.isOpen && readerWindow?.isVisible == false, "Book shortcut closes cleanly")
    await checkNotchAndDrops()
    let settings = AppModel.shared.settings
    settings.show("book")
    await wait(0.35)
    settings.show("shortcuts")
    await wait(0.35)
    settings.show("feeds")
    await wait(0.35)
    settings.show("timer")
    await eventually { NSApp.isActive && NSApp.keyWindow?.isMainWindow == true }
    check(NSApp.isActive && NSApp.keyWindow?.isMainWindow == true, "Settings is active, key and main")
    settings.close()
    check(NSApp.activationPolicy() == .accessory, "Closing Settings returns to menu bar")
    ProcessInfo.processInfo.endActivity(activity)
    exit(issues == 0 ? 0 : 1)
}
app.run()
