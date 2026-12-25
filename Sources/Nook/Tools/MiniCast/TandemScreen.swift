import AppKit
import SwiftUI
import UniformTypeIdentifiers
#if !PORT
import WebKit
#endif

/// What Tandem's windows ask of Nook, and tell it.
protocol TandemScreens: AnyObject {
    /// A window needs Tandem: `TandemScreen.ready` or `TandemScreen.trouble` answers.
    func need()
    /// One has opened or closed.
    func changed()
    /// A device has let you in, or was taken off the list.
    func learned(_ id: String)
    func forgot(_ id: String)
}

/// Tandem's own pages in windows: one for this Mac and the list of devices, and one for each device being used. Only the first
/// holds the key to this Mac's settings, and none of them ever leaves Tandem's address. On a Mac they are in a program of their
/// own (Sources/TandemWindow), so everything they needed goes with the last one.
final class TandemScreen: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private static var all: [String: TandemScreen] = [:]
    static weak var nook: TandemScreens?
    static var open: [String] { Array(all.keys) }
    static func closeAll() { all.values.forEach { $0.window.close() } }
    static func screen(_ id: String) -> TandemScreen? { all[id] }
    var page: WKWebView? { web }

    /// An empty id means this Mac and the list.
    static func show(_ id: String, name: String, phone: Bool) {
        if let open = all[id] { return open.front() }
        let s = TandemScreen(id, name: name, phone: phone)
        all[id] = s
        nook?.changed()
        s.front()
        s.connect()
    }

    /// Tandem is running at this address. The key is only for this Mac's own settings.
    static func ready(_ home: String, key: String) { for s in all.values where s.waiting { s.load(home, key) } }
    /// Or it isn't, and why. If it comes up after all, they go on by themselves.
    static func trouble(_ text: String) { for s in all.values where s.waiting { s.say(text, retry: true) } }

    /// Which devices let you in is kept, as in Tandem's own app: nothing else is.
    private static var kept: WKWebsiteDataStore?
    private static func store() -> WKWebsiteDataStore {
        if let kept { return kept }
        #if PORT
        let made = WKWebsiteDataStore.default()
        #else
        // Checks leave nothing behind.
        let made = ProcessInfo.processInfo.environment["NOOK_TANDEM"] != nil ? WKWebsiteDataStore.nonPersistent() : WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6E6F6F6B-7461-4E64-A56D-000000000002")!)
        #endif
        kept = made
        return made
    }

    private let id: String
    let window: NSWindow
    private var web: WKWebView?
    private var title: NSKeyValueObservation?
    private let status = NSHostingView(rootView: AnyView(EmptyView()))
    private var ours: Bool { id.isEmpty }
    /// Asked for Tandem, and not answered yet.
    private var waiting = false
    /// Where Tandem is, the only place these may go.
    private var home: URL?

    private init(_ id: String, name: String, phone: Bool) {
        self.id = id
        let room = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame, wide = min(1280, (room.width * 0.7).rounded())
        let size = id.isEmpty ? NSSize(width: 560, height: min(720, room.height * 0.9)) : phone ? NSSize(width: 440, height: min(860, room.height * 0.9)) : NSSize(width: wide, height: (wide * 0.68).rounded())
        window = ScreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = name
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 360, height: 420)
        window.center()
        window.delegate = self
        status.frame = window.contentView!.bounds
        status.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(status)
    }

    private func front() { NSApp.activate(); if window.isMiniaturized { window.deminiaturize(nil) }; window.makeKeyAndOrderFront(nil) }

    private func say(_ text: String, retry: Bool = false) {
        status.isHidden = false
        status.rootView = AnyView(ScreenStatus(text: text, retry: retry ? { [weak self] in self?.connect() } : nil))
    }

    private func connect() {
        waiting = true
        say("Connecting…")
        Self.nook?.need()
    }

    private func load(_ address: String, _ key: String) {
        waiting = false
        guard let url = URL(string: address + (ours ? "#local=" + key : "#view=" + id)) else { return }
        home = url
        web?.removeFromSuperview()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.store()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: window.contentView!.bounds, configuration: config)
        view.autoresizingMask = [.width, .height]
        (view.navigationDelegate, view.uiDelegate) = (self, self)
        window.contentView!.addSubview(view, positioned: .below, relativeTo: status)
        web = view
        if !ours { title = view.observe(\.title) { [weak self] web, _ in MainActor.assumeIsolated { if let name = web.title, !name.isEmpty { self?.window.title = name } } } }
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        status.isHidden = true
        window.makeFirstResponder(web)
        guard !ours else { return }
        // Taken off the list since it was last opened: Tandem's list knows how to ask it again.
        let id = id
        web.evaluateJavaScript("(localStorage.getItem('tandem.computers') || '').includes('\(id)')") { [weak self] there, _ in
            MainActor.assumeIsolated {
                guard there as? Bool == false, let self, Self.all[id] === self else { return }
                Self.nook?.forgot(id)
                Self.show("", name: "Tandem", phone: false)
                self.window.close()
            }
        }
    }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        // A request Nook answered with a window counts as one that failed.
        if (error as NSError).domain == NSURLErrorDomain { say("Tandem stopped answering.", retry: true) }
    }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { say("The screen stopped.", retry: true) }

    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.scheme == home?.scheme, url.host() == home?.host(), url.port == home?.port else { return decisionHandler(.cancel) }
        // Not a place to go: how Tandem's page asks for a device's window (its ui/src/lib/desktop.ts).
        guard ours, url.path() == "/window" else { return decisionHandler(url.path() == "/browser" ? .cancel : .allow) }
        decisionHandler(.cancel)
        let asked = URLComponents(string: "?" + (url.fragment() ?? ""))?.queryItems ?? []
        guard let id = asked.first(where: { $0.name == "view" })?.value, (1...64).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return }
        Self.nook?.learned(id)
        let phone = asked.first { $0.name == "os" }?.value == "android"
        Task { Self.show(id, name: "Tandem", phone: phone) }
    }
    func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme == "https" { NSWorkspace.shared.open(url) }
        return nil
    }
    #if !PORT
    func webView(_ web: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
    #endif

    func windowWillClose(_ notification: Notification) {
        title?.invalidate(); title = nil
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        Self.all[id] = nil
        if Self.all.isEmpty { Self.kept = nil }
        Self.nook?.changed()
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
            Text(text).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
            if let retry { Button("Try again", action: retry).buttonStyle(.glass) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
    }
}
