import AppKit
import NookCore
import WebKit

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

    @objc(_webCryptoMasterKeyForWebView:completionHandler:)
    func webCryptoMasterKey(for view: WKWebView, completionHandler: @escaping (Data?) -> Void) { completionHandler(WebKey.data) }

    static let iPhoneAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/19.0 Mobile/15E148 Safari/604.1"

    /// WhatsApp and others turn away a browser that doesn't say it is Safari.
    static let macAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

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
            content.addUserScript(WKUserScript(source: Self.isolateScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            content.addUserScript(WKUserScript(source: Self.captionScript(hideSite: nookSubtitles), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if Pref.bool(Pref.floatBlockAds) { Self.withRules { content.add($0) } }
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
        view.evaluateJavaScript("""
        (function(speed) {
          window.__nookStop?.(false);
          if (speed <= 0) return;
          const root = document.scrollingElement || document.documentElement;
          let node = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
          while (node && node !== root) {
            if (/auto|scroll|overlay/.test(getComputedStyle(node).overflowY)
                && node.scrollHeight > node.clientHeight + 2) break;
            node = node.parentElement;
          }
          const target = node || root;
          let last = performance.now(), carry = 0, timer, stalled = 0;
          const events = ['wheel','touchstart','pointerdown','keydown','pagehide','visibilitychange'];
          function stop(notify = true) {
            clearTimeout(timer);
            events.forEach(e => window.removeEventListener(e, stop, true));
            delete window.__nookStop;
            if (notify) window.webkit.messageHandlers.nook.postMessage({type:'scrollStopped'});
          }
          window.__nookStop = stop;
          events.forEach(e => window.addEventListener(e, stop, {capture:true,passive:true}));
          function step() {
            if (document.hidden || !target.isConnected) return stop();
            const now = performance.now();
            carry += Math.min(now - last, 120) * speed / 1000;
            last = now;
            const before = target.scrollTop, delta = Math.floor(carry);
            if (delta) {
              carry -= delta;
              target.scrollTop = before + delta;
              stalled = target.scrollTop === before ? stalled + 1 : 0;
              if (stalled > 12) return stop();
            }
            timer = setTimeout(step, stalled ? 180 : Math.max(33, 1000 / speed));
          }
          step();
        })(\(speed))
        """)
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

    // MARK: Scripts

    /// Shows only the video: the page's player (YouTube's, with its controls) or its largest
    /// <video>, filling the window; everything else is hidden. Re-applied when a single-page site
    /// (YouTube) moves to another video.
    static let isolateScript = """
    (function(){
      if (window.__nookIso) return; window.__nookIso = true;
      var css = document.createElement('style');
      css.textContent = 'html.nook-video,html.nook-video body{overflow:hidden!important;background:#000!important}'
        + 'html.nook-video *{visibility:hidden!important}'
        + 'html.nook-video .nook-target,html.nook-video .nook-target *{visibility:visible!important}'
        + 'html.nook-video .nook-target{position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;margin:0!important;z-index:2147483647!important;background:#000!important;transform:none!important}'
        + 'html.nook-video .nook-target video{position:fixed!important;width:100vw!important;height:100vh!important;left:0!important;top:0!important;object-fit:contain!important}'
        + 'html.nook-video .nook-target .html5-video-container{width:100%!important;height:100%!important}'
        + 'html.nook-video .nook-up{transform:none!important;filter:none!important;contain:none!important;will-change:auto!important;perspective:none!important}'
        // The site's own controls and overlays: Nook draws its own.
        + 'html.nook-video .nook-target :is(.ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-large-play-button,.ytp-pause-overlay,.ytp-watermark,.ytp-ce-element,.ytp-cards-teaser,.ytp-cards-button,.ytp-paid-content-overlay,.branding-img-container,.ytp-suggested-action,.ytp-autonav-endscreen-countdown-overlay,.html5-endscreen,.ytp-show-cards-title,.ytp-overflow-button,.ytp-tooltip,.ytp-bezel,.ytp-bezel-text-wrapper,.ytp-doubletap-ui-legacy,.ytp-contextmenu){display:none!important}'
        + 'html.nook-video video::-webkit-media-controls{display:none!important}';
      document.documentElement.appendChild(css);
      function vid(){ var t=document.querySelector('.nook-target'); if(!t) return document.querySelector('video'); return t.tagName==='VIDEO'?t:t.querySelector('video') }
      window.__nookVid = vid;
      var evs=['timeupdate','play','pause','ratechange','volumechange','durationchange','seeked','loadedmetadata'], watched=null, wantsState=false;
      function send(type){ window.webkit.messageHandlers.nook.postMessage({type:type}) }
      function isAd(){ return !!document.querySelector('.nook-target.ad-showing') }
      function post(){ var v=vid(); if(!v) return;
        window.webkit.messageHandlers.nook.postMessage({type:'state',t:v.currentTime||0,d:isFinite(v.duration)?v.duration:-1,paused:v.paused,rate:v.playbackRate,muted:v.muted,ad:isAd()}) }
      var requestedRate=null;
      function applyRate(v,rate){
        try { v.playbackRate=rate; v.defaultPlaybackRate=v.playbackRate } catch(e) {}
        return v.playbackRate===rate;
      }
      window.__nookSetRate=function(rate){
        var v=vid();
        if(v && !isAd() && applyRate(v,rate)) requestedRate=rate;
        if(watched) post();
      };
      var changesOnly=false;
      window.__nookWatch=function(on,compact){
        var v=on?vid():null;
        if(watched===v && wantsState===on && changesOnly===!!compact) return;
        wantsState=on; changesOnly=!!compact;
        if(watched){ evs.forEach(function(e){watched.removeEventListener(e,post)}); watched=null }
        if(v){ watched=v; (changesOnly?['play','pause']:evs).forEach(function(e){v.addEventListener(e,post)}); post() }
      };
      // YouTube ads: press Skip as soon as it appears (a one-second check runs only during an ad).
      var adTimer=null, adObserver=null, adPlayer=null;
      function watchAds(t){
        var p=t.matches('.html5-video-player')?t:null;
        if(p===adPlayer) return;
        if(adObserver) adObserver.disconnect();
        clearInterval(adTimer); adTimer=null; adPlayer=p;
        if(!p) return;
        var wasAd=false;
        function changed(){
          var ad=p.classList.contains('ad-showing');
          if(ad===wasAd) return;
          wasAd=ad;
          if(ad){
            adTimer=setInterval(function(){
              if(!p.isConnected){ clearInterval(adTimer); adTimer=null; return }
              var b=p.querySelector('.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-ad-skip-button-modern');
              if(b) b.click();
            },1000);
          }else{
            clearInterval(adTimer); adTimer=null;
            var v=vid(); if(v && requestedRate!==null) applyRate(v,requestedRate);
          }
          if(watched) post();
        }
        adObserver=new MutationObserver(changed);
        adObserver.observe(p,{attributes:true,attributeFilter:['class']});
        changed();
      }
      function pick(){
        var p = document.querySelector('.html5-video-player');
        if (p && p.querySelector('video')) return p;
        var best=null, area=0;
        document.querySelectorAll('video').forEach(function(v){var r=v.getBoundingClientRect();var a=r.width*r.height;if(a>area){area=a;best=v}});
        return best;
      }
      var target=null, activeVideo=null, readyVideo=null, retry=null, deadline=0;
      function ready(v){
        if(v!==vid() || v===readyVideo) return;
        readyVideo=v;
        clearTimeout(retry);
        if(requestedRate!==null && !isAd()) applyRate(v,requestedRate);
        send('ready');
        if(watched) post();
      }
      function awaitVideo(v){
        clearTimeout(retry);
        if(v.error){ readyVideo=null; send('mediaError'); return }
        if(v.readyState>=2){ ready(v); return }
        retry=setTimeout(function(){
          if(v!==vid()){ findPlayer(); return }
          if(v.readyState>=2) ready(v);
          else send('mediaError');
        },Math.max(0,deadline-performance.now()));
      }
      function play(v,explicit){
        var p=v.play();
        if(p&&p.catch) p.catch(function(e){
          if(!explicit || v!==vid() || !v.paused || e.name==='AbortError') return;
          clearTimeout(retry); readyVideo=null;
          send('mediaError');
        });
      }
      window.__nookTogglePlay=function(){
        var v=vid(); if(!v) return;
        if(v.paused) play(v,true); else v.pause();
      };
      function apply(){
        var t=pick(); if(!t) return null;
        if(t!==target){
          if(target){
            target.classList.remove('nook-target');
            document.querySelectorAll('.nook-up').forEach(function(e){e.classList.remove('nook-up')});
          }
          target=t;
          t.classList.add('nook-target');
          for(var a=t.parentElement; a; a=a.parentElement) a.classList.add('nook-up');
          document.documentElement.classList.add('nook-video');
          window.dispatchEvent(new Event('resize'));
          watchAds(t);
        }
        var v=vid();
        if(!v || v===activeVideo) return v;
        activeVideo=v; readyVideo=null;
        send('loading');
        v.controls=false;
        if(wantsState) window.__nookWatch(true,changesOnly);
        reportSize(v);
        if(v.paused && !v.error) play(v,false);
        return v;
      }
      function reportSize(v){
        if(v.videoWidth) window.webkit.messageHandlers.nook.postMessage({type:'size',w:v.videoWidth,h:v.videoHeight});
      }
      // Search only until there is a player. Then use media events and a single deadline.
      function findPlayer(){
        clearTimeout(retry);
        var v=apply();
        if(v){ awaitVideo(v); return }
        if(performance.now()>=deadline){
          send('missing');
          return;
        }
        retry=setTimeout(findPlayer,250);
      }
      function discover(){
        deadline=performance.now()+10000;
        findPlayer();
      }
      function mediaArrived(e){
        var v=e.target;
        if(v.tagName!=='VIDEO') return;
        if(v!==activeVideo || v!==vid()){
          if(vid()===activeVideo && activeVideo && !activeVideo.error && v!==vid()) return;
          if(apply()!==v) return;
          deadline=performance.now()+10000;
          awaitVideo(v);
        }
        if(e.type==='loadstart'){
          readyVideo=null;
          deadline=performance.now()+10000;
          send('loading');
          awaitVideo(v);
        }else if(e.type==='error'){
          clearTimeout(retry); readyVideo=null;
          send('mediaError');
        }else{
          if(e.type==='loadedmetadata') reportSize(v);
          if(v.readyState>=2) ready(v);
        }
      }
      ['loadstart','loadedmetadata','loadeddata','canplay','playing','error'].forEach(function(e){
        document.addEventListener(e,mediaArrived,true);
      });
      window.addEventListener('yt-navigate-finish',function(){
        clearTimeout(retry);
        retry=setTimeout(discover,300);
      });
      discover();
    })();
    """

    /// Sends the captions showing on the page to Nook, so it can draw them where you like.
    /// YouTube: watches only its caption box (not the whole page). Other sites: a <video>'s text
    /// tracks, set to "hidden" so they fire events without being drawn.
    static func captionScript(hideSite: Bool) -> String {
        """
        (function(){
          if (window.__nookCap) return; window.__nookCap = true;
          var hide = \(hideSite ? "true" : "false");
          var last = null;
          function send(t){ t = (t||'').trim(); if (t===last) return; last=t; window.webkit.messageHandlers.nook.postMessage({type:'cue',text:t}) }
          var s=document.createElement('style'); s.textContent='.ytp-caption-window-container,.caption-window,video::cue{opacity:0!important}'; document.documentElement.appendChild(s); s.disabled=!hide;
          var hooked=[];
          window.__nookCapHide=function(h){ hide=h; s.disabled=!h; hooked.forEach(function(tr){ if(tr.mode!=='disabled') tr.mode=h?'hidden':'showing' }) };
          function ytText(box){
            var lines = box.querySelectorAll('.caption-visual-line');
            if (lines.length) return Array.prototype.map.call(lines,function(l){return l.textContent}).join('\\n');
            return Array.prototype.map.call(box.querySelectorAll('.ytp-caption-segment'),function(s){return s.textContent}).join(' ');
          }
          function watchYT(){
            var player = document.querySelector('.html5-video-player'); if (!player) return false;
            try { if (player.isSubtitlesOn && !player.isSubtitlesOn() && player.toggleSubtitlesOn) player.toggleSubtitlesOn() } catch(e) {}
            var box = player.querySelector('.ytp-caption-window-container');
            if (!box) { new MutationObserver(function(m,o){ var b=player.querySelector('.ytp-caption-window-container'); if(b){o.disconnect(); observe(b)} }).observe(player,{childList:true}); return true }
            observe(box); return true;
          }
          function observe(box){ send(ytText(box)); new MutationObserver(function(){ send(ytText(box)) }).observe(box,{childList:true,subtree:true,characterData:true}) }
          function watchTracks(){
            var v = document.querySelector('video'); if (!v) return false;
            // One track: the one showing, else the first subtitles or captions track.
            function ok(tr){ return tr.kind==='subtitles'||tr.kind==='captions' }
            function hook(tr){ if (hooked.length||!ok(tr)) return; hooked.push(tr); tr.mode = hide ? 'hidden' : 'showing';
              tr.addEventListener('cuechange',function(){ var c=tr.activeCues||[]; send(Array.prototype.map.call(c,function(x){return x.text}).join('\\n').replace(/<[^>]+>/g,'')) }) }
            var all = Array.prototype.filter.call(v.textTracks, ok);
            var pick = all.filter(function(t){return t.mode==='showing'})[0] || all[0];
            if (pick) hook(pick);
            v.textTracks.addEventListener && v.textTracks.addEventListener('addtrack', function(e){ hook(e.track) });
            return true;
          }
          var tries=0;
          (function wait(){ if (watchYT() || watchTracks() || ++tries > 40) return; setTimeout(wait, 300) })();
        })();
        """
    }

    // MARK: Content blocking

    private static var rules: WKContentRuleList?
    private static var waiting: [(WKContentRuleList) -> Void] = []

    /// A short list of the ad and tracker hosts most pages load; compiled once per launch.
    private static func withRules(_ use: @escaping (WKContentRuleList) -> Void) {
        if let rules { return use(rules) }
        waiting.append(use)
        guard waiting.count == 1 else { return }
        let hosts = ["doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com", "googletagmanager.com",
                     "adservice.google.com", "amazon-adsystem.com", "adnxs.com", "criteo.com", "taboola.com", "outbrain.com",
                     "scorecardresearch.com", "quantserve.com", "facebook.net", "ads-twitter.com", "analytics.twitter.com",
                     "static.ads-twitter.com", "hotjar.com", "moatads.com", "rubiconproject.com", "pubmatic.com", "openx.net",
                     "casalemedia.com", "adsrvr.org", "bing.com/bat", "chartbeat.com", "mixpanel.com", "segment.io", "branch.io"]
        let json = "[" + hosts.map { h in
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
