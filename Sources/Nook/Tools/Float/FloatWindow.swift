import AppKit
import NookCore
import SwiftUI

/// A floating video with hover controls, or a web page with a dedicated header.
/// Pointer tracking drives the controls. Hiding them stops playback progress updates.
@Observable
final class FloatController: NSObject, NSWindowDelegate {
    private(set) var state: FloatWindowState
    var address = ""
    var cue = "" { didSet { if cue != oldValue { relayout() } } }
    var editing = false
    private(set) var hovering = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var scrollSpeed = 0.0
    private(set) var lastScrollSpeed = 55.0
    private(set) var pageProgress = 0.0
    private(set) var ghost = false
    /// Subtitle height while you drag them (nil: the saved one).
    var liveLift: Double? { didSet { relayout() } }
    /// What Nook's video controls show (updated only while they're on screen).
    private(set) var video = VideoStatus() {
        didSet {
            if video.paused != oldValue.paused { scheduleHide() }
        }
    }
    /// Nook's video controls are on screen.
    private(set) var controlsShown = false { didSet { if controlsShown != oldValue { relayout(animated: true) } } }
    var failure: String?
    private var webVideoReady = false
    private(set) var xHelp = false
    @ObservationIgnored private var helpView: NSHostingView<XLoginCard>?
    /// The small link field on a video (from its menu, or by pasting).
    var linkOpen = false {
        didSet { if linkOpen { setControls(true) } else if controlsShown { scheduleHide() } }
    }
    /// Dragging along the timeline (the controls stay up meanwhile).
    var optionsOpen = false { didSet { if optionsOpen != oldValue { hover(hovering) } } }
    var scrubbing = false { didSet { if oldValue != scrubbing { hover(hovering) } } }

    @ObservationIgnored let panel = FloatingPanel(resizable: true)
    @ObservationIgnored private(set) var web: FloatWeb?
    @ObservationIgnored private(set) var player: FloatPlayer?
    @ObservationIgnored private let container = FloatContainer()
    @ObservationIgnored private var content: NSView?
    @ObservationIgnored private var bar: NSHostingView<FloatBar>?
    @ObservationIgnored private var chrome: NSHostingView<VideoChrome>?
    @ObservationIgnored private var hideControls: DispatchWorkItem?
    @ObservationIgnored private var lastMovement: TimeInterval = 0
    @ObservationIgnored private var subs: NSHostingController<SubtitleHost>?
    @ObservationIgnored private var freeSubs: FloatingPanel?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored private var prefsWatch: NSObjectProtocol?
    @ObservationIgnored private var lastPrefs = ""
    @ObservationIgnored private var videoSize: CGSize?
    @ObservationIgnored private var startFrame: NSRect?
    @ObservationIgnored private(set) var snapHint: FloatingPanel?
    @ObservationIgnored private var barToken = 0
    @ObservationIgnored private let onChange: (FloatWindowState) -> Void
    @ObservationIgnored private let onClose: (UUID) -> Void

    static let barHeight: CGFloat = 40

    @ObservationIgnored private var flight: ZoomTransition?
    init(state: FloatWindowState, origin: NSRect? = nil, onChange: @escaping (FloatWindowState) -> Void, onClose: @escaping (UUID) -> Void) {
        self.state = state
        self.onChange = onChange
        self.onClose = onClose
        super.init()
        panel.hasShadow = true
        panel.minSize = NSSize(width: 230, height: 138)
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self
        panel.onClose = { [weak self] in self?.close() }
        container.wantsLayer = true
        container.clipsToBounds = true
        container.layer?.cornerRadius = FloatLayout.radius(width: state.width)
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.onHover = { [weak self] in self?.hover($0) }
        container.onLayout = { [weak self] in self?.layoutViews() }
        container.onMove = { [weak self] in self?.pokeControls() }
        panel.contentView = container
        panel.onKey = { [weak self] in self?.key($0) ?? false }
        panel.onPaste = { [weak self] in self?.pasted() ?? false }
        let saved = NSRect(x: state.x, y: state.y, width: state.width, height: state.height)
        let screen = NSScreen.screens.max { a, b in
            func overlap(_ screen: NSScreen) -> CGFloat {
                let r = screen.visibleFrame.intersection(saved)
                return r.isNull ? 0 : r.width * r.height
            }
            return overlap(a) < overlap(b)
        }
        if let screen = (screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrame(FloatLayout.restoredFrame(saved, in: screen), display: false)
            saveFrame()
        }
        applyWindowState()
        let bar = NSHostingView(rootView: FloatBar(c: self))
        bar.sizingOptions = []
        // Confine the glass backdrop to its strip, including in the zoom transition's snapshot.
        bar.clipsToBounds = true
        bar.isHidden = true
        bar.alphaValue = 0
        self.bar = bar
        let chrome = NSHostingView(rootView: VideoChrome(c: self))
        chrome.sizingOptions = []
        self.chrome = chrome
        makeContent()
        lastPrefs = prefsKey
        prefsWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
        if !state.hidden { fly(opening: true, from: origin) }
    }

    var isWeb: Bool { web != nil }
    var webVideoLoading: Bool { isVideo && !webVideoReady && failure == nil && isWeb }
    var canChangeSpeed: Bool { failure == nil && !webVideoLoading && !video.ad }
    /// The page's title, else its site (no "www.").
    var displayName: String {
        if !state.title.isEmpty { return state.title }
        guard let url else { return state.url }
        return url.isFileURL ? url.lastPathComponent : (url.host ?? state.url).replacingOccurrences(of: "www.", with: "")
    }
    var isVideo: Bool { state.kind == .video }
    var url: URL? { URL(string: state.url) }

    // MARK: Content

    private func makeContent() {
        tearDownContent()
        guard let url else { return }
        let source = FloatSubSource.current(Pref.floatSubSource)
        if state.kind == .video, url.isFileURL || FloatURL.isDirectMedia(url) {
            let p = FloatPlayer(url: url)
            p.onError = { [weak self] in self?.failure = $0 }
            p.setSubtitleSource(source)
            p.onCue = { [weak self] in self?.receive(cue: $0) }
            p.onVideoSize = { [weak self] in self?.fit(video: $0) }
            p.onState = { [weak self] in self?.video = $0 }
            if let s = state.subtitles { p.load(subtitles: URL(fileURLWithPath: s)) }
            player = p
            content = p.view
        } else {
            let w = FloatWeb(video: state.kind == .video, mobile: state.mobile, nookSubtitles: source != .site)
            w.onXSignIn = { [weak self] in self?.showXHelp() }
            w.view.extras = { [weak self] in
                guard let self, let page = self.url else { return [] }
                let name = self.displayName
                return [ClosureMenuItem("Remind Me About This Page…") { Remind.about(PlanAbout(title: name, url: page.absoluteString)) },
                        ClosureMenuItem("Send This Page to Someone…") { Chats.shared.hold(page.absoluteString, []) },
                        ClosureMenuItem("Open in \(AppArt.browserName)") { NSWorkspace.shared.open(page) }]
            }
            w.onScrollStop = { [weak self] in self?.scrollSpeed = 0 }
            w.onError = { [weak self] message in
                self?.setWebFailure(message)
            }
            w.onVideoReady = { [weak self] ready in
                guard let self else { return }
                self.webVideoReady = ready
                if !ready {
                    self.video = VideoStatus()
                    self.cue = ""
                }
            }
            w.onCue = { [weak self] in self?.receive(cue: $0) }
            w.onVideoSize = { [weak self] in self?.fit(video: $0) }
            w.onState = { [weak self] in self?.video = $0 }
            w.view.pageZoom = state.zoom
            watches = [
                w.view.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
                    MainActor.assumeIsolated { self?.pageProgress = v.estimatedProgress }
                },
                w.view.observe(\.url, options: [.new]) { [weak self] v, _ in
                    MainActor.assumeIsolated { self?.navigated(v.url, title: nil) }
                },
                w.view.observe(\.title, options: [.new]) { [weak self] v, _ in
                    MainActor.assumeIsolated { self?.navigated(nil, title: v.title) }
                },
                w.view.observe(\.canGoBack, options: [.new]) { [weak self] v, _ in
                    MainActor.assumeIsolated { self?.canGoBack = v.canGoBack }
                },
                w.view.observe(\.canGoForward, options: [.new]) { [weak self] v, _ in
                    MainActor.assumeIsolated { self?.canGoForward = v.canGoForward }
                },
            ]
            web = w
            content = w.view
            if state.hidden && Pref.bool(Pref.floatPauseHidden) { w.suspendMedia(true) }
            w.load(url)
        }
        address = state.url
        if let content { container.addSubview(content) }
        makeSubtitles()
        hover(hovering)
        watchPlayback()
        relayout()
    }

    func setWebFailure(_ message: String?) {
        guard failure != message else { return }
        failure = message
        restack()
        relayout()
    }

    /// Video, then Nook's controls, subtitles, and the page toolbar on top.
    private func restack() {
        content?.isHidden = !isVideo && failure != nil
        chrome?.isHidden = !isVideo && failure == nil
        if let bar {
            bar.isHidden = isVideo || ghost
            bar.alphaValue = bar.isHidden ? 0 : 1
        }
        let subsView = subs?.view.superview === container ? subs?.view : nil
        for v in [chrome as NSView?, subsView, bar as NSView?, helpView as NSView?] { if let v { container.addSubview(v) } }
    }

    private func tearDownContent() {
        dismissXHelp()
        setControls(false)
        hideControls?.cancel()
        failure = nil
        canGoBack = false
        canGoForward = false
        pageProgress = 0
        watches = []
        web?.tearDown()
        web?.view.removeFromSuperview()
        web = nil
        player?.tearDown()
        player?.view.removeFromSuperview()
        player = nil
        content = nil
        videoSize = nil
        webVideoReady = false
        scrollSpeed = 0
        video = VideoStatus()
        linkOpen = false
        editing = false
        cue = ""
        // A zero aspect ratio leaves AppKit's window manager with zero resize
        // increments. Its drag animation can then calculate a NaN height.
        panel.contentResizeIncrements = NSSize(width: 1, height: 1)
    }

    private func navigated(_ url: URL?, title: String?) {
        if let url, url.absoluteString != state.url, ["https", "http", "file"].contains(url.scheme?.lowercased()) {
            if XSignIn.intercept(url, from: self.url) { showXHelp(); return }
            if FeedSite.match(url) != .x || url.path == "/home" { dismissXHelp() }
            let previousVideo = self.url.flatMap(FloatURL.youTubeID)
            state.url = url.absoluteString
            if !isVideo { state.site = FeedSite.match(url) }
            if !isVideo, let nextVideo = FloatURL.youTubeID(url), nextVideo != previousVideo,
               Pref.bool("float.autoVideo"), state.site == nil || state.site == .youtube {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isVideo, self.url.flatMap(FloatURL.youTubeID) == nextVideo else { return }
                    self.switchKind(.video)
                }
            }
            if !editing { address = state.url }
            changed()
        }
        if let title, !title.isEmpty, title != state.title {
            state.title = title
            Badges.shared.heard(state.site, title: title)
            changed()
        }
    }

    /// Goes to what was typed in the toolbar: a link, a site, or words to search for.
    func go(_ raw: String) {
        guard let u = FloatURL.normalize(raw) else { return }
        dismissXHelp()
        linkOpen = false
        let kind: FloatKind = u.isFileURL || FloatURL.looksLikeVideo(u) ? .video : .web
        let reusePage = !isVideo && kind == .web && web != nil && failure == nil
        state.url = u.absoluteString
        state.title = u.isFileURL ? u.lastPathComponent : (u.host ?? "")
        state.subtitles = nil
        state.kind = kind
        state.site = kind == .web ? FeedSite.match(u) : nil
        address = state.url
        changed()
        if reusePage { web?.load(u) } else { makeContent() }
    }

    func showXHelp() {
        guard !isVideo, !xHelp else { return }
        if scrollSpeed > 0 { autoScroll(0) }
        xHelp = true
        let host = NSHostingView(rootView: XLoginCard(c: self))
        host.sizingOptions = []
        host.frame = content?.frame ?? container.bounds
        helpView = host
        container.addSubview(host)
        panel.makeKey()
        relayout()
    }

    func dismissXHelp() {
        helpView?.removeFromSuperview()
        helpView = nil
        xHelp = false
    }

    func openXLogin() {
        dismissXHelp()
        if url?.path == "/i/jf/onboarding/web", state.site == .x, failure == nil {
            panel.makeKey()
            panel.makeFirstResponder(web?.view)
        } else {
            go(XSignIn.login)
        }
    }

    func openXBrowser() {
        guard let home = URL(string: FeedSite.x.home), NSWorkspace.shared.open(home) else { return }
        dismissXHelp()
        setHidden(true)
    }

    func retry() {
        guard let web, let url else { makeContent(); return }
        setWebFailure(nil)
        web.retry(url)
    }

    func editLink() {
        panel.makeKey()
        if isVideo {
            address = ""
            linkOpen = true
        } else {
            showBar(true)
            editing = true
        }
    }

    /// Page ↔ just the video.
    func switchKind(_ kind: FloatKind) {
        guard kind != state.kind else { return }
        state.kind = kind
        state.site = kind == .web ? url.flatMap(FeedSite.match) : nil
        changed()
        makeContent()
    }

    func setMobile(_ on: Bool) {
        state.mobile = on
        changed()
        web?.setMobile(on)
    }

    func zoom(_ step: Int) {
        state.zoom = step == 0 ? 1 : min(3, max(0.5, state.zoom + Double(step) * 0.1))
        web?.view.pageZoom = state.zoom
        changed()
    }

    func autoScroll(_ speed: Double) {
        guard speed.isFinite, speed >= 0, !isVideo, speed != scrollSpeed else { return }
        if speed > 0 { lastScrollSpeed = speed }
        scrollSpeed = speed
        web?.autoScroll(speed)
    }

    func loadSubtitles() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.init(filenameExtension: "srt")!, .init(filenameExtension: "vtt")!]
        NSApp.activate()
        guard open.runModal() == .OK, let file = open.url else { return }
        attachSubtitles(file)
    }

    func attachSubtitles(_ file: URL) {
        state.subtitles = file.path
        changed()
        player?.load(subtitles: file)
    }

    // MARK: Window

    private func applyWindowState() {
        panel.level = state.pinned ? .floating : .normal
        panel.collectionBehavior = state.pinned ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed, .fullScreenAuxiliary]
        panel.alphaValue = ghost ? min(state.opacity, 0.5) : state.opacity
        panel.ignoresMouseEvents = ghost
        freeSubs?.level = panel.level
        freeSubs?.collectionBehavior = panel.collectionBehavior
    }

    func setPinned(_ on: Bool) {
        state.pinned = on
        applyWindowState()
        changed()
    }

    func setOpacity(_ value: Double) {
        state.opacity = value
        applyWindowState()
        changed()
    }

    /// Click-through: the window stays visible but clicks go to what's under it. Undo it from the
    /// folder, the window's row, or `nook float ghost off`.
    func setGhost(_ on: Bool) {
        ghost = on
        if on {
            showBar(false)
            setControls(false)
        } else if !isVideo { showBar(true) }
        applyWindowState()
        relayout()
    }

    // Use Book’s window-to-window transition. Only the temporary card moves,
    // so the page never reflows, loses its scroll position or reloads during a flight.
    private func fly(opening: Bool, from origin: NSRect? = nil) {
        let previous = flight?.current
        flight?.finish()
        flight = nil
        let frame = panel.frame
        if opening {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            container.layoutSubtreeIfNeeded()
        }
        let alpha = ghost ? min(state.opacity, 0.5) : state.opacity
        guard Motion.moves, let layer = container.layer else {
            if opening {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    panel.animator().alphaValue = alpha
                }
            } else { panel.orderOut(nil) }
            return
        }
        let fallback = NSRect(x: frame.midX - 24, y: frame.maxY - 24, width: 48, height: 24)
        let anchor = origin ?? AppModel.shared.status.buttonRect ?? fallback
        let start = panel.screen?.frame.intersects(anchor) == true ? anchor : fallback
        let card = CALayer()
        card.backgroundColor = NSColor(white: 0.09, alpha: 1).cgColor
        let size = container.bounds.size
        #if PORT
        card.contents = container
        let drawn = true
        #else
        var drawn = false
        if let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                               bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            layer.render(in: ctx)
            card.contents = ctx.makeImage()
            drawn = true
        }
        #endif
        if drawn {
            if opening && (web?.hasDocument == false || (player != nil && videoSize == nil)) {
                // WebKit has no first frame yet. Keep the launch dark, with the site's own mark,
                // without flashing an empty document.
                card.contents = nil
                let art = state.site?.brand.image ?? (isVideo ? NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 40, weight: .medium)) : nil)
                if let art {
                    let mark = CALayer(), side: CGFloat = 40, fit = min(side / art.size.width, side / art.size.height), box = CGSize(width: art.size.width * fit, height: art.size.height * fit)
                    mark.contents = art.white(box, scale: panel.backingScaleFactor)
                    mark.frame = CGRect(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2, width: box.width, height: box.height)
                    card.addSublayer(mark)
                } else {
                    let glyph = CATextLayer()
                    glyph.string = displayName
                    glyph.fontSize = 17
                    glyph.foregroundColor = NSColor.white.cgColor
                    glyph.alignmentMode = .center
                    glyph.truncationMode = .end
                    glyph.contentsScale = panel.backingScaleFactor
                    glyph.frame = CGRect(x: 16, y: size.height / 2 - 22, width: size.width - 32, height: 44)
                    card.addSublayer(glyph)
                }
            }
        }
        if !opening { panel.orderOut(nil) }
        flight = ZoomTransition(content: card, from: start, to: frame, start: previous?.rect,
                                radius: layer.cornerRadius, startOpacity: previous?.opacity ?? 0,
                                opening: opening, level: .statusBar, keyboard: origin == nil) { [weak self] in
            guard let self, opening, !state.hidden else { return }
            applyWindowState()
        }
        // Release the snapshot once the crossfade has completed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self, weak active = flight] in
            if let self, self.flight === active, active?.isDone == true { self.flight = nil }
        }
    }

    func setHidden(_ hidden: Bool, from origin: NSRect? = nil) {
        if hidden == state.hidden {
            if !hidden { panel.orderFrontRegardless() }
            return
        }
        state.hidden = hidden
        watchPlayback()
        changed()
        if hidden {
            endMove(flags: .option)
            optionsOpen = false
            linkOpen = false
            hover(false)
            if Pref.bool(Pref.floatPauseHidden) { web?.suspendMedia(true); player?.player.pause() }
            autoScroll(0)
            fly(opening: false)
            freeSubs?.orderOut(nil)
        } else {
            web?.suspendMedia(false)
            fly(opening: true, from: origin)
            relayout()
        }
    }

    /// Something would be lost by letting the page go.
    func isBusy() async -> Bool {
        guard let view = web?.view else { return false }
        if view.cameraCaptureState != .none || view.microphoneCaptureState != .none { return true }
        let written = "[...document.querySelectorAll('textarea,input:not([type]),input[type=text],input[type=email],[contenteditable=true],[contenteditable=\"\"]')].some(e=>(e.value??e.innerText??'').trim().length>0&&e.getClientRects().length>0)"
        return (try? await view.evaluateJavaScript(written)) as? Bool ?? false
    }

    /// Gives everything back but the window's place in the list.
    func release() { letGo() }

    func close() {
        letGo()
        onClose(state.id)
    }

    private func letGo() {
        flight?.finish()
        flight = nil
        saveFrame()
        if let p = prefsWatch { NotificationCenter.default.removeObserver(p) }
        prefsWatch = nil
        endMove(flags: .option)
        optionsOpen = false
        tearDownContent()
        freeSubs?.close()
        freeSubs = nil
        panel.delegate = nil
        panel.orderOut(nil)
        // Hosting views hold their observable controller strongly.
        panel.contentView = nil
        container.subviews = []
        bar = nil
        chrome = nil
        subs = nil
    }

    func bringForward() {
        if state.hidden { setHidden(false) } else { panel.orderFrontRegardless() }
    }

    /// A video keeps its own shape as you resize (a page can be any shape).
    private func fit(video size: CGSize) {
        guard isVideo, size.width > 0, size.height > 0 else { return }
        videoSize = size
        guard let screen = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let aspect = size.width / size.height
        guard aspect.isFinite, (0.15...8).contains(aspect) else { return }
        if stripHeight > 0 {
            panel.contentResizeIncrements = NSSize(width: 1, height: 1)
        } else {
            panel.contentAspectRatio = size
        }
        var f = FloatURL.fittedFrame(panel.frame, in: screen, aspect: aspect)
        if stripHeight > 0 {
            if f.midY > screen.midY { f.origin.y -= stripHeight }
            f.size.height += stripHeight
            f = FloatURL.fittedFrame(f, in: screen)
        }
        guard !panel.frame.equalTo(f) else { return }
        panel.setFrame(f, display: true)
        saveFrame()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard notification.object as? NSWindow === panel, !panel.occlusionState.contains(.visible) else { return }
        if scrollSpeed > 0 { autoScroll(0) }
        if !optionsOpen && !linkOpen { hover(false) }
    }

    func windowDidResize(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        panel.invalidateShadow()
        saveFrame()
    }

    func windowDidMove(_ notification: Notification) {
        if notification.object as? NSWindow === freeSubs { freeSubsMoved() }
    }

    func beginMove() {
        startFrame = panel.frame
        panel.onModifiersChanged = { [weak self] flags in self?.previewMove(flags: flags) }
    }

    func move(by delta: CGSize, flags: NSEvent.ModifierFlags) {
        guard let startFrame else { return }
        panel.setFrameOrigin(NSPoint(x: startFrame.minX + delta.width, y: startFrame.minY + delta.height))
        previewMove(flags: flags)
    }

    private func snapTarget(flags: NSEvent.ModifierFlags) -> CGRect? {
        guard let screen = (panel.screen ?? NSScreen.main)?.visibleFrame else { return nil }
        return FloatLayout.snapTarget(panel.frame, in: screen, enabled: Pref.bool(Pref.floatSnap),
                                      option: flags.contains(.option), command: flags.contains(.command))
    }

    private func previewMove(flags: NSEvent.ModifierFlags) {
        guard let target = snapTarget(flags: flags) else {
            snapHint?.orderOut(nil)
            return
        }
        if snapHint == nil {
            let hint = FloatingPanel()
            hint.ignoresMouseEvents = true
            hint.host(SnapHint(radius: FloatLayout.radius(width: target.width)))
            snapHint = hint
        }
        guard let hint = snapHint, !hint.isVisible || hint.frame != target else { return }
        hint.setFrame(target, display: true)
        hint.orderFrontRegardless()
    }

    func endMove(flags: NSEvent.ModifierFlags = [], cancelled: Bool = false) {
        guard let startFrame else { return }
        self.startFrame = nil
        panel.onModifiersChanged = nil
        snapHint?.orderOut(nil)
        snapHint = nil
        let target = cancelled ? startFrame : snapTarget(flags: flags)
            ?? FloatLayout.reachable(panel.frame, screens: NSScreen.screens.map(\.visibleFrame))
        if target != panel.frame { placeWindow(target) }
        else {
            saveFrame()
            placeFreeSubs()
        }
    }

    func moveToCorner(_ index: Int) {
        guard let screen = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        optionsOpen = false
        let size = panel.frame.size
        let (x, y) = FloatURL.corner(index, size: (size.width, size.height),
                                     screen: (screen.minX, screen.minY, screen.width, screen.height))
        placeWindow(FloatURL.fittedFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), in: screen))
    }

    private func placeWindow(_ frame: NSRect) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.snapDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.startFrame == nil, self.panel.delegate != nil else { return }
                self.saveFrame()
                self.placeFreeSubs()
            }
        }
    }

    private func saveFrame() {
        let f = panel.frame
        guard FloatLayout.validFrame(f) else { return }
        guard f.minX != state.x || f.minY != state.y || f.width != state.width || f.height != state.height else { return }
        state.x = f.minX
        state.y = f.minY
        state.width = f.width
        state.height = f.height
        changed()
    }

    private func changed() { onChange(state) }

    // MARK: Toolbar

    private func hover(_ inside: Bool) {
        hovering = inside
        if isVideo { return setControls((inside || linkOpen || scrubbing || optionsOpen) && !ghost) }
        showBar(!ghost)
    }

    // MARK: Video controls

    @ObservationIgnored private var notchVisible = false
    func watchFromNotch(_ visible: Bool) {
        notchVisible = visible
        watchPlayback()
    }

    @ObservationIgnored private var islandVisible = false
    func watchFromIsland(_ visible: Bool) {
        guard islandVisible != visible else { return }
        islandVisible = visible
        watchPlayback()
    }

    private func watchPlayback() {
        let details = controlsShown || notchVisible
        let watch = (details || islandVisible) && !state.hidden && panel.delegate != nil
        web?.watch(watch, changesOnly: !details)
        player?.watch(watch, changesOnly: !details)
    }

    private func setControls(_ show: Bool) {
        guard show != controlsShown else { scheduleHide(); return }
        controlsShown = show
        watchPlayback()
        scheduleHide()
    }

    /// The pointer moved over the video: show the controls, and hide them again after a still moment while it plays.
    private func pokeControls() {
        guard isVideo, hovering, !ghost else { return }
        lastMovement = ProcessInfo.processInfo.systemUptime
        if !controlsShown { setControls(true) }
    }

    // Only one pending hide operation, even on a high-frequency pointing device.
    private func scheduleHide() {
        hideControls?.cancel()
        hideControls = nil
        guard controlsShown, !video.paused, !scrubbing, !linkOpen, !optionsOpen else { return }
        lastMovement = ProcessInfo.processInfo.systemUptime
        hideAfterIdle(2.5)
    }

    private func hideAfterIdle(_ delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.controlsShown, !self.video.paused,
                  !self.scrubbing, !self.linkOpen, !self.optionsOpen else { return }
            let remaining = 2.5 - (ProcessInfo.processInfo.systemUptime - self.lastMovement)
            if remaining > 0 { self.hideAfterIdle(remaining) }
            else { self.setControls(false) }
        }
        hideControls = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func togglePlay() {
        web?.playPause()
        player?.playPause()
        video.paused.toggle() // The page or player confirms the change.
    }

    func skip(_ seconds: Double) {
        web?.skip(seconds)
        player?.skip(seconds)
        video.time = min(video.duration ?? .infinity, max(0, video.time + seconds))
        pokeControls()
    }

    // Preview locally. Decoding each intermediate frame wastes power during a long drag.
    func videoPreview(_ time: Double) { video.time = time }

    func seek(to seconds: Double, final: Bool) {
        video.time = seconds
        if let player { player.seek(to: seconds) } else if final { web?.seek(to: seconds) }
    }

    func setRate(_ rate: Double) {
        guard canChangeSpeed else { return }
        web?.setRate(rate)
        player?.setRate(rate)
    }

    func toggleMute() {
        web?.toggleMute()
        player?.toggleMute()
        video.muted.toggle()
    }

    /// Space or K plays and pauses, arrows skip 5 s (J and L 10 s), M mutes. Videos only: a page keeps its keys.
    private func key(_ e: NSEvent) -> Bool {
        if e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           e.charactersIgnoringModifiers?.lowercased() == "l" { editLink(); return true }
        if e.keyCode == 53 && startFrame != nil { endMove(cancelled: true); return true }
        if e.keyCode == 53 && xHelp { dismissXHelp(); return true }
        guard isVideo, !linkOpen, !optionsOpen, failure == nil,
              e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch (e.keyCode, e.charactersIgnoringModifiers?.lowercased()) {
        case (49, _), (_, "k"): togglePlay()
        case (123, _): skip(-5)
        case (124, _): skip(5)
        case (_, "j"): skip(-10)
        case (_, "l"): skip(10)
        case (_, "m"): toggleMute()
        default: return false
        }
        pokeControls()
        return true
    }

    /// ⌘V on a video window with a link copied: play that instead.
    private func pasted() -> Bool {
        guard isVideo, let link = FloatTool.clipboardLink() else { return false }
        go(link)
        return true
    }

    private func showBar(_ show: Bool) {
        guard let bar, !(show && ghost) else { return }
        barToken += 1
        let token = barToken
        if show == !bar.isHidden && bar.alphaValue == (show ? 1 : 0) { return }
        if show { bar.isHidden = false }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.moves ? (show ? 0.15 : 0.2) : 0
            bar.animator().alphaValue = show ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if !show, self?.barToken == token { bar.isHidden = true } }
        }
    }

    // MARK: Subtitles

    private var place: FloatSubPlace { FloatSubPlace.current(Pref.floatSubPlace) }
    private var drawsSubtitles: Bool { isVideo && FloatSubSource.current(Pref.floatSubSource) == .nook }

    private func receive(cue text: String) {
        guard drawsSubtitles else { return }
        cue = text
    }

    private func makeSubtitles() {
        if subs == nil {
            let host = NSHostingController(rootView: SubtitleHost(c: self))
            host.sizingOptions = []
            host.view.wantsLayer = true
            subs = host
        }
        guard let host = subs else { return }
        if place == .free, drawsSubtitles {
            host.view.removeFromSuperview()
            if freeSubs == nil {
                let p = FloatingPanel()
                p.isMovableByWindowBackground = true
                p.delegate = self
                freeSubs = p
            }
            freeSubs?.contentView = host.view
            applyWindowState()
        } else {
            freeSubs?.contentView = nil
            freeSubs?.orderOut(nil)
            if host.view.superview !== container { container.addSubview(host.view) }
        }
        restack()
    }

    private func relayout(animated: Bool = false) {
        container.needsLayout = true
        if animated, Motion.moves {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                container.layoutSubtreeIfNeeded()
            }
        }
        if place == .free { placeFreeSubs() }
    }

    private var stripHeight: CGFloat {
        guard drawsSubtitles, place == .below else { return 0 }
        return (CGFloat(Pref.double(Pref.floatSubSize)) * scale * 2.9).rounded()
    }

    /// Subtitles grow with the window (sized for a 480-point-wide one).
    var scale: CGFloat { min(2.2, max(0.72, state.width / 480)) }

    private func layoutViews() {
        let b = container.bounds
        container.layer?.cornerRadius = FloatLayout.radius(width: b.width)
        let strip = stripHeight
        // The page owns the whole area below its header. Hover must never
        // cover a website's search field or shift the document under the pointer.
        let header = isVideo || ghost ? 0 : Self.barHeight
        content?.frame = NSRect(x: 0, y: strip, width: b.width, height: max(0, b.height - strip - header))
        bar?.frame = NSRect(x: 0, y: b.height - Self.barHeight, width: b.width, height: Self.barHeight)
        chrome?.frame = content?.frame ?? b
        helpView?.frame = content?.frame ?? b
        guard let host = subs, host.view.superview === container else { return }
        guard drawsSubtitles, !cue.isEmpty else { host.view.frame = .zero; return }
        let fit = host.sizeThatFits(in: CGSize(width: b.width - 24, height: b.height))
        let w = min(fit.width, b.width - 24), h = min(fit.height, b.height)
        if place == .below {
            host.view.frame = NSRect(x: (b.width - w) / 2, y: max(0, (strip - h) / 2), width: w, height: h)
        } else {
            let lift = liveLift ?? Pref.double(Pref.floatSubLift)
            // Out of the way of the controls while they show.
            let clear: CGFloat = controlsShown && liveLift == nil ? 50 : 0
            let top = controlsShown ? 39.0 : 4.0
            let y = max(clear, min(b.height - h - top, strip + 4 + max(clear, CGFloat(lift) * (b.height - strip))))
            host.view.frame = NSRect(x: (b.width - w) / 2, y: y, width: w, height: h)
        }
    }

    /// The detached subtitle window: where you put it last, or under this window.
    private func placeFreeSubs() {
        guard let p = freeSubs, let host = subs, drawsSubtitles, place == .free else { return }
        guard !cue.isEmpty, !state.hidden else { p.orderOut(nil); return }
        let fit = host.sizeThatFits(in: CGSize(width: 900, height: 400))
        var anchor = NSPoint(x: panel.frame.midX, y: panel.frame.minY - 8)
        let saved = Pref.string(Pref.floatSubFree).split(separator: ",").compactMap { Double($0) }
        if saved.count == 2 { anchor = NSPoint(x: saved[0], y: saved[1]) }
        let target = NSRect(x: anchor.x - fit.width / 2, y: anchor.y - fit.height, width: fit.width, height: fit.height)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? panel.screen ?? NSScreen.main
        p.setFrame(screen.map { FloatURL.fittedFrame(target, in: $0.visibleFrame) } ?? target, display: true)
        p.orderFrontRegardless()
    }

    func windowDidEndLiveResize(_ notification: Notification) { relayout() }

    /// The detached subtitles were dragged: remember the spot (top centre).
    private func freeSubsMoved() {
        // Only a drag by hand counts (Nook placing it moves it too).
        guard let f = freeSubs?.frame, NSEvent.pressedMouseButtons != 0 else { return }
        UserDefaults.standard.set("\(Int(f.midX)),\(Int(f.maxY))", forKey: Pref.floatSubFree)
    }

    func liftEnded() {
        if let liveLift { UserDefaults.standard.set(liveLift, forKey: Pref.floatSubLift) }
        liveLift = nil
    }

    var contentHeight: CGFloat { container.bounds.height - stripHeight }

    private var prefsKey: String {
        if !isVideo {
            return [Pref.string("feeds.exclusions"),String(Pref.bool("feeds.filter")),String(Pref.bool("feeds.reposts"))].joined(separator: "|")
        }
        return [Pref.floatSubSource, Pref.floatSubPlace, Pref.floatSubSize, Pref.floatSubFont, Pref.floatSubBold,
         Pref.floatSubLift, Pref.floatSubFree].map { String(describing: UserDefaults.standard.object(forKey: $0) ?? "") }.joined(separator: "|")
    }

    private func prefsChanged() {
        let now = prefsKey
        guard now != lastPrefs else { return }
        if !isVideo {
            lastPrefs = now
            web?.refreshFilter()
            return
        }
        do {
            let sourceChanged = now.split(separator: "|").first != lastPrefs.split(separator: "|").first
            lastPrefs = now
            if sourceChanged {
                player?.setSubtitleSource(FloatSubSource.current(Pref.floatSubSource))
                web?.hideSiteCaptions(FloatSubSource.current(Pref.floatSubSource) != .site)
                if !drawsSubtitles { cue = "" }
            }
            if let videoSize { fit(video: videoSize) }
            makeSubtitles()
        }
        relayout()
    }
}

/// Tells the controller when the pointer comes and goes (one tracking area, no polling).
final class FloatContainer: NSView {
    var onHover: ((Bool) -> Void)?
    var onLayout: (() -> Void)?
    var onMove: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Moves arrive only while the pointer is over the window.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { onMove?() }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func layout() {
        super.layout()
        onLayout?()
    }
}

// MARK: - Toolbar

/// A separate, draggable title bar above each web page.
struct FloatBar: View {
    @Bindable var c: FloatController
    @AppStorage("feeds.filter") private var filter = false
    @FocusState private var focused: Bool

    private var signingIn: Bool {
        guard c.state.site == .x, let path = c.url?.path else { return false }
        return path.hasPrefix("/i/jf/") || path.hasPrefix("/i/flow/") || path == "/login"
    }

    private var compact: Bool { c.state.width < 342 }
    private var title: String {
        switch c.state.site {
        case .x: c.url?.path.hasPrefix("/notifications") == true ? "Notifications" : "X"
        case let site?: site.name
        case nil: c.displayName
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            if c.editing {
                BarButton("xmark", "Cancel editing (Esc)") { c.editing = false }
                TextField("Search or type a link", text: $c.address)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(.white.opacity(0.12), in: .capsule)
                    .focused($focused)
                    .onSubmit(openAddress)
                    .onExitCommand { c.editing = false }
                    .onAppear { c.address = c.state.url; focused = true }
                    .onChange(of: focused) { if !focused { c.editing = false } }
                BarButton("arrow.right.circle.fill", "Open link or search", action: openAddress)
                    .disabled(c.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                if c.state.site != nil {
                    BarButton("chevron.up", "Hide and keep your place") { c.setHidden(true) }
                } else {
                    BarButton("xmark", "Close") { c.close() }
                }
                if !compact && !signingIn && c.canGoBack {
                    BarButton("chevron.left", "Back") { c.web?.view.goBack() }
                }
                HStack(spacing: 5) {
                    if !compact || c.state.site != nil {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Text(title).font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity).frame(height: 32)
                .contentShape(.rect)
                .overlay { FloatDragArea(controller: c) }
                .help("Drag to move · ⌥ moves freely · ⌘ snaps to a corner")
                if signingIn {
                    Button(c.xHelp ? "Back to X" : "Sign-in help") {
                        if c.xHelp { c.dismissXHelp() } else { c.showXHelp() }
                    }
                    .font(.caption.bold()).buttonStyle(PressableStyle()).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.blue.opacity(0.38), in: .capsule)
                } else {
                    if !compact && c.state.site == nil {
                        BarButton("link", "Edit link or search (⌘L)") { c.editLink() }
                    }
                    if !compact && c.state.site == .x {
                        let notifications = c.url?.path.hasPrefix("/notifications") == true
                        BarButton(notifications ? "house" : "bell", notifications ? "Home timeline" : "Notifications") {
                            c.go(notifications ? FeedSite.x.home : "https://x.com/notifications")
                        }
                    }
                    BarButton(c.scrollSpeed > 0 ? "pause.fill" : "arrow.down.circle",
                              c.scrollSpeed > 0 ? "Pause scrolling" : "Start scrolling · speed in More") {
                        c.autoScroll(c.scrollSpeed > 0 ? 0 : c.lastScrollSpeed)
                    }
                    .background(.blue.opacity(c.scrollSpeed > 0 ? 0.8 : 0), in: .circle)
                    .disabled(c.failure != nil)
                }
                HStack(spacing: 0) {
                    if !compact || !signingIn {
                        BarButton(c.state.pinned ? "pin.fill" : "pin", c.state.pinned ? "Stop keeping on top" : "Keep on top") {
                            c.setPinned(!c.state.pinned)
                        }
                    }
                    more
                }
                .padding(.horizontal, 2)
                .glassEffect(.regular.tint(.white.opacity(0.04)), in: .capsule)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background {
            FloatDragArea(controller: c)
                .background(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.10)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(alignment: .bottomLeading) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            if c.pageProgress > 0 && c.pageProgress < 1 && c.failure == nil {
                GeometryReader { g in
                    Capsule().fill(.cyan).frame(width: g.size.width * c.pageProgress)
                }
                .frame(height: 2)
                .animation(Motion.moves ? Motion.press : nil, value: c.pageProgress)
                .accessibilityLabel("Loading page")
                .accessibilityValue(c.pageProgress.formatted(.percent))
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(Motion.tick, value: c.editing)
        .animation(Motion.tick, value: c.scrollSpeed > 0)
    }

    private func openAddress() {
        c.go(c.address)
        c.editing = false
    }

    private var more: some View {
        Menu {
            Button("Change Link…") { c.dismissXHelp(); c.editLink() }
            Button("Back") { c.web?.view.goBack() }.disabled(!c.canGoBack)
            Button("Forward") { c.web?.view.goForward() }.disabled(!c.canGoForward)
            if c.state.site == .x {
                Button("Home timeline") { c.go(FeedSite.x.home) }
                Button("Notifications") { c.go("https://x.com/notifications") }
                Button("Sign in to X…") { c.showXHelp() }
                Divider()
                Toggle("Filter X Posts", isOn: $filter)
                Button("Edit Exclusions…") { AppModel.shared.settings.show("feeds") }
                Divider()
            }
            Button("Reload") { c.web?.view.reload() }
            Toggle("Phone Layout", isOn: Binding(get: { c.state.mobile }, set: { c.setMobile($0) }))
            Picker("Auto-scroll speed", selection: Binding(get: { c.scrollSpeed }, set: { c.autoScroll($0) })) {
                Text("Off").tag(0.0)
                Text("Slowly").tag(25.0)
                Text("Steadily").tag(55.0)
                Text("Quickly").tag(110.0)
            }
            Menu("Zoom") {
                Button("Zoom In") { c.zoom(1) }
                Button("Zoom Out") { c.zoom(-1) }
                Button("Actual Size") { c.zoom(0) }
            }
            Button("Float Just the Video") { c.switchKind(.video) }
            Divider()
            WindowMenuItems(c: c)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold))
                .frame(width: 27, height: 28).contentShape(.circle)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Page and window options")
        .accessibilityLabel("More")
    }
}

/// The same window choices in a page's menu and a video's.
struct WindowMenuItems: View {
    let c: FloatController

    var body: some View {
        Toggle("Keep on Top", isOn: Binding(get: { c.state.pinned }, set: { c.setPinned($0) }))
        Menu("Move to Corner") {
            ForEach(Array(FloatTool.cornerNames.enumerated()), id: \.offset) { index, name in
                Button(name) { c.moveToCorner(index) }
            }
        }
        Toggle("Click Through", isOn: Binding(get: { c.ghost }, set: { c.setGhost($0) }))
        Picker("Opacity", selection: Binding(get: { c.state.opacity }, set: { c.setOpacity($0) })) {
            ForEach([1.0, 0.85, 0.7, 0.5, 0.35], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
        }
        Divider()
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.state.url, forType: .string)
        }
        if let url = c.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            Button("Open in Browser") { NSWorkspace.shared.open(url) }
            Button("Add to Favourites") { (AppModel.shared.tool("float") as? FloatTool)?.addBookmark(title: c.state.title, url: c.state.url) }
        }
        Button("Hide") { c.setHidden(true) }
        Button("Close") { c.close() }
    }
}

struct BarButton: View {
    @State private var over = false
    let symbol: String
    let help: String
    let action: () -> Void
    init(_ symbol: String, _ help: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Glyph(symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.white.opacity(over ? 0.14 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(PressableStyle(scale: 0.88))
        .onHover { over = $0 }
        .animation(Motion.press, value: over)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Subtitles

/// Subtitles as Nook draws them. On the video you can drag them up or down.
struct SubtitleHost: View {
    let c: FloatController
    @State private var start: Double?

    var body: some View {
        SubtitleText(text: c.cue, scale: c.scale)
            .gesture(WindowDragGesture(), including: FloatSubPlace.current(Pref.floatSubPlace) == .free ? .all : .none)
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { g in
                        guard FloatSubPlace.current(Pref.floatSubPlace) == .inside else { return }
                        let from = start ?? Pref.double(Pref.floatSubLift)
                        start = from
                        c.liveLift = min(0.85, max(0, from - g.translation.height / max(1, c.contentHeight)))
                    }
                    .onEnded { _ in
                        start = nil
                        c.liftEnded()
                    }
            )
    }
}

struct SubtitleText: View {
    let text: String
    var scale: CGFloat = 1
    @AppStorage(Pref.floatSubFont) private var font = "system"
    @AppStorage(Pref.floatSubColor) private var color = "white"
    @AppStorage(Pref.floatSubSize) private var size = 18.0
    @AppStorage(Pref.floatSubBackground) private var background = 0.55
    @AppStorage(Pref.floatSubBold) private var bold = true

    var body: some View {
        Text(text)
            .font(.system(size: size * scale, weight: bold ? .bold : .medium, design: (FloatSubFont(rawValue: font) ?? .system).design))
            .foregroundStyle((FloatSubColor(rawValue: color) ?? .white).color)
            .multilineTextAlignment(.center)
            .lineSpacing(1)
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 3 * scale)
            .background(.black.opacity(background), in: .rect(cornerRadius: 6 * scale, style: .continuous))
            // Words stay readable on a bright picture without a box.
            .shadow(color: .black.opacity(background < 0.35 ? 0.95 : 0), radius: 1.5, y: 1)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Choices

nonisolated enum FloatSubSource: String, Choice {
    case nook, site, off
    var label: String {
        switch self {
        case .nook: "Nook's (you style them)"
        case .site: "The site's own"
        case .off: "None"
        }
    }
}

nonisolated enum FloatSubPlace: String, Choice {
    case inside, below, free
    var label: String {
        switch self {
        case .inside: "On the video"
        case .below: "Under the video"
        case .free: "Anywhere (drag them)"
        }
    }
}

nonisolated enum FloatSubFont: String, Choice {
    case system, rounded, serif, mono
    var label: String {
        switch self {
        case .system: "Standard"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .mono: "Mono"
        }
    }
}

nonisolated enum FloatSubColor: String, Choice {
    case white, yellow, cyan, green, pink
    var label: String { rawValue.capitalized }
}

extension FloatSubFont {
    var design: Font.Design {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .mono: .monospaced
        }
    }
}

extension FloatSubColor {
    var color: Color {
        switch self {
        case .white: .white
        case .yellow: Color(red: 1, green: 0.9, blue: 0.25)
        case .cyan: .cyan
        case .green: Color(red: 0.45, green: 1, blue: 0.5)
        case .pink: .pink
        }
    }
}
