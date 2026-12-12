import AppKit
import NookCore
import SwiftUI

/// One floating window: a page or a video, its hover toolbar, and its subtitles.
///
/// Nothing here runs while you aren't touching it: the toolbar is shown by a tracking area
/// (enter and exit events only), subtitles arrive as events from the page or the player, and the
/// only timer is a quarter-second one-shot while the window is being dragged (to snap it to a
/// corner after you let go).
@Observable
final class FloatController: NSObject, NSWindowDelegate {
    private(set) var state: FloatWindowState
    var address = ""
    var cue = "" { didSet { if cue != oldValue { relayout() } } }
    var editing = false { didSet { if !editing, !hovering { showBar(false) } } }
    private(set) var hovering = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var scrollSpeed = 0.0
    private(set) var ghost = false
    /// Subtitle height while you drag them (nil: the saved one).
    var liveLift: Double? { didSet { relayout() } }
    /// What Nook's video controls show (updated only while they're on screen).
    private(set) var video = VideoStatus() {
        didSet { if video.paused != oldValue.paused { if video.paused { hideControls?.cancel() } else if controlsShown { scheduleHide() } } }
    }
    /// Nook's video controls are on screen.
    private(set) var controlsShown = false { didSet { if controlsShown != oldValue { relayout(animated: true) } } }
    var failure: String?
    /// The small link field on a video (from its menu, or by pasting).
    var linkOpen = false {
        didSet { if linkOpen { setControls(true) } else if controlsShown { scheduleHide() } }
    }
    /// Dragging along the timeline (the controls stay up meanwhile).
    var scrubbing = false { didSet { if oldValue != scrubbing { hover(hovering) } } }

    @ObservationIgnored let panel = FloatingPanel(resizable: true)
    @ObservationIgnored private(set) var web: FloatWeb?
    @ObservationIgnored private(set) var player: FloatPlayer?
    @ObservationIgnored private let container = FloatContainer()
    @ObservationIgnored private var content: NSView?
    @ObservationIgnored private var bar: NSHostingView<FloatBar>?
    @ObservationIgnored private var chrome: NSHostingView<VideoChrome>?
    @ObservationIgnored private var hideControls: DispatchWorkItem?
    @ObservationIgnored private var subs: NSHostingController<SubtitleHost>?
    @ObservationIgnored private var freeSubs: FloatingPanel?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored private var prefsWatch: NSObjectProtocol?
    @ObservationIgnored private var lastPrefs = ""
    @ObservationIgnored private var videoSize: CGSize?
    @ObservationIgnored private var settle: DispatchWorkItem?
    @ObservationIgnored private var barToken = 0
    @ObservationIgnored private let onChange: (FloatWindowState) -> Void
    @ObservationIgnored private let onClose: (UUID) -> Void

    static let barHeight: CGFloat = 34

    init(state: FloatWindowState, onChange: @escaping (FloatWindowState) -> Void, onClose: @escaping (UUID) -> Void) {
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
        container.layer?.cornerRadius = 12
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.onHover = { [weak self] in self?.hover($0) }
        container.onLayout = { [weak self] in self?.layoutViews() }
        container.onMove = { [weak self] in self?.pokeControls() }
        panel.contentView = container
        panel.onKey = { [weak self] in self?.key($0) ?? false }
        panel.onPaste = { [weak self] in self?.pasted() ?? false }
        panel.setFrame(NSRect(x: state.x, y: state.y, width: state.width, height: state.height), display: false)
        if let screen = (panel.screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrame(FloatURL.fittedFrame(panel.frame, in: screen), display: false)
            saveFrame()
        }
        applyWindowState()
        let bar = NSHostingView(rootView: FloatBar(c: self))
        bar.sizingOptions = []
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
        if !state.hidden { panel.orderFrontRegardless() }
    }

    var isWeb: Bool { web != nil }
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
            w.onError = { [weak self] message in
                self?.failure = message
                self?.restack()
                self?.relayout()
            }
            w.onCue = { [weak self] in self?.receive(cue: $0) }
            w.onVideoSize = { [weak self] in self?.fit(video: $0) }
            w.onState = { [weak self] in self?.video = $0 }
            w.view.pageZoom = state.zoom
            watches = [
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
            w.load(url)
        }
        address = state.url
        if let content { container.addSubview(content) }
        makeSubtitles()
        hover(hovering)
        relayout()
    }

    /// Video, then Nook's controls, subtitles, and the page toolbar on top.
    private func restack() {
        chrome?.isHidden = !isVideo && failure == nil
        if isVideo || failure != nil { bar?.isHidden = true }
        let subsView = subs?.view.superview === container ? subs?.view : nil
        for v in [chrome as NSView?, subsView, bar as NSView?] { if let v { container.addSubview(v) } }
    }

    private func tearDownContent() {
        setControls(false)
        hideControls?.cancel()
        failure = nil
        canGoBack = false
        canGoForward = false
        watches = []
        web?.tearDown()
        web?.view.removeFromSuperview()
        web = nil
        player?.tearDown()
        player?.view.removeFromSuperview()
        player = nil
        content = nil
        videoSize = nil
        scrollSpeed = 0
        video = VideoStatus()
        linkOpen = false
        editing = false
        cue = ""
        panel.contentAspectRatio = .zero
    }

    private func navigated(_ url: URL?, title: String?) {
        if let url, url.absoluteString != state.url, !url.absoluteString.hasPrefix("about:") {
            state.url = url.absoluteString
            if !editing { address = state.url }
            changed()
        }
        if let title, !title.isEmpty, title != state.title {
            state.title = title
            changed()
        }
    }

    /// Goes to what was typed in the toolbar: a link, a site, or words to search for.
    func go(_ raw: String) {
        guard let u = FloatURL.normalize(raw) else { return }
        linkOpen = false
        let kind: FloatKind = u.isFileURL || FloatURL.looksLikeVideo(u) ? .video : .web
        let reusePage = !isVideo && kind == .web && web != nil && failure == nil
        state.url = u.absoluteString
        state.title = u.isFileURL ? u.lastPathComponent : (u.host ?? "")
        state.subtitles = nil
        state.kind = kind
        address = state.url
        changed()
        if reusePage { web?.load(u) } else { makeContent() }
    }

    func retry() { makeContent() }

    func editLink() {
        panel.makeKey()
        if isVideo || failure != nil {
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
        changed()
        panel.contentAspectRatio = .zero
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
        }
        applyWindowState()
    }

    func setHidden(_ hidden: Bool) {
        state.hidden = hidden
        changed()
        if hidden {
            linkOpen = false
            hover(false)
            if Pref.bool(Pref.floatPauseHidden) { web?.pauseMedia(); player?.player.pause() }
            autoScroll(0)
            panel.orderOut(nil)
            freeSubs?.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            relayout()
        }
    }

    func close() {
        if let p = prefsWatch { NotificationCenter.default.removeObserver(p) }
        prefsWatch = nil
        settle?.cancel()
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
        onClose(state.id)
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
        panel.contentAspectRatio = stripHeight > 0 ? .zero : size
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

    func windowDidResize(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        panel.invalidateShadow()
        saveFrame()
    }

    func windowDidMove(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === freeSubs { return freeSubsMoved() }
        // Snap after the drag ends: wait until the button is up (no events say so for a window drag).
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settled() }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func settled() {
        guard NSEvent.pressedMouseButtons == 0 else { return windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel)) }
        if Pref.bool(Pref.floatSnap), let s = panel.screen?.visibleFrame {
            let f = panel.frame
            if let (x, y) = FloatURL.snap(frame: (f.minX, f.minY, f.width, f.height), screen: (s.minX, s.minY, s.width, s.height)),
               abs(x - f.minX) > 0.5 || abs(y - f.minY) > 0.5 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = Motion.moves ? 0.22 : 0
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                    panel.animator().setFrame(NSRect(x: x, y: y, width: f.width, height: f.height), display: true)
                }
                state.x = x
                state.y = y
                changed()
                return
            }
        }
        saveFrame()
        placeFreeSubs()
    }

    private func saveFrame() {
        let f = panel.frame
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
        if isVideo { return setControls((inside || linkOpen || scrubbing) && !ghost) }
        if inside { showBar(true) } else if !editing { showBar(false) }
    }

    // MARK: Video controls

    private func setControls(_ show: Bool) {
        hideControls?.cancel()
        guard show != controlsShown else { if show { scheduleHide() }; return }
        controlsShown = show
        web?.watch(show)
        player?.watch(show)
        if show { scheduleHide() }
    }

    /// The pointer moved over the video: show the controls, and hide them again after a still moment while it plays.
    private func pokeControls() {
        guard isVideo, hovering, !ghost else { return }
        setControls(true)
    }

    private func scheduleHide() {
        hideControls?.cancel()
        guard !video.paused, !scrubbing, !linkOpen else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.video.paused, !self.scrubbing, !self.linkOpen else { return }
            self.controlsShown = false
            self.web?.watch(false)
            self.player?.watch(false)
        }
        hideControls = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    func togglePlay() {
        web?.playPause()
        player?.playPause()
        video.paused.toggle() // at once; the page or player confirms
        scheduleHide()
    }

    func skip(_ seconds: Double) {
        web?.skip(seconds)
        player?.skip(seconds)
        video.time = min(video.duration ?? .infinity, max(0, video.time + seconds))
        pokeControls()
    }

    /// Seeks while you drag along the timeline (a page only when you let go: each seek reloads frames).
    func seek(to seconds: Double, final: Bool) {
        video.time = seconds
        if let player { player.seek(to: seconds) } else if final { web?.seek(to: seconds) }
    }

    func setRate(_ rate: Double) {
        web?.setRate(rate)
        player?.setRate(rate)
        video.rate = rate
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
        guard isVideo, !linkOpen, e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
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
        guard let bar, !(show && (ghost || failure != nil)) else { return }
        barToken += 1
        let token = barToken
        if show { bar.isHidden = false }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = show ? 0.15 : 0.2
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
        let strip = stripHeight
        content?.frame = NSRect(x: 0, y: strip, width: b.width, height: b.height - strip)
        bar?.frame = NSRect(x: 0, y: b.height - Self.barHeight, width: b.width, height: Self.barHeight)
        chrome?.frame = content?.frame ?? b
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
            let top = controlsShown ? 36.0 : 4.0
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
        [Pref.floatSubSource, Pref.floatSubPlace].map(Pref.string).joined(separator: "|")
    }

    private func prefsChanged() {
        let now = prefsKey
        if now != lastPrefs {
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

/// A page's toolbar, shown while the pointer is over the window. The link stays out of the way:
/// the page's name, quietly; click it to type a link or search.
struct FloatBar: View {
    @Bindable var c: FloatController
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            BarButton("xmark", "Close") { c.close() }
            BarButton("chevron.left", "Back") { c.web?.view.goBack() }.disabled(!c.canGoBack)
            BarButton("chevron.right", "Forward") { c.web?.view.goForward() }.disabled(!c.canGoForward)
            Group {
                if c.editing {
                    TextField("Search or type a link", text: $c.address)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(.white.opacity(0.12), in: .capsule)
                        .focused($focused)
                        .onSubmit {
                            c.go(c.address)
                            c.editing = false
                        }
                        .onExitCommand { c.editing = false }
                        .onAppear {
                            c.address = c.state.url
                            focused = true
                        }
                        .onChange(of: focused) {
                            if !focused { c.editing = false }
                        }
                        .transition(.opacity)
                } else {
                    HStack(spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal").font(.system(size: 10))
                            Text(c.displayName)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .contentShape(.rect)
                        .gesture(WindowDragGesture())
                        .help("Drag to move this page")
                        BarButton("link", "Edit link or search (⌘L)") { c.editLink() }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(Motion.tick, value: c.editing)
            BarButton("arrow.clockwise", "Reload") { c.web?.view.reload() }
            BarButton(c.state.pinned ? "pin.fill" : "pin", c.state.pinned ? "On top: click to let other windows cover it" : "Keep on top") {
                c.setPinned(!c.state.pinned)
            }
            Menu {
                Toggle("Phone Layout", isOn: Binding(get: { c.state.mobile }, set: { c.setMobile($0) }))
                Picker("Scroll by Itself", selection: Binding(get: { c.scrollSpeed }, set: { c.autoScroll($0) })) {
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
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 4)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background {
            // Drag the bar's background to move the window.
            Rectangle().fill(.black.opacity(0.35)).background(.ultraThinMaterial).gesture(WindowDragGesture())
        }
        .environment(\.colorScheme, .dark)
    }
}

/// The same window choices in a page's menu and a video's.
struct WindowMenuItems: View {
    let c: FloatController

    var body: some View {
        Toggle("Keep on Top", isOn: Binding(get: { c.state.pinned }, set: { c.setPinned($0) }))
        Toggle("Click Through", isOn: Binding(get: { c.ghost }, set: { c.setGhost($0) }))
        Picker("Opacity", selection: Binding(get: { c.state.opacity }, set: { c.setOpacity($0) })) {
            ForEach([1.0, 0.85, 0.7, 0.5, 0.35], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
        }
        Divider()
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.state.url, forType: .string)
        }
        if let url = c.url, !url.isFileURL {
            Button("Open in Browser") { NSWorkspace.shared.open(url) }
            Button("Add to Favourites") { (AppModel.shared.tool("float") as? FloatTool)?.addBookmark(title: c.state.title, url: c.state.url) }
        }
        Button("Hide") { c.setHidden(true) }
        Button("Close") { c.close() }
    }
}

struct BarButton: View {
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
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.88))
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
