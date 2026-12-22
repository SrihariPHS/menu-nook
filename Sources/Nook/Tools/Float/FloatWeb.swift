import AppKit
import NookCore
#if !PORT
import WebKit
#endif

/// The web side of a floating window: one WKWebView, Nook's scripts, and what they report.
///
/// Every window shares the default website data store, so you sign in to X once. Battery: ads and
/// trackers are blocked by a compiled content rule list (fewer requests, less script), autoplay
/// can be held until you click (Settings), media pauses while a window is hidden, and WebKit
/// throttles pages you can't see. A closed window's view is torn down at once.
final class FloatWeb: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    let view: PageView
    private let video: Bool
    /// Subtitle text from the page (YouTube's captions or a <video>'s text tracks).
    var onCue: ((String) -> Void)?
    var onError: ((String?) -> Void)?
    var onVideoReady: ((Bool) -> Void)?
    private var pendingNavigation: WKNavigation?
    private var failedURL: URL?
    private var watching = false
    private var changesOnly = false
    private var mediaSuspended = false
    private(set) var hasDocument = false
    var onScrollStop: (() -> Void)?
    var onXSignIn: (() -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    /// Play state, sent only while Nook's controls are showing (`watch(true)`).
    var onState: ((VideoStatus) -> Void)?

    #if !PORT
    @objc(_webCryptoMasterKeyForWebView:completionHandler:)
    func webCryptoMasterKey(for view: WKWebView, completionHandler: @escaping (Data?) -> Void) { completionHandler(WebKey.data) }
    #endif

    static let iPhoneAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/19.0 Mobile/15E148 Safari/604.1"

    #if PORT
    /// Edge's own name, which every site takes.
    static let macAgent: String? = nil
    #else
    /// WhatsApp and others turn away a browser that doesn't say it is Safari.
    static let macAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    #endif

    init(video: Bool, mobile: Bool, nookSubtitles: Bool) {
        self.video = video
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = video || !Pref.bool(Pref.floatHoldAutoplay) ? [] : .all
        config.preferences.isElementFullscreenEnabled = true
        let content = WKUserContentController()
        config.userContentController = content
        view = PageView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.customUserAgent = video ? nil : mobile ? Self.iPhoneAgent : Self.macAgent
        view.underPageBackgroundColor = .black
        // Weak: the controller would otherwise keep this object (and its view) alive forever.
        content.add(WeakHandler(self), name: "nook")
        if video {
            content.addUserScript(WKUserScript(source: FloatScripts.isolate, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            content.addUserScript(WKUserScript(source: FloatScripts.captions(hideSite: nookSubtitles), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if Pref.bool(Pref.floatBlockAds) { Self.withRules { content.add($0) } }
    }

    /// Signs out of every site.
    static func forgetEverything(_ done: @escaping @MainActor () -> Void) {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { done() }
    }

    func load(_ url: URL) {
        if url.isFileURL { view.loadFileURL(url, allowingReadAccessTo: url) } else { view.load(URLRequest(url: url)) }
    }

    func retry(_ fallback: URL) {
        if let failedURL {
            load(failedURL)
        } else if view.reload() == nil {
            load(fallback)
        }
    }

    func tearDown() {
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "nook")
        view.stopLoading()
        view.pauseAllMediaPlayback()
    }

    func setMobile(_ on: Bool) {
        view.customUserAgent = video ? nil : on ? Self.iPhoneAgent : Self.macAgent
        view.reload()
    }

    func pauseMedia() { view.pauseAllMediaPlayback() }

    /// Block late loads and playback in child frames while the page is put away.
    func suspendMedia(_ suspend: Bool) {
        guard suspend != mediaSuspended else { return }
        mediaSuspended = suspend
        if suspend { pauseMedia() }
        view.setAllMediaPlaybackSuspended(suspend)
    }

    /// Runs `body` with `v` as the floating video (if the page has one yet).
    private func video(_ body: String) {
        view.evaluateJavaScript("(function(){var v=window.__nookVid?window.__nookVid():document.querySelector('video');if(!v)return;\(body)})()")
    }

    func playPause() { view.evaluateJavaScript("window.__nookTogglePlay?.()") }
    func skip(_ seconds: Double) { video("v.currentTime=Math.max(0,v.currentTime+(\(seconds)))") }
    func seek(to seconds: Double) { video("v.currentTime=\(seconds)") }
    func setRate(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        view.evaluateJavaScript("window.__nookSetRate?.(\(rate))")
    }
    func toggleMute() { video("v.muted=!v.muted") }
    /// Nook's controls are showing: send the play state as it changes (and stop when they hide).
    func watch(_ on: Bool, changesOnly: Bool = false) {
        watching = on
        self.changesOnly = changesOnly
        if video { view.evaluateJavaScript("window.__nookWatch&&window.__nookWatch(\(on),\(changesOnly))") }
    }
    /// Hides the site's own captions (Nook draws them) or shows them again.
    func hideSiteCaptions(_ hide: Bool) { view.evaluateJavaScript("window.__nookCapHide&&window.__nookCapHide(\(hide))") }

    /// Pick the scrollable ancestor under the middle of the viewport. Many feeds keep
    /// the document stationary and scroll a nested column instead.
    func autoScroll(_ speed: Double) {
        guard !video, speed.isFinite else { return }
        view.evaluateJavaScript(FloatScripts.scroll(speed))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        pendingNavigation = navigation
        failedURL = nil
        onScrollStop?()
    }

    // MARK: Delegates

    func refreshFilter() {
        guard !video, let url = view.url, FeedSite.match(url) == .x else { return }
        let source = XFilter.script(enabled: Pref.bool("feeds.filter"), words: Pref.string("feeds.exclusions"),
                                    reposts: Pref.bool("feeds.reposts"))
        view.evaluateJavaScript(source, in: nil, in: .defaultClient) { _ in }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        pendingNavigation = nil
        hasDocument = true
        if video { onVideoReady?(false) }
        onError?(nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !video { onError?(nil) }
        refreshFilter()
        if watching { watch(true, changesOnly: changesOnly) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard navigation === pendingNavigation else { return }
        pendingNavigation = nil
        let e = error as NSError
        // A failed app handoff leaves the previous document (and any typed fields) intact.
        if hasDocument, e.domain == NSURLErrorDomain, e.code == NSURLErrorUnsupportedURL { return }
        if !interrupted(e), let url = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") {
            failedURL = url
        }
        reportFailure(e)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportFailure(error as NSError)
    }

    private func reportFailure(_ error: NSError) {
        guard !interrupted(error) else { return }
        guard error.domain == NSURLErrorDomain else { onError?(error.localizedDescription); return }
        switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            onError?("Check your internet connection and try again.")
        case NSURLErrorTimedOut:
            onError?("The site took too long to respond. Try again in a moment.")
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
            onError?("Check the web address or try again later.")
        case NSURLErrorUnsupportedURL, NSURLErrorBadURL:
            onError?("This link can’t open here. Try a web address instead.")
        default:
            onError?(error.localizedDescription)
        }
    }

    private func interrupted(_ error: NSError) -> Bool {
        (error.domain == WKError.errorDomain && error.code == 102) || // Frame interrupted by navigation policy
            (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pendingNavigation = nil
        hasDocument = false
        if video { onVideoReady?(false) }
        onError?("The page stopped responding.")
    }

    // A provider popup can't replace its opener. Keep X loaded and let the
    // user choose direct sign-in or their normal browser. Leave subframes alone.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        if action.targetFrame?.isMainFrame != false, let target = action.request.url {
            if XSignIn.intercept(target, from: webView.url) {
                decisionHandler(.cancel)
                onXSignIn?()
                return
            }
            // Mobile feeds may try to open their native app during sign-in.
            // Keep the web flow in place without launching an external handler.
            if let scheme = target.scheme, !WKWebView.handlesURLScheme(scheme) {
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let kept = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        decisionHandler(kept || !response.canShowMIMEType ? .download : .allow)
    }

    // MARK: Files in and out

    /// "Attach" on a site. Files can also be dragged onto the page, from the tray too.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = parameters.allowsMultipleSelection
        picker.canChooseDirectories = parameters.allowsDirectories
        picker.canChooseFiles = true
        picker.message = "Choose what to add to \(webView.url?.host()?.replacingOccurrences(of: "www.", with: "") ?? "this page")"
        // Over the floating window, not behind it.
        picker.level = NSWindow.Level(rawValue: (webView.window?.level.rawValue ?? 0) + 1)
        NSApp.activate()
        picker.begin { completionHandler($0 == .OK ? picker.urls : nil) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    /// A download outlives its window, so where each one goes is kept apart from it.
    private static var landing: [ObjectIdentifier: URL] = [:]
    static var downloads = URL.downloadsDirectory
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        let folder = Self.downloads, name = suggestedFilename.replacingOccurrences(of: "/", with: "-") as NSString
        var file = folder.appending(path: name as String), n = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appending(path: name.deletingPathExtension + " \(n)" + (name.pathExtension.isEmpty ? "" : "." + name.pathExtension))
            n += 1
        }
        Self.landing[ObjectIdentifier(download)] = file
        completionHandler(file)
    }
    func downloadDidFinish(_ download: WKDownload) {
        guard let file = Self.landing.removeValue(forKey: ObjectIdentifier(download)) else { return }
        AppModel.shared.notch.tell("“\(file.lastPathComponent)” is in Downloads", symbol: "arrow.down.circle.fill")
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        Self.landing[ObjectIdentifier(download)] = nil
        if !interrupted(error as NSError) { AppModel.shared.notch.tell("The download didn’t finish", symbol: "exclamationmark.triangle.fill") }
    }

    // MARK: What a page asks

    /// Each time, for this page only: macOS asks on top of it the first time.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        ask(webView, message, ["OK"]) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        ask(webView, message, ["OK", "Cancel"]) { completionHandler($0) }
    }
    private func ask(_ webView: WKWebView, _ message: String, _ buttons: [String], _ done: @escaping @MainActor (Bool) -> Void) {
        guard let window = webView.window, window.isVisible else { return done(false) }
        let alert = NSAlert()
        alert.messageText = webView.url?.host()?.replacingOccurrences(of: "www.", with: "") ?? "This page"
        alert.informativeText = String(message.prefix(600))
        buttons.forEach { alert.addButton(withTitle: $0) }
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
    }

    /// Ordinary links can reuse the current page. Never navigate it to a blank popup.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let target = action.request.url else { return nil }
        if XSignIn.intercept(target, from: webView.url) ||
            (target.scheme == "about" && webView.url.flatMap(FeedSite.match) == .x) {
            onXSignIn?()
        } else if target.scheme == "https" || target.scheme == "http" {
            webView.load(action.request)
        }
        return nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if !video {
            if type == "scrollStopped" { onScrollStop?() }
            return
        }
        guard pendingNavigation == nil, failedURL == nil else { return }
        switch type {
        case "cue": onCue?(String((body["text"] as? String ?? "").prefix(2048)))
        case "loading":
            onVideoReady?(false)
            onError?(nil)
        case "missing", "mediaError":
            onVideoReady?(false)
            onError?(type == "missing" ? "No playable video was found on this page." : "The video couldn’t play in Float.")
        case "ready":
            onVideoReady?(true)
            onError?(nil)
        case "state":
            guard watching else { return }
            let n = { (k: String) -> Double in
                guard let value = body[k] as? Double, value.isFinite else { return 0 }
                return value
            }
            onState?(VideoStatus(time: n("t"), duration: n("d") > 0 ? n("d") : nil, paused: body["paused"] as? Bool ?? true,
                                 rate: n("rate") > 0 ? n("rate") : 1, muted: body["muted"] as? Bool ?? false, ad: body["ad"] as? Bool ?? false))
        case "size":
            if let w = body["w"] as? Double, let h = body["h"] as? Double, w > 0, h > 0, w <= 32768, h <= 32768 { onVideoSize?(CGSize(width: w, height: h)) }
        default: break
        }
    }

    // MARK: Content blocking

    private static var rules: WKContentRuleList?
    private static var waiting: [(WKContentRuleList) -> Void] = []

    /// A short list of the ad and tracker hosts most pages load; compiled once per launch.
    private static func withRules(_ use: @escaping (WKContentRuleList) -> Void) {
        if let rules { return use(rules) }
        waiting.append(use)
        guard waiting.count == 1 else { return }
        let json = "[" + FloatScripts.blocked.map { h in
            let pattern = "^https?://([^/]+\\\\.)?" + NSRegularExpression.escapedPattern(for: h).replacingOccurrences(of: "\\", with: "\\\\")
            return #"{"trigger":{"url-filter":"\#(pattern)","load-type":["third-party"]},"action":{"type":"block"}}"#
        }.joined(separator: ",") + "]"
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "nook-float-v1", encodedContentRuleList: json) { list, _ in
            MainActor.assumeIsolated {
                guard let list else { waiting = []; return }
                rules = list
                waiting.forEach { $0(list) }
                waiting = []
            }
        }
    }
}

/// A page, with Nook's own lines at the end of its right-click menu.
final class PageView: WKWebView {
    var extras: (() -> [NSMenuItem])?
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let extras = extras?(), !extras.isEmpty else { return }
        menu.addItem(.separator())
        extras.forEach(menu.addItem)
    }
}

/// Breaks the retain cycle WKUserContentController makes with its message handlers.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}
