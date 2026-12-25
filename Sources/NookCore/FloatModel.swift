import CoreGraphics
import Foundation

/// Floating windows: a web page (X, say) or a video, kept on top like picture in picture.
public struct FloatState: Codable, Equatable, Sendable {
    public var savedFrames: [String: CGRect]?
    public mutating func remember(_ site: FeedSite, frame: CGRect) {
        guard FloatLayout.validFrame(frame), frame.width >= 230, frame.height >= 138 else { return }
        if savedFrames == nil { savedFrames = [:] }
        savedFrames?[site.rawValue] = frame
    }

    public var windows: [FloatWindowState] = []
    public var bookmarks: [FloatBookmark] = FloatBookmark.defaults

    public init(windows: [FloatWindowState] = [], bookmarks: [FloatBookmark] = FloatBookmark.defaults) {
        self.windows = windows
        self.bookmarks = bookmarks
    }
}

public enum FloatKind: String, Codable, Sendable {
    /// A whole page you can scroll and click (X, a dashboard).
    case web
    /// Only the video on a page (YouTube), or a video file, with Nook's own subtitles.
    case video
}

public struct FloatWindowState: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var site: FeedSite?
    public var kind: FloatKind
    public var url: String
    public var title: String
    /// Screen frame (bottom-left origin, like AppKit).
    public var x: Double, y: Double, width: Double, height: Double
    /// Stays above other windows, on every Space and over full-screen apps.
    public var pinned: Bool
    public var opacity: Double
    /// Phone layout (narrow windows read better).
    public var mobile: Bool
    public var zoom: Double
    /// Hidden for now (the hotkey, or the folder's eye button); the page stays as it was.
    public var hidden: Bool
    /// Subtitle file for a video file.
    public var subtitles: String?

    public init(id: UUID = UUID(), kind: FloatKind, url: String, title: String = "", x: Double = 0, y: Double = 0,
                width: Double = 400, height: Double = 640, pinned: Bool = true, opacity: Double = 1, mobile: Bool = true,
                zoom: Double = 1, hidden: Bool = false, subtitles: String? = nil) {
        self.id = id
        self.kind = kind
        self.url = url
        self.title = title
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.pinned = pinned
        self.opacity = opacity
        self.mobile = mobile
        self.zoom = zoom
        self.hidden = hidden
        self.subtitles = subtitles
    }
}

public struct FloatBookmark: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var url: String

    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }

    public static let defaults = [
        FloatBookmark(title: "X", url: "https://x.com/home"),
        FloatBookmark(title: "Pinterest", url: "https://www.pinterest.com/"),
        FloatBookmark(title: "YouTube", url: "https://m.youtube.com"),
    ]
}

public enum FloatURL {
    /// What someone typed: a full URL, `x.com`, a file path, or words to search for.
    public static func normalize(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("/") || s.hasPrefix("~") { return URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
        if let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) { return u }
        if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s), u.host != nil { return u }
        var q = URLComponents(string: "https://duckduckgo.com/")!
        q.queryItems = [URLQueryItem(name: "q", value: s)]
        return q.url
    }

    /// Explicit submission from either Float field. Never turn a rejected URL into a search.
    public static func entry(_ raw: String) -> URL? {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        if query.hasPrefix("/") || query.hasPrefix("~/") { return normalize(query) }
        if let web = pastedLink(query) { return web }
        guard !query.contains("://"), !query.hasPrefix("~"),
              query.contains(where: \.isWhitespace) || (URL(string: query)?.scheme == nil && !query.contains("@")) else { return nil }
        var search = URLComponents(string: "https://m.youtube.com/results")!
        search.queryItems = [URLQueryItem(name: "search_query", value: query)]
        search.percentEncodedQuery = search.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return search.url
    }

    /// Only launch an unambiguous web link on paste. Never send arbitrary clipboard text to search.
    public static func pastedLink(_ raw: String) -> URL? {
        guard !severalWords(raw) else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 8192, !s.contains(where: { $0.isWhitespace }),
              !s.contains("\\") else { return nil }
        let explicit = s.lowercased().hasPrefix("https://") || s.lowercased().hasPrefix("http://")
        guard explicit || (!s.contains("://") && !s.hasPrefix("/")) else { return nil }
        guard let url = URL(string: explicit ? s : "https://" + s),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        if !explicit {
            // A selected filename is also syntactically a bare hostname. Never auto-open it.
            // Explicit http(s) URLs, including domains ending in .zip or .mov, remain valid.
            let fileSuffixes: Set<String> = ["txt", "pdf", "png", "jpeg", "jpg", "gif", "heic", "svg", "webp",
                "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "pages", "key", "numbers", "zip", "dmg",
                "mp4", "mov", "webm", "mp3", "wav", "srt", "vtt", "swift", "json", "html", "log"]
            if !s.contains("/"), let suffix = host.split(separator: ".").last,
               fileSuffixes.contains(suffix.lowercased()) { return nil }
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count > 1, let suffix = labels.last, suffix.count >= 2, suffix.allSatisfy({ $0.isLetter }),
                  labels.allSatisfy({ !$0.isEmpty && $0.first != "-" && $0.last != "-" &&
                      $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        }
        return url
    }

    /// A plain letter, a space, and a plain letter: never a link, and known at the first space however long the text is.
    private static func severalWords(_ raw: String) -> Bool {
        var raw = raw, begun = false
        return raw.withUTF8 { text in
            for (i, b) in text.enumerated() {
                if b == 32 || (9...13).contains(b) {
                    if begun, i + 1 < text.count, text[i + 1] > 32, text[i + 1] < 127 { return true }
                } else { begun = b > 32 && b < 127 }
            }
            return false
        }
    }

    private static func matches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// The video id in a YouTube link (`watch?v=`, `youtu.be/`, `shorts/`, `embed/`, `live/`).
    public static func youTubeID(_ url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        if matches(host, "youtu.be") { return url.pathComponents.dropFirst().first }
        guard matches(host, "youtube.com") || matches(host, "youtube-nocookie.com") else { return nil }
        if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        let parts = url.pathComponents
        if let i = parts.firstIndex(where: { ["shorts", "embed", "live", "v"].contains($0) }), i + 1 < parts.count { return parts[i + 1] }
        return nil
    }

    /// A file or stream AVPlayer plays directly (no web page needed).
    public static func isDirectMedia(_ url: URL) -> Bool {
        ["mp4", "m4v", "mov", "m3u8", "mp3", "m4a", "aac", "wav", "webm"].contains(url.pathExtension.lowercased())
    }

    /// Whether a link is better floated as a video than a page.
    public static func looksLikeVideo(_ url: URL) -> Bool {
        isDirectMedia(url) || youTubeID(url) != nil
            || ["vimeo.com", "twitch.tv", "dailymotion.com"].contains { matches(url.host?.lowercased() ?? "", $0) }
    }

    /// Keep the nearest vertical edge anchored when switching between landscape and portrait.
    public static func fittedFrame(_ frame: CGRect, in screen: CGRect, aspect: Double? = nil) -> CGRect {
        var width = min(frame.width, screen.width), height = min(frame.height, screen.height)
        if let aspect, aspect.isFinite, aspect > 0 {
            width = min(width, screen.height * aspect)
            height = width / aspect
        }
        let x = frame.midX > screen.midX ? frame.maxX - width : frame.minX
        let y = frame.midY > screen.midY ? frame.maxY - height : frame.minY
        return CGRect(x: max(screen.minX, min(screen.maxX - width, x)),
                      y: max(screen.minY, min(screen.maxY - height, y)), width: width, height: height)
    }

    /// Where a new window goes: a corner of `screen` (bottom-left origin), `margin` in from its edges.
    public static func corner(_ corner: Int, size: (Double, Double), screen: (x: Double, y: Double, w: Double, h: Double), margin: Double = 16) -> (Double, Double) {
        let right = corner == 1 || corner == 3, top = corner < 2
        return (right ? screen.x + screen.w - size.0 - margin : screen.x + margin,
                top ? screen.y + screen.h - size.1 - margin : screen.y + margin)
    }

    /// The nearest screen corner if a window ended up within `reach` of it, else nil.
    public static func snap(frame: (x: Double, y: Double, w: Double, h: Double), screen: (x: Double, y: Double, w: Double, h: Double),
                            reach: Double = 48, margin: Double = 16) -> (Double, Double)? {
        let left = frame.x - screen.x, right = screen.x + screen.w - (frame.x + frame.w)
        let bottom = frame.y - screen.y, top = screen.y + screen.h - (frame.y + frame.h)
        guard min(left, right) < reach, min(top, bottom) < reach else { return nil }
        let corner = (top < bottom ? 0 : 2) + (right < left ? 1 : 0)
        return self.corner(corner, size: (frame.w, frame.h), screen: screen, margin: margin)
    }
}

/// Where a floating video is, as Nook's own controls show it.
public struct VideoStatus: Equatable, Sendable {
    public var time: Double = 0
    /// Nil: a live stream (no end).
    public var duration: Double? = nil
    public var paused = true
    public var rate = 1.0
    public var muted = false
    /// An ad is playing (YouTube).
    public var ad = false

    public init(time: Double = 0, duration: Double? = nil, paused: Bool = true, rate: Double = 1, muted: Bool = false, ad: Bool = false) {
        self.time = time
        self.duration = duration
        self.paused = paused
        self.rate = rate
        self.muted = muted
        self.ad = ad
    }

    public func seekTime(fraction: Double) -> Double? {
        guard fraction.isFinite, let duration, duration.isFinite, duration > 0 else { return nil }
        return min(1, max(0, fraction)) * duration
    }

    /// 0…1 along the video.
    public func progress(at t: Double? = nil) -> Double {
        guard let duration, duration > 0 else { return 0 }
        return min(1, max(0, (t ?? time) / duration))
    }
}

public enum VideoTime {
    /// 0:05, 3:07, 1:02:03.
    public static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds < Double(Int.max) else { return "0:00" }
        let s = Int(max(0, seconds).rounded(.down))
        let h = s / 3600, m = s / 60 % 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    /// "1×", "1.5×", "0.75×".
    public static func rate(_ r: Double) -> String {
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s + "×"
    }
}

public enum FloatLayout {
    public static func validFrame(_ frame: CGRect) -> Bool {
        [frame.origin.x, frame.origin.y, frame.maxX, frame.maxY].allSatisfy {
            $0.isFinite && abs($0) < CGFloat(Int32.max)
        } && frame.size.width > 0 && frame.size.height > 0
    }

    /// Option always wins, including when both modifiers are down.
    public static func snapTarget(_ frame: CGRect, in screen: CGRect, enabled: Bool,
                                  option: Bool, command: Bool) -> CGRect? {
        guard !option, enabled || command, validFrame(frame), validFrame(screen),
              let (x, y) = FloatURL.snap(frame: (frame.minX, frame.minY, frame.width, frame.height),
                                         screen: (screen.minX, screen.minY, screen.width, screen.height),
                                         reach: command ? .infinity : 48) else { return nil }
        return FloatURL.fittedFrame(CGRect(origin: CGPoint(x: x, y: y), size: frame.size), in: screen)
    }

    /// Leave the title grip on screen even after a free drag. A grip spanning a display
    /// seam is fine, so check both ends before choosing the smallest correction.
    public static func reachable(_ frame: CGRect, screens: [CGRect]) -> CGRect {
        guard validFrame(frame) else { return frame }
        let screens = screens.filter(validFrame)
        let half = min(frame.width / 2, 34), height = min(frame.height, 38)
        let grip = CGRect(x: frame.midX - half, y: frame.maxY - height, width: 2 * half, height: height)
        if [grip.minX, grip.maxX].allSatisfy({ x in
            screens.contains { x >= $0.minX && x <= $0.maxX && grip.minY >= $0.minY && grip.maxY <= $0.maxY }
        }) { return frame }
        let options = screens.map { screen in
            let x = min(max(grip.minX, screen.minX), screen.maxX - grip.width)
            let y = min(max(grip.minY, screen.minY), screen.maxY - grip.height)
            return frame.offsetBy(dx: x - grip.minX, dy: y - grip.minY)
        }
        func distance(_ rect: CGRect) -> CGFloat { hypot(rect.minX - frame.minX, rect.minY - frame.minY) }
        return options.min { distance($0) < distance($1) } ?? frame
    }

    public static func restoredFrame(_ saved: CGRect, in screen: CGRect) -> CGRect {
        var frame = validFrame(saved) ? saved : CGRect(x: screen.maxX - 412, y: screen.maxY - 716, width: 396, height: 700)
        frame.size.width = max(frame.width, 230)
        frame.size.height = max(frame.height, 138)
        return FloatURL.fittedFrame(frame, in: screen)
    }

    public static func radius(width: CGFloat) -> CGFloat { min(32, max(17, width * 0.052)) }
}

/// Sites Quick View knows: where they start, how they like to be shown and what to call them.
public enum FeedSite: String, Codable, Sendable, CaseIterable {
    case instagram, whatsapp, youtube, x, pinterest, tiktok, reddit, threads, facebook, messenger, telegram, discord, linkedin, snapchat

    /// What a new Nook shows; the rest are a click away.
    public static let first: [FeedSite] = [.instagram, .whatsapp, .youtube, .x, .pinterest]

    public var name: String {
        switch self {
        case .x: "X"
        case .whatsapp: "WhatsApp"
        case .youtube: "YouTube"
        case .tiktok: "TikTok"
        case .linkedin: "LinkedIn"
        default: rawValue.capitalized
        }
    }
    public var home: String {
        switch self {
        case .instagram: "https://www.instagram.com/"
        case .whatsapp: "https://web.whatsapp.com/"
        case .youtube: "https://m.youtube.com/"
        case .x: "https://x.com/home"
        case .pinterest: "https://www.pinterest.com/"
        case .tiktok: "https://www.tiktok.com/"
        case .reddit: "https://www.reddit.com/"
        case .threads: "https://www.threads.com/"
        case .facebook: "https://m.facebook.com/"
        case .messenger: "https://www.messenger.com/"
        case .telegram: "https://web.telegram.org/a/"
        case .discord: "https://discord.com/app"
        case .linkedin: "https://www.linkedin.com/"
        case .snapchat: "https://www.snapchat.com/web"
        }
    }
    /// Its own Mac app, for the sites people message on.
    public var apps: [String] {
        switch self {
        case .whatsapp: ["net.whatsapp.WhatsApp"]
        case .telegram: ["ru.keepcoder.Telegram", "org.telegram.desktop"]
        case .discord: ["com.hnc.Discord"]
        case .messenger: ["com.facebook.archon"]
        default: []
        }
    }
    private var domains: [String] {
        switch self {
        case .x: ["x.com", "twitter.com"]
        case .pinterest: ["pinterest.com", "pinterest.com.au"]
        case .youtube: ["youtube.com", "youtu.be"]
        case .threads: ["threads.com", "threads.net"]
        case .telegram: ["web.telegram.org", "t.me"]
        case .instagram: ["instagram.com", "ig.me"]
        case .messenger: ["messenger.com", "m.me"]
        default: [rawValue + ".com"]
        }
    }
    /// Has no phone version: shown wide, as a Mac's browser would.
    public var desktop: Bool { [.whatsapp, .messenger, .discord, .snapchat].contains(self) }
    public var size: (Double, Double) { desktop ? (860, 640) : (396, 700) }

    public static func match(_ url: URL) -> FeedSite? {
        guard let host = url.host?.lowercased() else { return nil }
        return allCases.first { $0.domains.contains { host == $0 || host.hasSuffix("." + $0) } }
    }
}

/// The Google Identity Services popup needs its opener. It isn't a restorable feed.
public enum XSignIn {
    public static let login = "https://x.com/i/flow/login"
    public static func isProvider(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host?.lowercased() == "accounts.google.com" else { return false }
        return ["/gsi/", "/o/oauth2/", "/signin/", "/v3/signin/"].contains { url.path.hasPrefix($0) }
    }

    public static func belongsToX(_ url: URL) -> Bool {
        guard isProvider(url), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        return items.contains {
            guard $0.name == "origin", let raw = $0.value, let origin = URL(string: raw) else { return false }
            return origin.scheme == "https" && FeedSite.match(origin) == .x
        }
    }

    public static func intercept(_ target: URL, from source: URL?) -> Bool {
        belongsToX(target) || (source.flatMap(FeedSite.match) == .x && isProvider(target))
    }
}

extension FloatWindowState {
    @discardableResult public mutating func recoverXSignIn() -> Bool {
        guard kind == .web, let link = URL(string: url), XSignIn.belongsToX(link) else { return false }
        site = .x
        title = "X"
        url = XSignIn.login
        return true
    }
}
