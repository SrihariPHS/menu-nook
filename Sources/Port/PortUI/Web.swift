// Web pages. Windows draws them with Edge's engine, which every Windows 11 PC has. The names are WebKit's, so the pages,
// the videos and Tandem's screens use the Mac's own code.

public final class WKNavigation: NSObject {}
public enum WKNavigationActionPolicy: Sendable { case cancel, allow, download }
public enum WKNavigationResponsePolicy: Sendable { case cancel, allow, download }
public enum WKNavigationType: Sendable { case linkActivated, other }
public final class WKFrameInfo: NSObject { public let isMainFrame: Bool; init(_ main: Bool) { isMainFrame = main } }
public final class WKNavigationAction: NSObject {
    public let request: URLRequest, targetFrame: WKFrameInfo?, navigationType: WKNavigationType, shouldPerformDownload = false
    init(_ u: URL, main: Bool, clicked: Bool) { request = URLRequest(url: u); targetFrame = WKFrameInfo(main); navigationType = clicked ? .linkActivated : .other }
}
public final class WKNavigationResponse: NSObject { public let response = _response, canShowMIMEType = true }
public final class WKOpenPanelParameters: NSObject { public let allowsMultipleSelection = true, allowsDirectories = false }
public final class WKSecurityOrigin: NSObject {}
public final class WKWindowFeatures: NSObject {}
public enum WKMediaCaptureType: Sendable { case camera, microphone, cameraAndMicrophone }
public enum WKMediaCaptureState: Sendable { case none, active, muted }
public enum WKPermissionDecision: Sendable { case prompt, grant, deny }
public struct WKError { public static let errorDomain = "WebKitErrorDomain" }

public protocol WKNavigationDelegate: AnyObject {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error)
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView)
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void)
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload)
}
extension WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {}
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {}
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {}
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) { decisionHandler(.allow) }
    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {}
}
/// Choosing files, and what a page asks in a dialog, are the engine's own on Windows.
public protocol WKUIDelegate: AnyObject {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView?
}
extension WKUIDelegate { public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil } }
public final class WKDownload: NSObject { public weak var delegate: WKDownloadDelegate? }
public protocol WKDownloadDelegate: AnyObject {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void)
    func downloadDidFinish(_ download: WKDownload)
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?)
}

public final class WKScriptMessage: NSObject { public let body: Any, frameInfo = WKFrameInfo(true); init(_ b: Any) { body = b } }
public protocol WKScriptMessageHandler: AnyObject { func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) }
public final class WKContentWorld: NSObject { public static let page = WKContentWorld(), defaultClient = WKContentWorld() }
public enum WKUserScriptInjectionTime: Sendable { case atDocumentStart, atDocumentEnd }
public final class WKUserScript: NSObject { let source: String, end: Bool; public init(source: String, injectionTime: WKUserScriptInjectionTime, forMainFrameOnly: Bool) { (self.source, end) = (source, injectionTime == .atDocumentEnd) } }
public final class WKContentRuleList: NSObject { let hosts: [String]; init(_ h: [String]) { hosts = h } }
public final class WKContentRuleListStore: NSObject {
    private static let one = WKContentRuleListStore()
    public static func `default`() -> WKContentRuleListStore! { one }
    /// Only rules that block a site and everything under it, which are the ones Nook writes.
    public func compileContentRuleList(forIdentifier: String!, encodedContentRuleList json: String!, completionHandler: @escaping (WKContentRuleList?, Error?) -> Void) {
        let rules = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
        completionHandler(WKContentRuleList(rules.compactMap { (($0["trigger"] as? [String: Any])?["url-filter"] as? String)?.components(separatedBy: ")?").last?.replacingOccurrences(of: "\\", with: "") }), nil)
    }
}
public final class WKUserContentController: NSObject {
    var handler: WKScriptMessageHandler?, scripts: [WKUserScript] = [], hosts: [String] = []
    weak var view: WKWebView?
    public func add(_ h: WKScriptMessageHandler, name: String) { handler = h }
    public func addUserScript(_ s: WKUserScript) { scripts.append(s) }
    public func add(_ l: WKContentRuleList) { hosts += l.hosts; view?.tell("block", ["hosts": l.hosts]) }
    public func removeScriptMessageHandler(forName: String) { handler = nil }
    public func removeAllScriptMessageHandlers() { handler = nil }
}
public final class WKWebsiteDataStore: NSObject {
    private static let kept = WKWebsiteDataStore(true)
    let keeps: Bool
    private init(_ k: Bool) { keeps = k }
    public static func `default`() -> WKWebsiteDataStore { kept }
    public static func nonPersistent() -> WKWebsiteDataStore { .init(false) }
    public static func allWebsiteDataTypes() -> Set<String> { ["all"] }
    public func removeData(ofTypes: Set<String>, modifiedSince: Date, completionHandler: @escaping () -> Void) { Windows.ask("web.forget") { _ in completionHandler() } }
}
public struct WKAudiovisualMediaTypes: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let all = Self(rawValue: .max) }
public final class WKPreferences: NSObject { public var isElementFullscreenEnabled = false }
public final class WKWebViewConfiguration: NSObject {
    public var websiteDataStore = WKWebsiteDataStore.default(), userContentController = WKUserContentController(), preferences = WKPreferences()
    public var allowsAirPlayForMediaPlayback = false, mediaTypesRequiringUserActionForPlayback: WKAudiovisualMediaTypes = []
}

#if canImport(Darwin)
public typealias _Watch = NSKeyValueObservation
private final class Nothing: NSObject { @objc dynamic var x = 0 }
#else
public final class NSKeyValueObservation: NSObject { public func invalidate() {} }
public typealias _Watch = NSKeyValueObservation
#endif
public struct _Change<V> { public let newValue: V?, oldValue: V? }

/// One page. It lies under Nook's own drawing, which is left open where the page is.
open class WKWebView: NSView {
    private static var last = 0, open: [Int: () -> WKWebView?] = [:], ear: Windows.Ear?
    let id: Int
    public let configuration: WKWebViewConfiguration
    public weak var navigationDelegate: WKNavigationDelegate?, uiDelegate: WKUIDelegate?
    public var allowsBackForwardNavigationGestures = false, allowsMagnification = false, underPageBackgroundColor: NSColor?
    public var customUserAgent: String? { didSet { if customUserAgent != oldValue { tell("agent", ["value": customUserAgent ?? ""]) } } }
    public var pageZoom: CGFloat = 1 { didSet { if pageZoom != oldValue { tell("zoom", ["value": Double(pageZoom)]) } } }
    public private(set) var url: URL? { didSet { if url != oldValue { changed(\WKWebView.url) } } }
    public private(set) var title: String? { didSet { if title != oldValue { changed(\WKWebView.title) } } }
    public private(set) var estimatedProgress = 0.0 { didSet { changed(\WKWebView.estimatedProgress) } }
    public private(set) var canGoBack = false { didSet { if canGoBack != oldValue { changed(\WKWebView.canGoBack) } } }
    public private(set) var canGoForward = false { didSet { if canGoForward != oldValue { changed(\WKWebView.canGoForward) } } }
    public private(set) var isLoading = false
    public private(set) var cameraCaptureState = WKMediaCaptureState.none, microphoneCaptureState = WKMediaCaptureState.none
    private var watchers: [AnyKeyPath: [() -> Void]] = [:], going: WKNavigation?, saving: [Int: WKDownload] = [:]

    public init(frame: CGRect, configuration: WKWebViewConfiguration) {
        Self.last += 1; id = Self.last; self.configuration = configuration
        super.init(frame: frame)
        let c = configuration.userContentController
        c.view = self
        Self.open[id] = { [weak self] in self }
        if Self.ear == nil { Self.ear = Windows.on("web") { v in if let id = v.whole("id"), let w = Self.open[id]?() { w.heard(v.text("what") ?? "", v) } } }
        Windows.call("web.open", ["id": id, "kept": configuration.websiteDataStore.keeps, "hold": !configuration.mediaTypesRequiringUserActionForPlayback.isEmpty])
        // The page's scripts are added a moment later, before anything is loaded.
    }
    public required init?(coder: NSCoder) { nil }
    isolated deinit { Self.open[id] = nil; Windows.call("web.close", ["id": id]) }

    private var dressed = false
    /// The scripts and what is blocked, which are all known by the time something is loaded.
    private func dress() {
        guard !dressed else { return }
        dressed = true
        let c = configuration.userContentController
        tell("dress", ["scripts": c.scripts.map { $0.end ? "(function(){function go(){\n\($0.source)\n}if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',go);else go()})()" : $0.source }, "hosts": c.hosts])
    }
    func tell(_ what: String, _ v: Windows.Values = [:]) { var v = v; v["id"] = id; v["what"] = what; Windows.call("web.do", v) }

    @discardableResult public func load(_ r: URLRequest) -> WKNavigation? { guard let u = r.url else { return nil }; dress(); tell("load", ["url": u.absoluteString]); return nil }
    @discardableResult public func loadFileURL(_ u: URL, allowingReadAccessTo: URL) -> WKNavigation? { dress(); tell("load", ["url": u.absoluteString]); return nil }
    /// A page of Nook's own, which may show files in this folder as `https://nook.files/…`.
    public func _load(html: String, folder: URL?) { dress(); tell("html", ["html": html, "folder": folder?.path ?? ""]) }
    @discardableResult public func reload() -> WKNavigation? { guard url != nil else { return nil }; tell("reload"); return WKNavigation() }
    @discardableResult public func goBack() -> WKNavigation? { tell("back"); return nil }
    @discardableResult public func goForward() -> WKNavigation? { tell("ahead"); return nil }
    public func stopLoading() { tell("stop") }
    public func pauseAllMediaPlayback(completionHandler: (() -> Void)? = nil) { evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.pause()})"); completionHandler?() }
    public func setAllMediaPlaybackSuspended(_ on: Bool, completionHandler: (() -> Void)? = nil) { tell("hold", ["on": on]); completionHandler?() }
    public static func handlesURLScheme(_ s: String) -> Bool { ["http", "https", "file", "about", "data", "blob", "ws", "wss", "javascript"].contains(s.lowercased()) }

    public func evaluateJavaScript(_ js: String, completionHandler: ((Any?, Error?) -> Void)? = nil) {
        guard let completionHandler else { return tell("run", ["js": js]) }
        Windows.ask("web.ask", ["id": id, "js": js]) { completionHandler($0, nil) }
    }
    public func evaluateJavaScript(_ js: String, in frame: WKFrameInfo?, in world: WKContentWorld, completionHandler: ((Result<Any, Error>) -> Void)? = nil) { tell("run", ["js": js]) }
    /// Runs the body of an async function with these to hand, and waits for it.
    @discardableResult public func callAsyncJavaScript(_ js: String, arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil, contentWorld: WKContentWorld) async throws -> Any? {
        let given = (try? JSONSerialization.data(withJSONObject: arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let r = await Windows.ask("web.wait", ["id": id, "js": "(async function({\(arguments.keys.sorted().joined(separator: ","))}){\n\(js)\n})(\(given))"]) as? Windows.Values ?? [:]
        if let e = r.text("error") { throw NSError(domain: "WKErrorDomain", code: 4, userInfo: [NSLocalizedDescriptionKey: e]) }
        return r["value"]
    }

    public func observe<V>(_ path: KeyPath<WKWebView, V>, options: NSKeyValueObservingOptions = [], changeHandler: @escaping (WKWebView, _Change<V>) -> Void) -> _Watch {
        watchers[path, default: []].append { [weak self] in if let self { changeHandler(self, .init(newValue: self[keyPath: path], oldValue: nil)) } }
        #if canImport(Darwin)
        return Nothing().observe(\.x) { _, _ in }
        #else
        return NSKeyValueObservation()
        #endif
    }
    private func changed(_ p: AnyKeyPath) { watchers[p]?.forEach { $0() } }

    private func heard(_ what: String, _ v: Windows.Values) {
        let nav = navigationDelegate
        switch what {
        case "go":
            guard let u = v.text("url").flatMap(URL.init(string:)) else { return }
            var may = true
            nav?.webView(self, decidePolicyFor: WKNavigationAction(u, main: v.yes("main"), clicked: v.yes("clicked"))) { may = $0 == .allow }
            // Asked while the engine waits, so the answer has to be given before this returns.
            if !may { Windows.call("web.refuse", ["id": id]) }
        case "start": going = WKNavigation(); isLoading = true; estimatedProgress = 0.1; nav?.webView(self, didStartProvisionalNavigation: going)
        case "commit": estimatedProgress = 0.6; nav?.webView(self, didCommit: going)
        case "ready": estimatedProgress = 0.8
        case "finish": isLoading = false; estimatedProgress = 1; nav?.webView(self, didFinish: going); going = nil
        case "fail":
            isLoading = false; estimatedProgress = 1
            var info: [String: Any] = [NSLocalizedDescriptionKey: v.text("words") ?? "The page didn’t load."]
            if let u = v.text("url").flatMap(URL.init(string:)) { info[NSURLErrorFailingURLErrorKey] = u }
            let e = NSError(domain: NSURLErrorDomain, code: v.whole("code") ?? -1, userInfo: info)
            if v.yes("shown") { nav?.webView(self, didFail: going, withError: e) } else { nav?.webView(self, didFailProvisionalNavigation: going, withError: e) }
            going = nil
        case "crash": isLoading = false; going = nil; nav?.webViewWebContentProcessDidTerminate(self)
        case "message": if let b = v["body"] { configuration.userContentController.handler?.userContentController(configuration.userContentController, didReceive: WKScriptMessage(b)) }
        case "url": url = v.text("url").flatMap(URL.init(string:))
        case "title": title = v.text("title")
        case "history": (canGoBack, canGoForward) = (v.yes("back"), v.yes("ahead"))
        case "popup": if let u = v.text("url").flatMap(URL.init(string:)) { _ = uiDelegate?.webView(self, createWebViewWith: configuration, for: WKNavigationAction(u, main: true, clicked: true), windowFeatures: WKWindowFeatures()) }
        case "devices": cameraCaptureState = v.yes("camera") ? .active : .none; microphoneCaptureState = v.yes("microphone") ? .active : .none
        case "saving":
            guard let key = v.whole("key"), let u = v.text("url").flatMap(URL.init(string:)) else { return }
            let d = WKDownload(); saving[key] = d
            nav?.webView(self, navigationAction: WKNavigationAction(u, main: true, clicked: true), didBecome: d)
            d.delegate?.download(d, decideDestinationUsing: _response, suggestedFilename: v.text("name") ?? "Download") { f in Windows.call("web.saveTo", ["key": key, "path": f?.path ?? ""]) }
        case "saved": if let d = v.whole("key").flatMap({ saving.removeValue(forKey: $0) }) { d.delegate?.downloadDidFinish(d) }
        case "unsaved": if let d = v.whole("key").flatMap({ saving.removeValue(forKey: $0) }) { d.delegate?.download(d, didFailWithError: NSError(domain: NSURLErrorDomain, code: v.yes("stopped") ? NSURLErrorCancelled : -1), resumeData: nil) }
        case "menu":
            let m = NSMenu(), e = NSEvent(.rightMouseDown)
            e.window = window
            willOpenMenu(m, with: e)
            let own = m.items.filter { !$0.isSeparatorItem }
            Windows.call("web.menu", ["id": id, "items": own.map(\.title)]); lines = own
        case "chosen": if let i = v.whole("item"), lines.indices.contains(i) { lines[i]._choose() }; lines = []
        default: break
        }
    }
    private var lines: [NSMenuItem] = []
    open func willOpenMenu(_ m: NSMenu, with e: NSEvent) {}

    // MARK: On screen, and under the hand

    open override var isFlipped: Bool { true }
    open override func portDraw(_ pen: Pen) { pen.page(id, bounds.size) }
    open override var acceptsFirstResponder: Bool { true }
    open override func becomeFirstResponder() -> Bool { tell("focus"); return true }
    open override func resignFirstResponder() -> Bool { tell("blur"); return true }
    private func hand(_ what: String, _ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        tell(what, ["x": Double(p.x), "y": Double(p.y), "shift": e.modifierFlags.contains(.shift), "command": e.modifierFlags.contains(.command), "clicks": e.clickCount, "dx": Double(e.scrollingDeltaX), "dy": Double(e.scrollingDeltaY)])
    }
    open override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); hand("down", e) }
    open override func mouseDragged(with e: NSEvent) { hand("move", e) }
    open override func mouseUp(with e: NSEvent) { hand("up", e) }
    open override func mouseMoved(with e: NSEvent) { hand("move", e) }
    open override func mouseExited(with e: NSEvent) { tell("leave") }
    open override func rightMouseDown(with e: NSEvent) { hand("right", e) }
    open override func scrollWheel(with e: NSEvent) { hand("wheel", e) }
    #if canImport(Darwin)
    open override func setValue(_ value: Any?, forKey key: String) {}
    #else
    open func setValue(_ value: Any?, forKey key: String) {}
    #endif
}

/// A file as it looks: what the engine can show it does, and anything else is its picture and name.
public final class QLPreviewView: NSView {
    public enum Style: Sendable { case normal, compact }
    public var shouldCloseWithWindow = true, autostarts = false
    private var page: WKWebView?
    public init!(frame: NSRect, style: Style) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { nil }
    public var previewItem: Any? { didSet { show((previewItem as? URL) ?? (previewItem as? NSURL).map { $0 as URL }) } }
    private static let shown: Set<String> = ["pdf", "png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "bmp", "ico", "mp4", "m4v", "mov", "webm", "mp3", "m4a", "wav", "flac", "ogg", "txt", "md", "csv", "json", "xml", "log", "html", "htm", "swift", "py", "js", "ts", "css", "c", "h", "cpp", "rs", "go", "java", "sh", "yml", "yaml", "toml", "ini"]
    private func show(_ f: URL?) {
        page?.removeFromSuperview(); page = nil
        guard let f else { return }
        let kind = f.pathExtension.lowercased(), v = WKWebView(frame: bounds, configuration: WKWebViewConfiguration())
        v.autoresizingMask = [.width, .height]
        addSubview(v); page = v
        let name = f.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "", src = "https://nook.files/\(name)"
        let label = f.lastPathComponent.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        func wrap(_ body: String) -> String { "<!doctype html><meta charset=utf-8><style>html,body{margin:0;height:100%;background:#1e1e1e;color:#fff;font:500 14px 'Segoe UI Variable','Segoe UI',system-ui}body{display:grid;place-items:center}img,video{max-width:100%;max-height:100vh}p{opacity:.8}</style>\(body)" }
        if ["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "bmp", "ico"].contains(kind) { v._load(html: wrap("<img src=\"\(src)\" alt=\"\">"), folder: f.deletingLastPathComponent()) }
        else if ["mp4", "m4v", "mov", "webm"].contains(kind) { v._load(html: wrap("<video src=\"\(src)\" controls></video>"), folder: f.deletingLastPathComponent()) }
        else if ["mp3", "m4a", "wav", "flac", "ogg"].contains(kind) { v._load(html: wrap("<div><p>\(label)</p><audio src=\"\(src)\" controls></audio></div>"), folder: f.deletingLastPathComponent()) }
        // Never run what is inside a page or a script: it is shown as words.
        else if kind == "pdf" { v.loadFileURL(f, allowingReadAccessTo: f) }
        else if Self.shown.contains(kind), let d = try? Data(contentsOf: f, options: .mappedIfSafe).prefix(400_000) {
            let words = String(decoding: d, as: UTF8.self).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            v._load(html: wrap("<pre style=\"margin:0;padding:16px;width:100%;height:100%;box-sizing:border-box;overflow:auto;white-space:pre-wrap;font:13px/1.45 'Cascadia Mono',Consolas,monospace\">\(words)</pre>"), folder: nil)
        } else {
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
            v._load(html: wrap("<div style=text-align:center><p style=\"font-weight:600;opacity:1\">\(label)</p><p>\(size)</p></div>"), folder: nil)
        }
    }
}
nonisolated(unsafe) private let _response = URLResponse(url: URL(string: "about:blank")!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
