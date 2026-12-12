// Entry point for scripts/float-check.sh in a temporary copy of the package.
import AppKit
import PDFKit
import AVFoundation
import SwiftUI
import NookCore
import WebKit
import Network

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Pref.register()
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
UserDefaults.standard.setVolatileDomain(
    [
        Pref.floatBlockAds: false, Pref.floatSnap: false, Pref.floatSubSource: "nook", Pref.floatSubPlace: "inside",
        Pref.floatPauseHidden: true, Pref.style: AppStyle.animated.rawValue,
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
func inspectCorners(_ view: NSView, _ name: String) {
    let w = Int(view.bounds.width), h = Int(view.bounds.height)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if view.isFlipped { ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1) }
    view.layer!.render(in: ctx)
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    let clear = [1, w - 2].allSatisfy { x in
        [1, h - 2].allSatisfy { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.01 }
    }
    check(clear && (bitmap.colorAt(x: w / 2, y: h / 2)?.alphaComponent ?? 0) > 0.9, name + " has transparent corners")
    try? bitmap.representation(using: .png, properties: [:])?.write(to: root.appending(path: name + ".png"))
}

Task { @MainActor in
    check(FeedsTool().name == "X", "X is the default tile")
    check(Shortcut(stored: Pref.string(Pref.shortcutX))?.label == "⌥↑", "X shortcut defaults to Option-Up")
    let dropTool = FloatTool()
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
    await wait(0.75)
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
    inspectCorners(wisdom.contentView!, "Wisdom")
    wisdom.orderOut(nil)
    AppModel.shared.folder.open(select: "feeds")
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
