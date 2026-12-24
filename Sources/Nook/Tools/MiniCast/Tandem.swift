import AppKit
import NookCore
import SwiftUI
#if !PORT
import WebKit
#endif

/// Tandem's background part. It runs while it's wanted and not a moment longer: turned on here or by
/// opening a device, and off again by itself once no screen has been open for a while.
@Observable
final class TandemService {
    static let shared = TandemService()
    enum State { case off, starting, on, stopping }
    private(set) var state = State.off
    /// When it turns itself off. Nothing while a screen is open, or when it should stay on.
    private(set) var ends: Date?
    /// macOS starts it when you log in.
    private(set) var always = false
    private(set) var devices: [TandemDevice] = TandemDevice.remembered
    var problem: String?
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var child: Process?
    @ObservationIgnored private var hadADB = true

    static var port: Int { let p = UserDefaults.standard.integer(forKey: Pref.tandemPort); return p > 0 ? p : 48480 }
    static var home: URL { URL(string: "http://localhost:\(port)/")! }
    static var installed: Bool { Companion.tandem.url != nil }
    /// Some Macs have a login job for it, made by Tandem. Nook starts and stops that one rather than run a second.
    nonisolated private static let label = "com.srihari.tandem-node"
    nonisolated private static var job: String? {
        #if PORT
        return nil
        #else
        let path = NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"
        return FileManager.default.fileExists(atPath: path) ? path : nil
        #endif
    }
    static var hasJob: Bool { job != nil }

    // MARK: On and off

    /// Looks once: is it answering, and does it start by itself?
    func look() async {
        guard state == .on || state == .off else { return }
        let up = await Self.answers(), start = await Self.startsAtLogin()
        guard state == .on || state == .off else { return }
        (state, always) = (up ? .on : .off, start)
        if up { devices = await TandemDevice.all() ?? devices; rest() } else { devices = TandemDevice.remembered; arm(nil) }
    }

    @discardableResult
    func turnOn() async -> Bool {
        if state == .starting { for _ in 0..<60 where state == .starting { try? await Task.sleep(for: .milliseconds(100)) }; return state == .on }
        problem = nil
        if await Self.answers() { state = .on } else {
            guard Self.installed else { problem = "Tandem isn’t on this Mac."; return false }
            state = .starting
            hadADB = Self.adb != nil
            let start = await Self.startsAtLogin()
            if let job = Self.job {
                _ = await Self.launchctl("enable", "gui/\(getuid())/\(Self.label)")
                _ = await Self.launchctl("bootstrap", "gui/\(getuid())", job)
                // Running now, but not at the next login unless you chose that.
                if !start { _ = await Self.launchctl("disable", "gui/\(getuid())/\(Self.label)") }
            } else if let app = Companion.tandem.url {
                let p = Process()
                #if PORT
                p.executableURL = app
                #else
                p.executableURL = app.appending(path: "Contents/MacOS/tandem-node")
                #endif
                (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
                if (try? p.run()) != nil { child = p }
            }
            var up = false
            for _ in 0..<50 where !up { try? await Task.sleep(for: .milliseconds(120)); up = await Self.answers() }
            guard up else { state = .off; problem = "Tandem didn’t start. Open the Tandem app once, then try again."; return false }
            (state, always) = (.on, start)
            UserDefaults.standard.set(true, forKey: Pref.tandemOurs)
        }
        rest()
        devices = await TandemDevice.all() ?? devices
        return true
    }

    func turnOff() async {
        guard state == .on else { return }
        problem = nil
        TandemScreen.closeAll()
        arm(nil)
        state = .stopping
        if let child { child.terminate(); self.child = nil }
        if Self.job != nil { _ = await Self.launchctl("bootout", "gui/\(getuid())/\(Self.label)") }
        UserDefaults.standard.set(false, forKey: Pref.tandemOurs)
        var up = true
        for _ in 0..<25 where up { up = await Self.answers(); if up { try? await Task.sleep(for: .milliseconds(120)) } }
        state = up ? .on : .off
        if up { problem = Companion.tandem.running != nil ? "The Tandem app is open and keeps it on. Quit Tandem to turn it off." : "Something else is keeping Tandem on." }
        // Looking for phones starts adb, which then stays for good. Put it back as it was.
        else if !hadADB, let adb = Self.adb {
            #if PORT
            Windows.call("process.end", ["id": Int(adb)])
            #else
            kill(adb, SIGTERM)
            #endif
            hadADB = true
        }
    }

    /// With login off it keeps running for now, and then ends like anything turned on here.
    func startAtLogin(_ on: Bool) async {
        guard let job = Self.job else { return }
        _ = await Self.launchctl(on ? "enable" : "disable", "gui/\(getuid())/\(Self.label)")
        if on, await !Self.answers() { _ = await Self.launchctl("bootstrap", "gui/\(getuid())", job); try? await Task.sleep(for: .milliseconds(400)) }
        if !on { UserDefaults.standard.set(true, forKey: Pref.tandemOurs) }
        await look()
    }

    /// Straight to a device: turns Tandem on if it has to.
    func open(_ device: TandemDevice) {
        guard device.ready else { return setUp() }
        TandemScreen.show(device)
    }
    func add() { TandemScreen.show(nil) }
    /// Phones and permissions are set up in Tandem's own app.
    func setUp() {
        guard let url = Companion.tandem.url else { problem = "Tandem isn’t on this Mac."; return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            let words = error?.localizedDescription
            Task { @MainActor in if let words { self.problem = words } else { AppModel.shared.notch.hide() } }
        }
    }

    // MARK: Turning itself off

    /// Call whenever a screen opens or closes, or the choice changes.
    func rest() {
        guard state == .on else { return arm(nil) }
        arm(always ? nil : OnDemand.ends(after: Pref.int(Pref.tandemUnused, 5), inUse: TandemScreen.any, from: .now))
    }

    private func arm(_ date: Date?) {
        ends = date
        timer?.cancel(); timer = nil
        guard let date else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(1, date.timeIntervalSinceNow), leeway: .seconds(20))
        t.setEventHandler { [weak self] in Task { await self?.expire() } }
        t.resume(); timer = t
    }

    func expire() async {
        guard state == .on, !TandemScreen.any, !always else { return rest() }
        // Your phone or another computer may be using this Mac’s Tandem right now.
        if await Self.othersConnected(Self.port) { return rest() }
        guard !TandemScreen.any else { return rest() }
        await turnOff()
    }

    /// Nook has just opened. If it left Tandem on, it still has to turn it off.
    func start() {
        guard Pref.bool(Pref.tandemOurs) else { return }
        Task { await look() }
    }
    func willTerminate() {
        child?.terminate()
        #if !PORT
        guard Pref.bool(Pref.tandemOurs), !always, state == .on, Self.job != nil else { return }
        let p = Process(); p.executableURL = URL(filePath: "/bin/launchctl"); p.arguments = ["bootout", "gui/\(getuid())/\(Self.label)"]
        (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try? p.run()
        UserDefaults.standard.set(false, forKey: Pref.tandemOurs)
        #endif
    }

    // MARK: Asking macOS

    /// For the `nook` command, which has no app around it: is anything listening?
    nonisolated static var listening: Bool {
        #if PORT
        return MainActor.assumeIsolated { Windows.values("port.about", ["port": port]).yes("listening") }
        #else
        let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
        let custom = UserDefaults.standard.integer(forKey: "tandem.port")
        var to = sockaddr_in()
        (to.sin_family, to.sin_port, to.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt16(custom > 0 ? custom : 48480).bigEndian, inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
        #endif
    }

    #if PORT
    private static var adb: Int32? { Windows.values("process.find", ["name": "adb.exe"]).whole("id").map(Int32.init) }
    #else
    private static var adb: pid_t? { Procs.all().first { Procs.path($0).hasSuffix("/adb") } }
    #endif

    private static func answers() async -> Bool {
        var ask = URLRequest(url: home.appending(path: "manifest.json"), cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 1.5)
        ask.httpMethod = "HEAD"
        return ((try? await URLSession.shared.data(for: ask))?.1 as? HTTPURLResponse)?.statusCode == 200
    }
    #if PORT
    private static func launchctl(_ args: String...) async -> Bool { false }
    private static func startsAtLogin() async -> Bool { false }
    private static func othersConnected(_ port: Int) async -> Bool { Windows.values("port.about", ["port": port]).yes("others") }
    #else
    @concurrent private static func run(_ tool: String, _ args: [String]) async -> (ok: Bool, out: String) {
        let p = Process(), pipe = Pipe()
        (p.executableURL, p.arguments, p.standardOutput, p.standardError) = (URL(filePath: tool), args, pipe, FileHandle.nullDevice)
        guard (try? p.run()) != nil else { return (false, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }
    private static func launchctl(_ args: String...) async -> Bool { await run("/bin/launchctl", args).ok }
    private static func startsAtLogin() async -> Bool {
        guard job != nil else { return false }
        return OnDemand.startsAtLogin(label, disabled: await run("/bin/launchctl", ["print-disabled", "gui/\(getuid())"]).out)
    }
    private static func othersConnected(_ port: Int) async -> Bool {
        OnDemand.othersConnected(await run("/usr/sbin/lsof", ["-nP", "-a", "-u", "\(getuid())", "-iTCP:\(port)", "-sTCP:ESTABLISHED", "-Fn"]).out, port: port)
    }
    #endif
}

// MARK: - A device's screen

/// One device in its own Nook window. The picture and the controls are Tandem's; there is no browser.
final class TandemScreen: NSObject, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private static var all: [String: TandemScreen] = [:]
    static var any: Bool { !all.isEmpty }
    static func closeAll() { all.values.forEach { $0.window.close() } }
    static func window(_ id: String) -> NSWindow? { all[id]?.window }
    var page: WKWebView? { web }
    static func screen(_ id: String) -> TandemScreen? { all[id] }

    /// No device means Tandem's own list, with adding one open.
    static func show(_ device: TandemDevice?) {
        let id = device?.id ?? ""
        if let open = all[id] { return open.front() }
        let s = TandemScreen(device)
        all[id] = s
        TandemService.shared.rest()
        s.front()
        Task { await s.connect() }
    }

    private let device: TandemDevice?
    private let window: ScreenWindow
    private var web: WKWebView?
    private var sized = false
    private let status = NSHostingView(rootView: AnyView(EmptyView()))

    private init(_ device: TandemDevice?) {
        self.device = device
        let phone = device?.kind == "phone"
        let room = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = device == nil ? NSSize(width: 560, height: 470) : phone ? NSSize(width: (room.height * 0.8 * 9 / 20).rounded(), height: (room.height * 0.8).rounded())
            : NSSize(width: (room.width * 0.66).rounded(), height: (room.width * 0.66 * 10 / 16).rounded())
        window = ScreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = device?.name ?? "Add a device"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = device == nil ? NSSize(width: 480, height: 400) : phone ? NSSize(width: 220, height: 400) : NSSize(width: 420, height: 260)
        window.center()
        window.delegate = self
        if phone {
            let keys = NSTitlebarAccessoryViewController()
            keys.view = NSHostingView(rootView: PhoneKeys { [weak self] in self?.run($0) })
            keys.view.frame.size = keys.view.fittingSize
            keys.layoutAttribute = .trailing
            window.addTitlebarAccessoryViewController(keys)
        }
        status.frame = window.contentView!.bounds
        status.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(status)
    }

    private func front() { NSApp.activate(); window.makeKeyAndOrderFront(nil); AppModel.shared.notch.hide() }

    private func say(_ text: String, retry: Bool = false) {
        status.isHidden = false
        status.rootView = AnyView(ScreenStatus(text: text, retry: retry ? { [weak self] in Task { await self?.connect() } } : nil))
    }

    private func connect() async {
        let service = TandemService.shared
        say(service.state == .on ? "Connecting…" : "Turning Tandem on…")
        guard await service.turnOn() else { return say(service.problem ?? "Tandem didn’t start.", retry: true) }
        guard Self.all.values.contains(where: { $0 === self }) else { return service.rest() }
        web?.removeFromSuperview()
        let config = WKWebViewConfiguration()
        // Nothing is kept: no pictures of your screens, no cookie.
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(Weak(self), name: "nook")
        config.userContentController.addUserScript(WKUserScript(source: device == nil ? Self.dressAdding : Self.dress, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: window.contentView!.bounds, configuration: config)
        view.autoresizingMask = [.width, .height]
        view.underPageBackgroundColor = .black
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = self
        window.contentView!.addSubview(view, positioned: .below, relativeTo: status)
        web = view
        view.load(URLRequest(url: TandemService.home, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
    }

    /// Leaves only the picture: the window has the name and the buttons.
    private static let dress = """
    (() => {
      const s = new CSSStyleSheet();
      s.replaceSync(`#home,#startup,#login,#bar{display:none!important} #viewer,body,html{background:#000!important} #viewer #canvas,#viewer #video{border-radius:0!important;outline:none}
        .veil{font:500 14px -apple-system,system-ui;background:#000!important;color:#fffc!important} .veil button{font:600 13px -apple-system,system-ui;color:#000;background:#fff;border:0;border-radius:99px;padding:8px 16px}`);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, s];
      const tell = (m) => webkit.messageHandlers.nook.postMessage(m);
      fit = function () {
        const el = viewer.el || document.querySelector('#canvas');
        if (!viewer.w) return;
        const k = Math.min(innerWidth / viewer.w, innerHeight / viewer.h);
        el.style.width = viewer.w * k + 'px'; el.style.height = viewer.h * k + 'px';
        resetZoom(false);
      };
      addEventListener('resize', () => fit());
      const size = setSize; setSize = function (w, h) { size(w, h); tell({ w, h }); };
    })();
    """

    /// Only the steps for adding a device, filling the window. Finishing closes it.
    private static let dressAdding = """
    (() => {
      const s = new CSSStyleSheet();
      s.replaceSync(`html,body{background:#000!important} #home,#startup,#login,#viewer{visibility:hidden!important} *{animation:none!important}
        dialog#add{position:fixed;inset:0;width:100%;height:100%;max-width:none;max-height:none;margin:0;padding:22px 30px 26px;border:0;border-radius:0;box-shadow:none;background:#000;color:#fff;font-family:-apple-system,system-ui;overflow:auto}
        dialog#add::backdrop{background:#000} #add h2{display:none} #add p,#add .small,#add summary{color:#ffffffc7}
        #add .tabs{background:#ffffff14;border:0;border-radius:99px;padding:3px} #add .tab{border:0;border-radius:99px;background:none;color:#ffffffc7} #add .tab[aria-selected=true]{background:#f2f2f2;color:#000;box-shadow:none}
        #add .cmd,#add input:not([type=checkbox]){background:#ffffff14;border:0;border-radius:16px;color:#fff} #add .copy,#add .ghost{background:#ffffff24;border:0;border-radius:99px;color:#fff} #add .primary{background:#f2f2f2;color:#000;border:0;border-radius:99px}
        #add :focus-visible{outline:2px solid #fff9;outline-offset:2px}`);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, s];
      document.querySelector('#add').addEventListener('close', () => webkit.messageHandlers.nook.postMessage({ done: 1 }));
    })();
    """

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        Task {
            do {
                if let device {
                    _ = try await web.callAsyncJavaScript("""
                        for (let i = 0; i < 80 && !info; i++) await new Promise(r => setTimeout(r, 50));
                        if (!info) throw new Error('Tandem didn’t answer.');
                        openViewer({ id, name, kind });
                        """, arguments: ["id": device.id, "name": device.name, "kind": device.kind], contentWorld: .page)
                } else {
                    _ = try await web.callAsyncJavaScript("for (let i = 0; i < 80 && !info; i++) await new Promise(r => setTimeout(r, 50)); document.querySelector('#add-open').click();", contentWorld: .page)
                }
                status.isHidden = true
                window.makeFirstResponder(web)
            } catch { say("Nook couldn’t open this screen. Tandem may need an update.", retry: true) }
        }
    }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { say("Tandem stopped answering.", retry: true) }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { say("The screen stopped.", retry: true) }
    /// Only Tandem's own pages belong in here.
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.host() == "localhost", url.port == TandemService.port { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["done"] != nil { window.performClose(nil); Task { await TandemService.shared.look() }; return }
        guard let w = body["w"] as? Double, let h = body["h"] as? Double, w > 0, h > 0 else { return }
        shape(CGSize(width: w, height: h))
    }

    /// The window takes the shape of the screen, so there are no black bars, also after a phone turns.
    private func shape(_ s: CGSize) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        let room = (window.screen ?? NSScreen.screens[0]).visibleFrame, now = window.contentLayoutRect.size, chrome = window.frame.height - now.height
        let fit = ScreenFit.size(s, inside: CGSize(width: room.width * 0.92, height: room.height * 0.92 - chrome), near: sized ? now : CGSize(width: max(now.width, now.height), height: max(now.width, now.height)))
        window.contentAspectRatio = s
        sized = true
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: fit))
        frame.origin = NSPoint(x: min(max(window.frame.midX - frame.width / 2, room.minX), room.maxX - frame.width), y: min(max(window.frame.midY - frame.height / 2, room.minY), room.maxY - frame.height))
        guard abs(frame.width - window.frame.width) > 1 || abs(frame.height - window.frame.height) > 1 else { return }
        window.setFrame(frame, display: true, animate: Motion.moves && window.isVisible)
    }

    private func run(_ key: PhoneKeys.Key) { web?.evaluateJavaScript("send(MSG.nav,[\(key.rawValue)])") ; window.makeFirstResponder(web) }

    func windowWillClose(_ notification: Notification) {
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        Self.all[device?.id ?? ""] = nil
        TandemService.shared.rest()
    }

    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var to: TandemScreen?
        init(_ to: TandemScreen) { self.to = to }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { to?.userContentController(c, didReceive: message) }
    }
}

/// Keys go to the other device, apart from closing, minimising and pasting.
private final class ScreenWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": performClose(nil); return true
            case "m": performMiniaturize(nil); return true
            case "v": return NSApp.sendAction(Selector(("paste:")), to: firstResponder, from: self)
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct ScreenStatus: View {
    let text: String, retry: (() -> Void)?
    var body: some View {
        VStack(spacing: 14) {
            if retry == nil { ProgressView().controlSize(.small) }
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
            if let retry { Button("Try again", action: retry).buttonStyle(.glass) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }
}

private struct PhoneKeys: View {
    /// Tandem's numbers for an Android phone's own buttons.
    enum Key: Int, CaseIterable {
        case back = 0, home, recents, power, rotate = 6
        var name: String { switch self { case .back: "Back"; case .home: "Home"; case .recents: "Recent apps"; case .power: "Screen on or off"; case .rotate: "Turn the screen" } }
        var symbol: String { switch self { case .back: "chevron.backward"; case .home: "circle"; case .recents: "square.on.square"; case .power: "power"; case .rotate: "rotate.right" } }
    }
    let press: (Key) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Key.allCases, id: \.self) { key in
                Button { press(key) } label: { Glyph(key.symbol).font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 24).contentShape(.rect) }
                    .buttonStyle(.plain).help(key.name).accessibilityLabel(key.name)
            }
        }
        .foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 8).fixedSize()
    }
}

#if os(Windows)
private func getuid() -> Int { 0 }
#endif
