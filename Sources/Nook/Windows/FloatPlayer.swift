import AppKit
import NookCore

/// A video file or a direct stream, on its own in a page Windows' media engine plays. Subtitles are read into cues, and a
/// line is sent only when it changes.
final class FloatPlayer: NSObject, WKScriptMessageHandler {
    let view: WKWebView
    var player: FloatPlayer { self }
    var onCue: ((String) -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    /// Play state, sent only while Nook's controls are showing (`watch(true)`).
    var onState: ((VideoStatus) -> Void)?
    var onError: ((String?) -> Void)?
    private var source = FloatSubSource.nook, cues: [Cue] = [], loading: Task<Void, Never>?
    private(set) var watchingPlayback = false, watchingTime = false

    init(url: URL) {
        let config = WKWebViewConfiguration()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(Ears(self), name: "nook")
        let name = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let src = (url.isFileURL ? "https://nook.files/\(name)" : url.absoluteString).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        view._load(html: Self.page.replacingOccurrences(of: "SOURCE", with: src), folder: url.isFileURL ? url.deletingLastPathComponent() : nil)
    }

    private static let page = """
    <!doctype html><meta charset=utf-8><style>html,body{margin:0;height:100%;background:#000;overflow:hidden}video{width:100vw;height:100vh;object-fit:contain;display:block}</style>
    <video id=v src="SOURCE" autoplay playsinline></video><script>
    const v = document.getElementById('v'), tell = m => window.webkit.messageHandlers.nook.postMessage(m);
    let on = false, times = false, times_ = [], cue = null, last = 0;
    const state = () => { if (on) tell({ type: 'state', t: v.currentTime || 0, d: isFinite(v.duration) ? v.duration : -1, paused: v.paused, rate: v.defaultPlaybackRate, muted: v.muted }) };
    v.addEventListener('loadedmetadata', () => { tell({ type: 'size', w: v.videoWidth, h: v.videoHeight }); builtin(); state() });
    v.addEventListener('resize', () => tell({ type: 'size', w: v.videoWidth, h: v.videoHeight }));
    v.addEventListener('error', () => tell({ type: 'error', code: v.error ? v.error.code : 0 }));
    v.addEventListener('playing', () => { tell({ type: 'fine' }); line() });
    ['play', 'pause', 'ratechange', 'volumechange', 'durationchange', 'seeked', 'ended'].forEach(e => v.addEventListener(e, () => { state(); if (e !== 'play') line() }));
    v.addEventListener('timeupdate', () => { const n = performance.now(); if (times && n - last > 240) { last = n; state() } });
    // Subtitles from a file: one timer, for the moment the next line comes or goes.
    let timer = 0;
    function line() {
      clearTimeout(timer);
      const t = v.currentTime + 0.01; let i = times_.findIndex(x => x > t); if (i < 0) i = times_.length;
      if (cue !== i) { cue = i; tell({ type: 'at', t }) }
      if (!v.paused && i < times_.length) timer = setTimeout(line, Math.max(10, (times_[i] - v.currentTime) * 1000 / v.playbackRate));
    }
    function boundaries(b) { times_ = b; cue = null; line() }
    // Subtitles inside the file.
    let site = false;
    function builtin() { for (const t of v.textTracks) { t.mode = site ? 'showing' : 'hidden'; t.oncuechange = () => tell({ type: 'cue', text: [...(t.activeCues || [])].map(c => c.text.replace(/<[^>]+>/g, '')).join('\\n') }) } }
    function toggle() { if (v.paused) { if (v.duration && v.currentTime >= v.duration - 0.1) v.currentTime = 0; v.play() } else v.pause() }
    </script>
    """

    func setSubtitleSource(_ s: FloatSubSource) { source = s; view.evaluateJavaScript("site=\(s == .site);builtin()"); if s != .nook { onCue?("") } else { view.evaluateJavaScript("cue=null;line()") } }
    func load(subtitles url: URL) {
        loading?.cancel()
        loading = Task { [weak self] in
            let parsed = await Task.detached {
                Subtitles.parse((try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) ?? "")
            }.value
            guard let self, !Task.isCancelled else { return }
            cues = parsed
            view.evaluateJavaScript("boundaries([\(Subtitles.boundaries(parsed).filter(\.isFinite).map { "\($0)" }.joined(separator: ","))])")
        }
    }

    func pause() { view.evaluateJavaScript("v.pause()") }
    func playPause() { view.evaluateJavaScript("toggle()") }
    func skip(_ seconds: Double) { view.evaluateJavaScript("v.currentTime=Math.max(0,v.currentTime+(\(seconds)))") }
    func seek(to seconds: Double) { if seconds.isFinite { view.evaluateJavaScript("v.currentTime=\(max(0, seconds))") } }
    func setRate(_ rate: Double) { if rate.isFinite, rate > 0 { view.evaluateJavaScript("v.defaultPlaybackRate=v.playbackRate=\(rate)") } }
    func toggleMute() { view.evaluateJavaScript("v.muted=!v.muted") }
    func watch(_ on: Bool, changesOnly: Bool = false) {
        guard watchingPlayback != on || watchingTime != (on && !changesOnly) else { return }
        (watchingPlayback, watchingTime) = (on, on && !changesOnly)
        view.evaluateJavaScript("on=\(on);times=\(watchingTime);state()")
    }
    func tearDown() { watch(false); pause(); loading?.cancel(); view.configuration.userContentController.removeAllScriptMessageHandlers(); view._load(html: "", folder: nil) }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any] else { return }
        switch m.text("type") {
        case "state": if watchingPlayback { let d = m.number("d") ?? -1; onState?(VideoStatus(time: m.number("t") ?? 0, duration: d > 0 ? d : nil, paused: m.yes("paused"), rate: m.number("rate") ?? 1, muted: m.yes("muted"))) }
        case "size": if let w = m.number("w"), let h = m.number("h"), w > 0, h > 0 { onVideoSize?(CGSize(width: w, height: h)) }
        case "at": if source == .nook, !cues.isEmpty { onCue?(Subtitles.text(at: m.number("t") ?? 0, in: cues)) }
        case "cue": if source == .nook, cues.isEmpty { onCue?(m.text("text") ?? "") }
        case "fine": onError?(nil)
        case "error": onError?(m.whole("code") == 4 ? "Windows can’t play this kind of video." : "This video could not finish playing.")
        default: break
        }
    }
    private final class Ears: NSObject, WKScriptMessageHandler {
        weak var to: FloatPlayer?
        init(_ to: FloatPlayer) { self.to = to }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { to?.userContentController(c, didReceive: message) }
    }
}
