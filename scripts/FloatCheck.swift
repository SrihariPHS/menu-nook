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
        Pref.floatPauseHidden: true, Pref.style: AppStyle.animated.rawValue,
        Pref.timerBanner: false, Pref.timerMenuBar: MenuBarCountdown.seconds.rawValue, Pref.notchOpen: "click", Pref.notchCompact: false,
        Pref.hideNookIcon: true, Pref.preferIsland: false, Pref.notchActivity: true, Pref.quickTools: QuickLayout.defaults,
        Pref.planAgenda: false, Pref.planReminders: false, Pref.menuBarHide: false, Pref.miniCastShow: true, Pref.awakeShow: true,
        Pref.floatShow: true, Pref.feedsShow: true, "feeds.primary": "x",
        Pref.floatRestore: false, "float.edgeDrop": true,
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
    func automatic() -> [URL] { FloatDrop.payload(board, tray: false, float: true).urls }
    let clip = root.appending(path: "clip.mp4")
    let document = root.appending(path: "Notes.pdf")
    for name in ["Notes.pdf", "Photo.png", "Data.zip", "Track.mp3", "Captions.srt", "Manual.txt"] {
        board.clearContents()
        board.writeObjects([root.appending(path: name) as NSURL])
        check(automatic().isEmpty, "\(name) cannot open the top edge")
    }
    board.clearContents()
    board.writeObjects([clip as NSURL, document as NSURL])
    check(automatic().isEmpty, "A mixed video and document drag does not open Float")
    let tray = FloatDrop.payload(board, tray: true, float: true)
    check(tray.park && tray.urls.count == 2, "Explicit Tray accepts a group without splitting it")
    board.clearContents()
    board.writeObjects([clip as NSURL])
    check(automatic() == [clip], "A movie by itself can open the top edge")
    check(FloatDrop.payload(board, tray: false, float: false).urls.isEmpty, "Disabled Float never redirects a movie to Tray")
    for value in ["selected words", "Notes.pdf", "/tmp/test.mov", "user@example.org", "file:///tmp/private", "not a URL", "portrait.png", ""] {
        board.clearContents()
        board.setString(value, forType: .string)
        check(automatic().isEmpty, "Ordinary text and paths cannot activate Float")
    }
    for value in ["https://example.org/article", "https://youtu.be/aqz-KE-bpKQ", "x.com/NASA"] {
        board.clearContents()
        board.setString(value, forType: .string)
        check(automatic().first == FloatURL.pastedLink(value), "A complete link can open the top edge")
    }
    board.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
    check(automatic().isEmpty, "Concealed text is ignored on drag")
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
func checkStatusPaste(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let tool = model.tool("float") as! FloatTool
    let prefs = UserDefaults.standard
    let settings = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    defer {
        prefs.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
        qaPasteboard.clearContents()
        notch.hide(animated: false)
        model.folder.close()
        tool.closeAll()
    }
    model.status.install()
    if screen.nookCutout != nil {
        check(model.status.hiddenForNotch, "Notch only hides the launcher on a camera display")
        model.folder.open()
        await wait(0.5)
        check(notch.isOpen && !model.folder.isOpen, "The global launcher opens Home without a folder")
        notch.hide(animated: false)
    }
    var legacy = settings
    legacy[Pref.hideNookIcon] = false
    prefs.setVolatileDomain(legacy, forName: UserDefaults.argumentDomain)
    model.status.syncVisibility()
    await wait(0.5)
    guard let button = testButton(model.status.buttonWindow?.contentView) else { return check(false, "Status button is available") }
    for choice in [NookClick.quick, .folder] {
        var current = legacy
        current[Pref.menuBarClick] = choice.rawValue
        prefs.setVolatileDomain(current, forName: UserDefaults.argumentDomain)
        qaPasteboard.clearContents()
        qaPasteboard.setString("ordinary text", forType: .string)
        button.performClick(nil)
        await wait(0.58)
        let quick = choice == .quick
        let label = quick ? "Quick Actions" : "Folder"
        let panel = NSApp.windows.first { $0 is FloatingPanel && $0.isVisible && $0.isKeyWindow }
        guard let panel else { check(false, "Menu bar click focuses " + label); continue }
        check(quick ? notch.owns(panel) : model.folder.isOpen, "Menu bar click focuses " + label)
        keyPress(panel, 9, "v", modifiers: .command)
        await wait(0.2)
        check(tool.state.windows.isEmpty && panel.isVisible, label + " ignores plain text on paste")
        qaPasteboard.clearContents()
        let link = "http://127.0.0.1:1/local-only-test.mp4"
        qaPasteboard.setString(link, forType: .string)
        keyPress(panel, 9, "v", modifiers: .command)
        await wait(0.55)
        check(tool.state.windows.count == 1 && tool.activeVideo?.state.url == link &&
              !model.folder.isOpen && !notch.isOpen, label + " Command-V immediately opens exactly one video and closes the launcher")
        tool.closeAll()
        notch.hide(animated: false)
        model.folder.close()
        await wait(0.38)
    }
    notch.show(on: screen, keyboard: true)
    notch.select(.more, keyboard: true)
    await wait(0.4)
    notch.activate("awake", keyboard: true)
    await wait(0.65)
    if let panel = NSApp.windows.first(where: { $0 is FloatingPanel && $0.isVisible && $0.isKeyWindow }) {
        check(model.folder.isOpen && model.folder.model.selected == "awake" && !notch.isOpen,
              "All Tools opens Awake directly")
        check(abs(panel.frame.midX - (screen.nookConnection?.midX ?? screen.visibleFrame.midX)) <= 1 &&
              panel.frame.minY >= screen.visibleFrame.minY, "Awake stays on the notch display")
        keyPress(panel, 53, "\u{1B}")
        await wait(0.57)
        check(notch.isOpen && notch.state.page == .more && !model.folder.isOpen, "Escape returns from Awake to All Tools")
    } else { check(false, "Awake opens with keyboard focus") }
}

@MainActor
func checkNotchPages(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let plan = model.tool("plan") as! PlanTool
    let tool = model.tool("float") as! FloatTool
    notch.show(on: screen, keyboard: true)
    await wait(0.55)
    guard let sheet = NSApp.windows.first(where: { $0.isVisible && notch.owns($0) }),
          let host = sheet.contentView else { return check(false, "Notch is visible for navigation") }
    let original = sheet.frame
    func anchored() -> Bool { sheet.frame.maxY == original.maxY && sheet.frame.midX == original.midX }
    check(original.height == NotchLayout.homeHeight(compact: false, active: false), "Idle Home fits the glance and shortcuts")
    keyPress(sheet, 48, "\t")
    check(notch.state.hovered == nil && notch.state.highlighted == nil, "Tab yields shortcut selection to native controls")
    // Interrupt an in-flight shrink before AppKit trims its temporary window.
    notch.select(.more)
    await wait(0.36)
    let tall = sheet.frame
    notch.select(.home)
    await wait(0.06)
    check(anchored() && notch.state.contentHeight == original.height, "Shrinking keeps the camera fixed")
    notch.select(.more)
    await wait(0.55)
    check(anchored() && sheet.frame == tall && tall.height > original.height && notch.state.page == .more,
          "An interrupted resize cannot trim the reopened tools page")
    notch.select(.home)
    await wait(0.07)
    notch.select(.today)
    await wait(0.48)
    check(sheet.frame == original && notch.state.page == .today, "A same-height retarget still trims the Tools window")
    notch.select(.more)
    await wait(0.36)
    notch.select(.home)
    await wait(0.62)
    check(sheet.frame == original && host.bounds.size == original.size, "Home releases the old pointer area after a shrink")
    notch.select(.more)
    notch.select(.home, keyboard: true)
    check(sheet.frame == original && notch.state.expanded, "Keyboard navigation settles a pending resize immediately")
    for target in NotchController.destinations {
        let row = QuickLayout.replacing(QuickLayout.defaults, available: NotchController.shortcutIDs, at: 1, with: target.id)
        check(NotchController.homeTools(row)[1] == target.id &&
              NotchController.directory(matching: target.name).first == target.id, "Pin and find " + target.name)
        notch.activate(target.id, keyboard: true)
        await wait(0.25)
        check(notch.state.page == target.page && notch.state.entry == target.entry && anchored() &&
              !model.folder.isOpen && (target.entry == nil || sheet.firstResponder is NSTextView),
              target.name + " opens in place from Home")
        notch.select(.home, keyboard: true)
    }
    await wait(0.32)
    keyPress(sheet, 35, "p")
    await wait(0.36)
    check(notch.state.page == .more && notch.state.search == "p", "Typing from Home starts tool search")
    if let field = sheet.firstResponder as? NSTextView {
        field.selectAll(nil)
        field.insertText("phone", replacementRange: NSRange(location: NSNotFound, length: 0))
        await wait(0.2)
        check(notch.state.highlighted == "minicast" && anchored(), "Searching phone finds MiniCast in place")
        keyPress(sheet, 53, "\u{1B}")
        await wait(0.25)
        check(notch.state.search == nil && notch.isOpen, "Escape clears the tool search without closing Quick Actions")
    } else { check(false, "Search receives keyboard focus") }
    for (i, page) in NotchController.Page.allCases.enumerated() {
        keyPress(sheet, UInt16(18 + i), String(i + 1), modifiers: .command)
        await wait(0.4)
        check(notch.state.page == page && anchored(), "⌘\(i + 1) opens \(page.rawValue) without shifting the panel")
    }
    check(NotchController.directory.contains("awake") && NotchController.directory.contains("minicast"),
          "All Tools keeps Awake and MiniCast reachable")
    keyPress(sheet, 17, "t", modifiers: .command)
    await wait(0.36)
    check(notch.state.entry == .task && sheet.firstResponder is NSTextView, "Command-T focuses the task field")
    if let field = sheet.firstResponder as? NSTextView {
        field.insertText("Review a draft", replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(sheet, 45, "n", modifiers: .command)
        await wait(0.3)
        let noteField = sheet.firstResponder as? NSTextView
        check(notch.state.entry == .note && noteField?.string == "", "Switching to Note focuses the separate blank draft")
        noteField?.insertText("Private draft", replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(sheet, 17, "t", modifiers: .command)
        await wait(0.3)
        check((sheet.firstResponder as? NSTextView)?.string == "Review a draft" &&
              notch.state.draftNote == "Private draft", "Switching back restores task focus and keeps both drafts")
        notch.state.draftNote = ""
        keyPress(sheet, 53, "\u{1B}")
        await wait(0.33)
        check(plan.items.isEmpty && notch.state.draftTask == "Review a draft", "Escape preserves the unfinished task without saving")
        keyPress(sheet, 17, "t", modifiers: .command)
        await wait(0.34)
        keyPress(sheet, 36, "\r")
        await wait(0.37)
        check(plan.todos.first?.title == "Review a draft" && notch.state.draftTask.isEmpty, "Return saves the draft to Plan once")
    }
    keyPress(sheet, 45, "n", modifiers: .command)
    await wait(0.38)
    if let field = sheet.firstResponder as? NSTextView {
        field.insertText("Tomorrow at 5pm", replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(sheet, 36, "\r")
        await wait(0.4)
        check(plan.notes.first?.title == "Tomorrow at 5pm" && plan.notes.first?.remindAt == nil, "Notes keep literal dates without scheduling a reminder")
    } else { check(false, "Command-N focuses a note") }

    let file = root.appending(path: "QA document.txt")
    try? "Fixture only".write(to: file, atomically: true, encoding: .utf8)
    let drag = DragInfo()
    drag.draggingDestinationWindow = sheet
    drag.draggingPasteboard.writeObjects([file as NSURL])
    defer { drag.draggingPasteboard.releaseGlobally() }
    notch.select(.home)
    await wait(0.37)
    check(host.draggingEntered(drag).isEmpty && !host.performDragOperation(drag),
          "A document outside the Home tray cannot trigger Float or Tray")
    let homeLayout = NotchLayout.Content(size: host.bounds.size, compact: false, attached: true, home: true)
    if let well = homeLayout.homeTray {
        drag.draggingLocation = host.convert(NSPoint(x: well.midX, y: well.midY), to: nil)
        check(host.draggingUpdated(drag) == .copy && notch.state.trayDrop, "Entering the Home tray accepts a document")
        drag.draggingLocation = .zero
        check(host.draggingUpdated(drag).isEmpty && !notch.state.trayDrop, "Leaving the Home tray cancels parking")
        drag.draggingLocation = host.convert(NSPoint(x: well.midX, y: well.midY), to: nil)
        check(host.draggingUpdated(drag) == .copy && host.performDragOperation(drag) && notch.state.page == .tray,
              "Dropping a document in Home opens the populated tray")
        notch.tray.items.clear()
        drag.draggingLocation = .zero
    } else { check(false, "Expanded Home has a file well") }
    host.draggingExited(drag)
    notch.select(.tray)
    await wait(0.37)
    drag.draggingSequenceNumber += 1
    drag.draggingDestinationWindow = nil
    check(tool.edge?.draggingEntered(drag).isEmpty == true, "Opening Tray does not turn another drop target into Tray")
    drag.draggingDestinationWindow = sheet
    drag.draggingSequenceNumber += 1
    check(host.draggingEntered(drag) == .copy && host.performDragOperation(drag),
          "An explicit Tray drop accepts a document")
    await wait(2.1)
    check(notch.isOpen && notch.state.page == .tray, "Tray stays open after a drop")
    let parked = notch.tray.items.files.map { $0.resolvingSymlinksInPath().standardizedFileURL }
    check(parked == [file.resolvingSymlinksInPath().standardizedFileURL], "Tray keeps the dropped file reference")
    if parked.count == 1 {
        keyPress(sheet, 51, "\u{7F}")
        await wait(0.22)
        check(notch.tray.items.files.isEmpty && notch.tray.items.canUndoRemoval, "Delete removes only the selected tray reference")
        keyPress(sheet, 6, "z", modifiers: .command)
        await wait(0.22)
        check(notch.tray.items.files.count == 1 && !notch.tray.items.canUndoRemoval, "Command-Z restores the removed tray file")
    }
    check(tool.state.windows.isEmpty, "Explicit Tray drops leave video and web windows closed")
    tool.floatFile(file)
    await eventually { tool.previews.visible }
    check(tool.previews.windows.count == 1 && tool.previews.visible, "An explicit file preview opens in a floating Quick Look panel")
    tool.floatFile(file)
    check(tool.previews.windows.count == 1, "Opening the same document focuses the existing preview")
    tool.toggleFloat()
    check(!tool.previews.visible, "Hide Float also hides document previews")
    tool.toggleFloat()
    check(tool.previews.visible, "Show Float restores the preview")
    if let window = tool.previews.windows.values.first { keyPress(window, 53, "\u{1B}") }
    await wait(0.35)
    check(tool.previews.windows.isEmpty, "Escape closes and releases the preview")
    notch.tray.items.clear()
    check((try? String(contentsOf: file, encoding: .utf8)) == "Fixture only", "Clearing Tray preserves the source")
    notch.hide(animated: false)
    if let music = MusicApp.music.url {
        for action in [MusicApp.Transport.play, .previous, .next] {
            check(MusicApp.codes(for: action, in: music) != nil, "Music declares \(action.rawValue) in its scripting dictionary")
        }
    }
}

@MainActor
func checkAttached(_ model: AppModel, _ screen: NSScreen) async {
    guard let gap = screen.nookCutout else {
        print("SKIP Physical camera not available")
        return
    }
    let notch = model.notch
    let timers = model.tool("timer") as! TimerTool
    notch.configureIslands(on: [screen], mode: "always", integrateCamera: true)
    func island() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Island" && $0.isVisible && $0.screen == screen } }
    check(island() == nil, "Integrated mode never puts an idle island under a real camera")
    let t = timers.add(seconds: 1225, name: "")
    defer { timers.stop(t.id); notch.hide(animated: false); notch.configureIslands(on: [], mode: "never") }
    await wait(0.48)
    let prefs = UserDefaults.standard
    let initial = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { prefs.setVolatileDomain(initial, forName: UserDefaults.argumentDomain) }
    if let live = NSApp.windows.first(where: { $0.title == "Nook Live Activity" && $0.isVisible }) {
        check(live.frame.maxY == gap.minY && live.frame.midX == gap.midX &&
              notch.islands?.activityButton == nil, "Live timer touches the camera without a menu item")
        click(live, NSPoint(x: live.frame.width - 19, y: live.frame.height / 2))
        await wait(0.32)
        check(timers.soonest?.state == .paused && !notch.isOpen, "Notch timer pauses in place")
        click(live, NSPoint(x: live.frame.width - 19, y: live.frame.height / 2))
        await wait(0.32)
        check(timers.soonest?.state != .paused, "Notch timer resumes in place")
        click(live, NSPoint(x: 32, y: live.frame.height / 2))
        await wait(0.5)
        check(notch.isOpen && !live.isVisible, "Expanded notch replaces the timer")
        notch.hide(animated: false)
        await wait(0.4)
        check(notch.islands?.hasAttachedActivity(on: screen) == true, "Closing restores the live timer")
    } else { check(false, "Live activity appears below the camera") }
    var legacy = initial
    legacy[Pref.hideNookIcon] = false
    prefs.setVolatileDomain(legacy, forName: UserDefaults.argumentDomain)
    notch.islands?.refreshActivity()
    await wait(0.45)
    guard let strip = notch.islands?.activityButton, let window = strip.window else {
        return check(false, "Camera activity has a native menu bar slot")
    }
    guard let frame = notch.islands?.activityButtonRect else {
        let raw = strip.nookScreenRect ?? .zero
        let unavailable = !window.occlusionState.contains(.visible) || gap.intersects(raw) ||
            raw.minX < gap.maxX - 1 || raw.maxX > screen.frame.maxX + 1
        check(unavailable && notch.islands?.showsIntegratedTimer == false && island() == nil,
              "An obscured activity slot leaves the main timer enabled and tabs clear")
        print("SKIP Native transport click requires an unobscured activity slot")
        return
    }
    check(island() == nil && frame.minY >= screen.visibleFrame.maxY - 1 && !gap.intersects(frame),
          "Collapsed timer stays beside the camera and clear of app tabs")
    // Native status buttons track the pointer synchronously until mouse-up.
    func pressActivity(at x: CGFloat) {
        let point = strip.convert(NSPoint(x: x, y: strip.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            NSApp.postEvent(event, atStart: false)
        }
    }
    pressActivity(at: strip.bounds.maxX - 11)
    await wait(0.32)
    check(timers.soonest?.state == .paused && !notch.isOpen, "Camera activity pauses without opening Home")
    pressActivity(at: 14)
    await wait(0.53)
    guard let sheet = NSApp.windows.first(where: { $0.isVisible && notch.owns($0) }) else {
        return check(false, "Camera activity expands into Quick Actions")
    }
    check(sheet.isKeyWindow && sheet.frame.maxY == gap.minY && island() == nil, "Only expanded controls extend below the camera")
    notch.hide(animated: false)
    await wait(0.38)
    check(island() == nil && notch.islands?.showsIntegratedTimer == true,
          "Closing Quick Actions keeps the timer in the menu bar")
    timers.stop(t.id)
    await wait(0.3)
    check(notch.islands?.activityButton == nil && island() == nil, "Ending a timer frees its menu bar slot")

}

@MainActor
func checkQuickActions(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let tool = model.tool("float") as! FloatTool
    let timers = model.tool("timer") as! TimerTool
    notch.show(on: screen, keyboard: true)
    await wait(0.52)
    guard let w = NSApp.windows.first(where: { $0.title == "Nook Notch" && $0.isVisible }),
          let host = w.contentView else { return check(false, "Keyboard opens Quick Actions") }
    check(w.isKeyWindow && notch.state.highlighted == "folder", "Shortcut opens with keyboard focus on Search")
    keyPress(w, 36, "\r")
    await wait(0.34)
    check(notch.state.search == "" && w.firstResponder is NSTextView, "Search shortcut focuses the field in one step")
    notch.select(.home, keyboard: true)
    await wait(0.22)
    keyPress(w, 123, "\u{F702}")
    check(notch.state.highlighted == "timer", "Left wraps to Timer")
    keyPress(w, 36, "\r")
    await wait(0.38)
    check(notch.state.entry == .timer && w.firstResponder is NSTextView, "Return edits a timer inline")
    if let field = w.firstResponder as? NSTextView {
        field.insertText("invalid", replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(w, 36, "\r")
        await wait(0.22)
        check(timers.soonest == nil && notch.state.entry == .timer, "An invalid timer keeps the field open")
        field.selectAll(nil)
        field.insertText("3m", replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(w, 36, "\r")
        await wait(0.38)
        check(timers.soonest?.duration == 180 && notch.state.entry == nil && !model.folder.isOpen, "A typed duration starts without opening the folder")
        if let t = timers.soonest { timers.stop(t.id) }
    }
    await eventually { host.bounds.height == NotchLayout.homeHeight(compact: false, active: false) }
    await wait(0.25)
    let grid = NotchLayout.Content(size: host.bounds.size, compact: false, attached: screen.nookConnection != nil, home: true)
    func inRow(_ x: CGFloat) -> NSPoint {
        host.convert(NSPoint(x: x, y: grid.top + grid.tabs + grid.body - grid.shortcutHeight / 2), to: nil)
    }
    let step = (host.bounds.width - 2 * grid.inset + 4) / 5
    let last = host.bounds.width - grid.inset - (step - 4) / 2
    let stale = DragInfo()
    defer { stale.draggingPasteboard.releaseGlobally() }
    stale.draggingPasteboard.writeObjects([root.appending(path: "clip.mp4") as NSURL])
    check(host.draggingEntered(stale) == .copy, "A movie can hover over Quick Actions")
    host.draggingExited(stale)
    stale.draggingSource = host
    stale.draggingSequenceNumber += 1
    check(host.draggingEntered(stale).isEmpty && notch.state.acceptsDrop == nil,
          "An internal drag with a stale movie leaves Timer available")
    click(w, inRow(last))
    await wait(0.38)
    check(notch.state.entry == .timer, "A short press opens timer presets")
    // Third preset is on the second line, after the back-button inset and two 46pt chips.
    let preset = NSPoint(x: grid.inset + 38 + 2 * (46 + 6) + 23, y: grid.top + grid.tabs + 66)
    click(w, host.convert(preset, to: nil))
    await wait(0.4)
    check(timers.soonest?.duration == 1500 && notch.state.entry == nil, "The 25 minute preset starts one timer")
    if let t = timers.soonest { timers.stop(t.id) }
    await eventually { host.bounds.height == NotchLayout.homeHeight(compact: false, active: false) }
    await wait(0.25)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
        var point = inRow(last)
        if type != .leftMouseDown { point.y -= 205 }
        w.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
    }
    await wait(0.28)
    check(tool.state.windows.isEmpty && !NSApp.windows.contains { $0.isVisible && $0.contentView is FloatDrop },
          "A timer pull after a movie drag opens neither Float nor the drop card")
    check(timers.soonest != nil && notch.state.entry == nil && !model.folder.isOpen, "Pulling down on Timer creates a timer without navigation")
    if let t = timers.soonest { timers.stop(t.id) }
    await wait(0.2)
    click(w, inRow(last - 3 * step))
    await wait(0.4)
    check(notch.state.entry == .float && w.firstResponder is NSTextView, "Float opens an inline link field")
    keyPress(w, 53, "\u{1B}")
    await wait(0.32)
    check(notch.isOpen && notch.state.entry == nil, "Escape returns to quick actions")
    keyPress(w, 37, "l", modifiers: .command)
    await wait(0.32)
    check(notch.state.entry == .float, "Command-L focuses the Float field")
    if let field = w.firstResponder as? NSTextView {
        field.insertText(root.appending(path: "clip.mp4").path, replacementRange: NSRange(location: NSNotFound, length: 0))
        keyPress(w, 36, "\r")
        await wait(0.65)
        check(!notch.isOpen && !model.folder.isOpen && tool.state.windows.first?.kind == .video, "The inline field opens a local movie and gets out of the way")
        tool.closeAll()
    } else { check(false, "Float editor accepts keyboard input") }
    notch.show(on: screen, keyboard: true)
    await wait(0.35)
    if let sheet = NSApp.windows.first(where: { $0.title == "Nook Notch" && $0.isVisible }) {
        keyPress(sheet, 53, "\u{1B}")
        check(!notch.isOpen, "Escape from Quick Actions closes the panel")
    } else { check(false, "Quick Actions reopens after a movie") }
    notch.hide(animated: false)
}

@MainActor func checkIsland(_ model: AppModel, _ screen: NSScreen) async {
    let notch = model.notch
    let tool = model.tool("float") as! FloatTool
    let timers = model.tool("timer") as! TimerTool
    func island() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Island" && $0.isVisible } }
    func sheet() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Notch" && $0.isVisible } }
    defer {
        notch.hide(animated: false)
        notch.configureIslands(on: [], mode: "never")
        timers.stopAll()
        tool.closeAll()
    }
    notch.configureIslands(on: [screen], mode: "activity")
    await wait(0.25)
    check(island() == nil, "Activity mode keeps an idle screen clear")
    let timer = timers.add(seconds: 1255, name: "Private title")
    await wait(0.45)
    guard let pill = island() else { return check(false, "Timer wakes island") }
    check(!pill.isKeyWindow && pill.frame == NotchLayout.island(in: screen.visibleFrame),
          "Island stays below menus and never takes focus")
    check(pill.level == .nookShelf && pill.level.rawValue < NSWindow.Level.popUpMenu.rawValue,
          "Island doesn't count as an open macOS menu")
    click(pill, CGPoint(x: 107, y: 16))
    await wait(0.3)
    check(timers.soonest?.state == .paused && !notch.isOpen, "Island pauses a timer without expanding")
    click(pill, CGPoint(x: 107, y: 16))
    await wait(0.3)
    check(timers.soonest?.state == .running, "Island resumes a timer")
    click(pill, CGPoint(x: 45, y: 16))
    await wait(0.52)
    check(notch.isOpen && sheet()?.frame.maxY == pill.frame.maxY && sheet()?.frame.midX == pill.frame.midX && !pill.isVisible,
          "Island expands in place with its top edge fixed")
    notch.hide()
    await wait(0.4)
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
    check(movie.watchingPlayback && !movie.watchingTime, "A compact media island observes play state without a time observer")
    click(media, CGPoint(x: 107, y: 16))
    await wait(0.25)
    check(movie.player.rate == 0 && player.video.paused && !notch.isOpen, "Island pauses a movie in one click")
    click(media, CGPoint(x: 37, y: 16))
    await wait(0.4)
    check(movie.watchingTime && notch.isOpen, "Expanding the island starts its timeline")
    notch.hide()
    await wait(0.38)
    check(!movie.watchingTime && movie.watchingPlayback, "Collapsing the island releases its timeline")
    notch.configureIslands(on: [screen], mode: "never")
    await wait(0.28)
    check(island() == nil && !movie.watchingPlayback, "Turning off the island stops all its media observers")
    tool.closeAll()
    notch.configureIslands(on: [screen], mode: "always")
    await wait(0.28)
    check(island() != nil, "Always mode keeps a small launcher available")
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
func checkMediaSelection(_ model: AppModel, _ screen: NSScreen) async {
    guard let tool = model.tool("float") as? FloatTool else { return check(false, "Float is available") }
    let notch = model.notch
    let prefs = UserDefaults.standard
    let original = prefs.volatileDomain(forName: UserDefaults.argumentDomain)
    defer {
        notch.hide(animated: false)
        tool.closeAll()
        prefs.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
    }
    let url = root.appending(path: "clip.mp4").absoluteString
    for compact in [false, true] {
        let prefix = compact ? "Compact" : "Standard"
        var config = original
        config[Pref.notchCompact] = compact
        config[Pref.notchTitles] = false
        prefs.setVolatileDomain(config, forName: UserDefaults.argumentDomain)
        notch.show(on: screen, keyboard: true)
        notch.select(.media, keyboard: true)
        await wait(0.38)
        guard let sheet = NSApp.windows.first(where: { notch.owns($0) && $0.isVisible }),
              let host = sheet.contentView else { return check(false, "Media opens") }
        let originalFrame = sheet.frame
        if !compact {
            click(sheet, host.convert(NSPoint(x: 87, y: 222), to: nil))
            await wait(0.42)
            check(notch.state.entry == .float && sheet.firstResponder is NSTextView, "Open Link goes directly to the media editor")
            keyPress(sheet, 53, "\u{1B}")
            await wait(0.45)
            check(notch.state.entry == nil && notch.state.page == .media && sheet.frame == originalFrame,
                  "Escape returns from link entry to Media")
        }
        for _ in 0..<2 { tool.open(url, kind: .video) }
        await eventually { tool.visibleVideos.count == 2 && tool.visibleVideos.allSatisfy { $0.player?.player.currentItem?.status == .readyToPlay } }
        guard tool.visibleVideos.count == 2, let first = tool.visibleVideos.first, let second = tool.visibleVideos.last,
              let a = first.player, let b = second.player else { return check(false, "Both local players loaded") }
        for player in [first, second] { (player.panel.contentView as? FloatContainer)?.onHover?(false) }
        await wait(0.56)
        let layout = NotchLayout.Content(size: sheet.frame.size, compact: compact, attached: true, section: NotchLayout.mediaWithPicker)
        let pickerY = layout.top + layout.tabs + layout.header + layout.timeline
        func hit(_ x: CGFloat, _ y: CGFloat) {
            click(sheet, host.convert(NSPoint(x: layout.inset + x, y: y), to: nil))
        }
        check(sheet.frame.maxY == originalFrame.maxY && sheet.frame.height == originalFrame.height + (compact ? 44 : 50),
              prefix + " Media grows by one row for two videos")
        check(!a.watchingTime && b.watchingTime, prefix + " Media initially observes the latest video only")
        hit(90, pickerY + 24)
        await wait(0.32)
        check(a.watchingTime && !b.watchingTime, prefix + " Selecting Video 1 hands off timeline observation")
        if !compact {
            let muted = a.player.isMuted
            let otherMuted = b.player.isMuted
            hit(355, pickerY + 136)
            await wait(0.2)
            check(a.player.isMuted != muted && b.player.isMuted == otherMuted, "Mute targets the chosen Float window")
        }
        let before = a.player.rate
        hit(sheet.frame.width - 2 * layout.inset - 61, layout.top + layout.tabs + 28)
        await wait(0.35)
        check((before == 0) != (a.player.rate == 0) && b.player.rate != 0, prefix + " Transport controls only the selected video")
        if !compact {
            hit(MusicApp.spotify.url == nil ? 444 : 296, pickerY + 82)
            await wait(0.36)
            check(!a.watchingTime && !b.watchingTime, "Music releases both Float timelines")
            hit(90, pickerY + 24)
            await wait(0.32)
            check(a.watchingTime && !b.watchingTime, "Video selection switches back from Music")
        }
        first.setHidden(true)
        await wait(0.6)
        check(!a.watchingTime && b.watchingTime && sheet.frame == originalFrame, prefix + " Hiding selection falls back and removes the row")
        notch.hide(animated: false)
        await wait(0.25)
        check(!a.watchingTime && !b.watchingTime, prefix + " Closing Media releases timeline observation")
        tool.closeAll()
        await wait(0.35)
    }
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
    board.draggingSourceOperationMask = .move
    check(target.draggingEntered(board).isEmpty && !target.performDragOperation(board), "Move-only drops cannot move a file")
    board.draggingSourceOperationMask = .copy
    board.draggingSource = target
    check(target.draggingEntered(board).isEmpty && !target.performDragOperation(board) && tool.state.windows.isEmpty,
          "A drag inside Nook cannot reuse a previous movie")
    board.draggingSource = nil
    board.draggingSequenceNumber += 1
    check(target.draggingEntered(board) == .copy, "An external movie can enter after a local drag")
    target.draggingExited(board)
    check(!target.performDragOperation(board), "Leaving the destination invalidates a movie drop")
    board.draggingSequenceNumber += 1
    let status = NSStatusBar.system.statusItem(withLength: 24)
    let button = status.button!
    target.attach(to: button)
    let receiver = button.subviews.last!
    check(receiver.draggingEntered(board) == .copy && board.numberOfValidItemsForDrop == 1, "Menu bar target accepts a copied movie")
    receiver.draggingEnded(board)
    check(!receiver.performDragOperation(board) && tool.state.windows.isEmpty, "An ended drag cannot open a movie")
    NSStatusBar.system.removeStatusItem(status)
    board.draggingSequenceNumber += 1
    board.draggingSourceOperationMask = .link
    check(target.draggingEntered(board) == .link && target.performDragOperation(board), "Link-only drag sources are supported")
    let duplicateRejected = !target.performDragOperation(board)
    await eventually { tool.state.windows.count == 1 }
    check(duplicateRejected && tool.state.windows.count == 1, "A duplicate drop opens one window")
    guard let id = tool.state.windows.first?.id, let video = tool.controller(id) else { return check(false, "Drop produced a video window") }
    await eventually { video.player?.player.currentItem?.status == .readyToPlay }
    check(video.isVideo && video.player?.player.currentItem?.status == .readyToPlay, "Movie drop reaches the native decoder")
    let keyBefore = NSApp.keyWindow
    notch.show(on: screen)
    await wait(0.42)
    guard let sheet = NSApp.windows.first(where: { $0.isVisible && $0.title == "Nook Notch" }),
          let host = sheet.contentView else { return check(false, "Notch appears on command") }
    check(keyBefore === NSApp.keyWindow && !sheet.isKeyWindow, "Notch leaves keyboard focus in place")
    check(sheet.frame == NotchLayout.frame(visible: screen.visibleFrame, cutout: screen.nookCutout, compact: false, homeActivity: true),
          "Notch respects the screen’s camera and menu bar")
    check(sheet.level == .nookShelf && sheet.level.rawValue < NSWindow.Level.popUpMenu.rawValue, "Quick Actions does not block menu bar re-hiding")
    let bounds = CGRect(x: 0, y: 0, width: 364, height: 149)
    for progress: CGFloat in [0, 0.25, 0.5, 1] {
        let neck = NotchSilhouette(neck: 179, progress: progress).path(in: bounds)
        check(neck.contains(CGPoint(x: 93, y: 0.25)) && neck.contains(CGPoint(x: 271, y: 0.25)) &&
              (progress != 0 || (!neck.contains(CGPoint(x: 92, y: 0.25)) && !neck.contains(CGPoint(x: 272, y: 0.25)))) &&
              (progress != 1 || (neck.contains(CGPoint(x: 6, y: 0.25)) && neck.contains(CGPoint(x: 358, y: 0.25)))),
              "Both camera seams stay connected at progress \(progress)")
    }
    let pill = NotchSilhouette(neck: 0, progress: 0, fromIsland: true).path(in: bounds).boundingRect
    check(pill.size == NotchLayout.islandSize && pill.minY == 0 && pill.midX == bounds.midX, "Expansion starts on the island outline")
    inspectCorners(host, "Notch")
    // Switch from hover to a persistent panel while sending synthetic clicks.
    // The physical pointer can be on a different display for the entire sequence.
    notch.clickLauncher(on: screen)
    await wait(0.2)
    check(sheet.isKeyWindow, "Opening playback controls explicitly keeps them focused")
    let layout = NotchLayout.Content(size: host.bounds.size, compact: false, attached: screen.nookConnection != nil, home: true)
    func tap(_ indexFromRight: Int) {
        let x = host.bounds.width - layout.inset - 17 - CGFloat(indexFromRight) * 44
        click(sheet, host.convert(NSPoint(x: x, y: layout.top + layout.tabs + 24), to: nil))
    }
    tap(1)
    await eventually { video.player?.player.rate == 0 }
    check(video.player?.player.rate == 0 && video.video.paused, "Notch pauses a real video")
    let before = video.video.time
    tap(0)
    await wait(0.32)
    check(video.video.time >= before + 9, "Notch skips forward on a paused video")
    tap(2)
    await wait(0.32)
    check(abs(video.video.time - before) < 1, "Notch skips backward")
    click(sheet, host.convert(NSPoint(x: host.bounds.midX, y: layout.top + layout.tabs + 70), to: nil))
    await eventually { abs(video.video.time - 15) < 0.4 && video.video.paused }
    check(abs(video.video.time - 15) < 0.4 && video.video.paused, "Quick Actions seeks to the midpoint without resuming")
    let testTimer = timers.add(seconds: 1500, name: "Test timer")
    await wait(0.45)
    tap(1)
    await wait(0.25)
    check(timers.soonest?.state == .paused, "Notch pauses the first timer")
    tap(1)
    await wait(0.25)
    check(timers.soonest?.state == .running, "Notch resumes the timer")
    let duration = timers.soonest?.duration
    tap(3)
    await wait(0.23)
    check(timers.soonest?.duration == (duration ?? 0) + 300, "Add five minutes directly in the notch")
    tap(2)
    await wait(0.23)
    check(timers.soonest == nil && notch.isOpen, "End a one-off timer without closing Home")
    if timers.soonest != nil { timers.stop(testTimer.id) }
    notch.hide()
    await wait(0.05)
    notch.show(on: screen)
    await wait(0.38)
    check(sheet.isVisible && notch.isOpen && !sheet.ignoresMouseEvents, "An interrupted dismissal reopens the live notch")
    notch.hide()
    await wait(0.36)
    check(!sheet.isVisible && sheet.contentView == nil && !notch.isOpen, "Dismissal unmounts live notch content")
    tool.close(id)
    await checkMediaSelection(model, screen)
    await checkQuickActions(model, screen)
    await checkNotchPages(model, screen)
    await checkAttached(model, screen)
    await checkIsland(model, screen)
    await checkStatusPaste(model, screen)
    await checkCameraHover(model, screen)
    await checkShelfGestures(model, screen)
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
    let layout = NotchLayout.Content(size: host.bounds.size, compact: false, attached: true, home: true)
    let slotWidth = (host.bounds.width - layout.inset * 2 + 4) / 5
    let spot = host.convert(NSPoint(x: layout.inset + 3.5 * slotWidth - 2,
                                    y: layout.top + layout.tabs + layout.body - layout.shortcutHeight / 2), to: nil)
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
    check(book.state.currentID == initial && notch.state.page == .home, "Cancelled swipe keeps selection")
    swipe(spot)
    await wait(0.4)
    check(book.state.currentID != initial && notch.state.page == .home, "Horizontal Book swipe advances shelf only")
    let second = book.state.currentID
    for (kind, dx) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseDragged, 44.0), (.leftMouseUp, 44.0)] {
        w.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: spot.x + dx, y: spot.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!)
    }
    await wait(0.4)
    check(book.state.currentID != second && notch.state.page == .home, "Pointer drag switches book")
    swipe(NSPoint(x: 150, y: 150))
    await wait(0.4)
    check(notch.state.page == .today, "Two-finger swipe away from Book opens Today")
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
    check(MenuBarSections.smallLength >= 20, "Menu bar divider has room for a comfortable target")
    check(StatusItemController.folderIcon.isTemplate && StatusItemController.openIcon.isTemplate, "Menu icons follow system contrast")
    check(!(MenuBarTool().menu()?.items.contains { $0.title == "Show Hidden Icons" } ?? true), "Inactive divider omits the reveal action")
    check(FeedsTool().name == "X", "X is the default tile")
    check(FeedsTool().menuImage === FeedMark.x && FeedMark.x.isTemplate, "X uses a single tintable mark throughout")
    let mark = NSBitmapImageRep(data: FeedMark.x.tiffRepresentation!)!
    check((mark.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05, "The X symbol has no outer square")
    check(Shortcut(stored: Pref.string(Pref.shortcutX))?.label == "⌥↑", "X shortcut defaults to Option-Up")
    check(FeedMark.x.isTemplate && FeedsTool().menuImage === FeedMark.x, "X uses a tintable symbol without a background")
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
    JSON.stringify([JSON.parse(headers(messages,false)),JSON.parse(headers(messages,true))])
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
    _ = try? await feed.view.evaluateJavaScript("window.dispatchEvent(new WheelEvent('wheel'))")
    await wait(0.35)
    let stopped = try? await feed.view.evaluateJavaScript("document.querySelector('main').scrollTop") as? Double
    check(abs((stopped ?? -100) - (position ?? 0)) < 9, "Manual scrolling takes over")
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
    let wisdom = FloatingPanel()
    let card = WisdomCardModel(line: WisdomLine(text: "Happiness is the absence of striving for happiness.", source: "Zhuangzi", origin: .classic))
    card.visible = true
    wisdom.setContentSize(NSSize(width: 364, height: 206))
    wisdom.host(WisdomCardView(model: card, controller: WisdomCardController()))
    wisdom.orderFrontRegardless()
    await wait(0.45)
    inspectCorners(wisdom.contentView!, "Wisdom", glass: true)
    wisdom.orderOut(nil)
    await checkNotchAndDrops()
    let folder = AppModel.shared.folder
    folder.holdOpen = true
    folder.open()
    await wait(0.55)
    if let panel = NSApp.keyWindow as? FloatingPanel {
        keyPress(panel, 124, "\u{F703}")
        check(folder.model.focusedTile != nil && folder.model.focusedTile == folder.model.keyboardItems.first?.id,
              "Arrow keys select a tile in the open folder")
        keyPress(panel, 37, "l", modifiers: .command)
        await wait(0.45)
        check(folder.model.selected == "float" && panel.firstResponder is NSTextView, "Command-L opens Float with a focused input")
    } else { check(false, "Open folder can receive keys") }
    folder.holdOpen = false
    folder.open(select: "feeds")
    await wait(0.5)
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
    check(!AppModel.shared.folder.model.isOpen, "Opening Settings dismisses the menu panel")
    settings.close()
    check(NSApp.activationPolicy() == .accessory, "Closing Settings returns to menu bar")
    ProcessInfo.processInfo.endActivity(activity)
    exit(issues == 0 ? 0 : 1)
}
app.run()
