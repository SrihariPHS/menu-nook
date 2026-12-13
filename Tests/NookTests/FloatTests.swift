import CoreGraphics
import Foundation
import Testing
@testable import NookCore

struct FloatTests {
    @Test func floatEntrySeparatesLinksFilesAndSearches() {
        #expect(FloatURL.entry("  youtu.be/abc ")?.absoluteString == "https://youtu.be/abc")
        #expect(FloatURL.entry("/tmp/My movie.mp4")?.path == "/tmp/My movie.mp4")
        #expect(FloatURL.entry("~/Movies/a.mov")?.isFileURL == true)
        let query = FloatURL.entry("C++ & Swift")
        #expect(query?.host == "m.youtube.com")
        #expect(query?.query?.contains("C%2B%2B") == true)
        #expect(URLComponents(url: query!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "C++ & Swift")
        #expect(FloatURL.entry(" ") == nil)
        #expect(FloatURL.entry("twitter://timeline") == nil)
        #expect(FloatURL.entry("https://private:example@localhost/") == nil)
        #expect(FloatURL.entry("mailto:example@example.com") == nil)
    }

    @Test func srtAndVttParse() {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,500
        Hello <i>there</i>

        2
        00:00:03,000 --> 00:00:05,000
        {\\an8}Second
        line
        """
        let cues = Subtitles.parse(srt)
        #expect(cues.count == 2)
        #expect(cues[0] == Cue(start: 1, end: 3.5, text: "Hello there"))
        #expect(cues[1].text == "Second\nline")
        #expect(Subtitles.text(at: 0.5, in: cues) == "")
        #expect(Subtitles.text(at: 2, in: cues) == "Hello there")
        #expect(Subtitles.text(at: 3.2, in: cues) == "Hello there\nSecond\nline")
        #expect(Subtitles.text(at: 5, in: cues) == "")
        #expect(Subtitles.boundaries(cues) == [1, 3, 3.5, 5])

        let vtt = "WEBVTT\n\nintro\n01:02.250 --> 01:04.000 align:start\n<c.yellow>Hi</c> &amp; bye\n\n1:00:00.000 --> 1:00:01.000\nLate"
        let v = Subtitles.parse(vtt)
        #expect(v.map(\.start) == [62.25, 3600])
        #expect(v[0].text == "Hi & bye")
    }

    @Test func urlsFromWhatYouType() {
        #expect(FloatURL.normalize("x.com")?.absoluteString == "https://x.com")
        #expect(FloatURL.normalize("https://youtu.be/abc?t=3")?.host == "youtu.be")
        #expect(FloatURL.normalize("~/Movies/a.mp4")?.isFileURL == true)
        #expect(FloatURL.normalize("swift concurrency")?.host == "duckduckgo.com")
        #expect(FloatURL.normalize("  ") == nil)
        #expect(FloatURL.youTubeID(URL(string: "https://www.youtube.com/watch?v=dQw4&t=1")!) == "dQw4")
        #expect(FloatURL.youTubeID(URL(string: "https://youtu.be/xyz")!) == "xyz")
        #expect(FloatURL.youTubeID(URL(string: "https://m.youtube.com/shorts/s1")!) == "s1")
        #expect(FloatURL.youTubeID(URL(string: "https://x.com/home")!) == nil)
        #expect(FloatURL.looksLikeVideo(URL(fileURLWithPath: "/a/b.MOV")))
        #expect(!FloatURL.looksLikeVideo(URL(string: "https://x.com")!))
    }

    @Test func cornersAndSnapping() {
        let screen = (x: 0.0, y: 0.0, w: 1000.0, h: 800.0)
        #expect(FloatURL.corner(1, size: (200, 100), screen: screen) == (784, 684)) // top right
        #expect(FloatURL.corner(2, size: (200, 100), screen: screen) == (16, 16))   // bottom left
        #expect(FloatURL.snap(frame: (x: 790, y: 690, w: 200, h: 100), screen: screen)! == (784, 684))
        #expect(FloatURL.snap(frame: (x: 400, y: 300, w: 200, h: 100), screen: screen) == nil)
        #expect(FloatURL.snap(frame: (x: 5, y: 30, w: 200, h: 100), screen: screen)! == (16, 16))
    }

    @Test func stateRoundTrips() throws {
        let s = FloatState(windows: [FloatWindowState(kind: .video, url: "https://youtu.be/x", subtitles: "/a.srt")])
        let back = try JSONDecoder().decode(FloatState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        #expect(back.bookmarks.first?.title == "X")
    }
}

@Test func videoTimesReadLikeAPlayer() {
    #expect(VideoTime.format(5.9) == "0:05")
    #expect(VideoTime.format(187) == "3:07")
    #expect(VideoTime.format(3723) == "1:02:03")
    #expect(VideoTime.format(.nan) == "0:00")
    #expect(VideoTime.rate(1) == "1×")
    #expect(VideoTime.rate(1.5) == "1.5×")
    #expect(VideoTime.rate(0.75) == "0.75×")
    #expect(VideoStatus(time: 30, duration: 60).progress() == 0.5)
    #expect(VideoStatus(time: 30, duration: nil).progress() == 0)
}

@Test func automaticPasteOnlyOpensCompleteWebLinks() {
    #expect(FloatURL.pastedLink("  HTTPS://example.com/video?a=1&b=2\n")?.host == "example.com")
    #expect(FloatURL.pastedLink("https://archive.zip")?.host == "archive.zip")
    #expect(FloatURL.pastedLink("holiday.mov") == nil)
    #expect(FloatURL.pastedLink("readme.pdf") == nil)
    #expect(FloatURL.pastedLink("youtu.be/xyz")?.absoluteString == "https://youtu.be/xyz")
    for text in ["file:///etc/passwd", "just words", "javascript:alert(1)", "user@example.com", "https://", "https://one.com\nhttps://two.com", "secret.token.value!", "https://user:pass@example.com"] {
        #expect(FloatURL.pastedLink(text) == nil)
    }
    #expect(!FloatURL.looksLikeVideo(URL(string: "https://notyoutube.com/watch?v=xyz")!))
    #expect(!FloatURL.looksLikeVideo(URL(string: "https://nottwitch.tv/abc")!))
}

@Test func floatFrameStaysReachableAcrossDisplays() {
    let screen = CGRect(x: -1280, y: 30, width: 1280, height: 720)
    let portrait = FloatURL.fittedFrame(CGRect(x: -500, y: 50, width: 480, height: 270), in: screen, aspect: 9.0 / 16)
    #expect(screen.contains(portrait))
    #expect(abs(portrait.width / portrait.height - 9.0 / 16) < 0.002)
    let lost = FloatURL.fittedFrame(CGRect(x: 1200, y: -1300, width: 420, height: 640), in: screen)
    #expect(screen.contains(lost))
    #expect(lost.width == 420 && lost.height == 640)
}

@Test func scrubbingClampsToPlayableRange() {
    #expect(VideoStatus(duration: 90).seekTime(fraction: -1) == 0)
    #expect(VideoStatus(duration: 90).seekTime(fraction: 0.25) == 22.5)
    #expect(VideoStatus(duration: 90).seekTime(fraction: 3) == 90)
    #expect(VideoStatus().seekTime(fraction: 0.5) == nil)
    #expect(VideoStatus(duration: .infinity).seekTime(fraction: 0.5) == nil)
}

@Test func compactVideoLayoutAndShortcuts() {
    #expect(FloatLayout.radius(width: 480) >= 22)
    #expect(FloatLayout.radius(width: 240) >= 16)
    #expect(FloatLayout.radius(width: 2000) <= 36)
    #expect(FloatBookmark.defaults.contains { $0.title == "Pinterest" })
    #expect(FloatBookmark.defaults.contains { $0.title == "X" })
}

@Test func feedProfilesAndRestoration() throws {
    #expect(FeedSite.match(URL(string:"https://mobile.x.com/home")!) == .x)
    #expect(FeedSite.match(URL(string:"https://notx.com/")!) == nil)
    #expect(FeedSite.match(URL(string:"https://au.pinterest.com/")!) == .pinterest)
    let old = try JSONDecoder().decode(FloatState.self, from: Data(#"{"windows":[],"bookmarks":[]}"#.utf8))
    #expect(old.savedFrames == nil)
    var changed = old
    changed.remember(.x, frame: CGRect(x:100, y:80, width:370, height:660))
    let restored = try JSONDecoder().decode(FloatState.self, from: JSONEncoder().encode(changed))
    #expect(restored.savedFrames?["x"]?.height == 660)
    #expect(restored.savedFrames?["pinterest"] == nil)
}

@Test func restoredWindowsAreValidBeforeReachingAppKit() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 923)
    for invalid in [CGRect(x: 786, y: CGFloat.nan, width: 397, height: CGFloat.nan),
                    CGRect(x: 0, y: 0, width: 10, height: -20),
                    CGRect(x: CGFloat.infinity, y: 10, width: 320, height: 400)] {
        #expect(!FloatLayout.validFrame(invalid))
        let safe = FloatLayout.restoredFrame(invalid, in: screen)
        #expect(screen.contains(safe) && safe.width >= 230 && safe.height >= 138)
    }
    let portrait = CGRect(x: 787, y: 93, width: 396, height: 700)
    #expect(FloatLayout.restoredFrame(portrait, in: screen) == portrait)
}

@Test func recoverOnlyXLoginPopups() {
    let gsi = "https://accounts.google.com/gsi/select?origin=https%3A%2F%2Fx.com&state=temporary"
    var w = FloatWindowState(kind: .web, url: gsi, x: 787, y: 93, width: 396, height: 700)
    let recovered = w.recoverXSignIn()
    #expect(recovered)
    #expect(w.site == .x && w.url == XSignIn.login && w.title == "X")
    #expect(w.x == 787 && w.height == 700)
    let repeated = w.recoverXSignIn()
    #expect(!repeated)
    for link in ["https://accounts.google.com/gsi/select?origin=https://x.com.example.org",
                 "https://accounts.google.com.example.org/gsi/select?origin=https://x.com",
                 "https://accounts.google.com/gsi/select?origin=https://pinterest.com",
                 "https://mail.google.com/mail/u/0", "https://x.com/home"] {
        #expect(!XSignIn.belongsToX(URL(string: link)!))
    }
    let google = URL(string: "https://accounts.google.com/o/oauth2/auth")!
    #expect(XSignIn.intercept(google, from: URL(string: "https://x.com")))
    #expect(!XSignIn.intercept(google, from: URL(string: "https://calendar.google.com")))
}

@Test func cornerOverridesRespectBothKeysAndTheScreenOrigin() {
    let screen = CGRect(x: -1440, y: 72, width: 1440, height: 900)
    var f = CGRect(x: -1060, y: 350, width: 400, height: 280)
    func target(_ enabled: Bool, _ option: Bool, _ command: Bool) -> CGRect? {
        FloatLayout.snapTarget(f, in: screen, enabled: enabled, option: option, command: command)
    }
    #expect(target(true, false, false) == nil)
    #expect(target(false, false, true)?.origin == CGPoint(x: -1424, y: 88))
    #expect(target(true, true, true) == nil)
    f.origin = CGPoint(x: -402, y: 691)
    #expect(target(true, false, false)?.origin == CGPoint(x: -416, y: 676))
    #expect(target(false, false, false) == nil)
    #expect(target(true, true, false) == nil)
    #expect(target(false, false, true) == target(true, false, false))
    f = screen
    #expect(target(true, false, true) == screen)
    f.origin.x = .nan
    #expect(target(true, false, true) == nil)
}

@Test func freePlacementLeavesTheDragHandleReachable() {
    let left = CGRect(x: -1200, y: 0, width: 1200, height: 800)
    let right = CGRect(x: 0, y: 0, width: 1400, height: 920)
    let across = CGRect(x: -181, y: 540, width: 360, height: 200)
    #expect(FloatLayout.reachable(across, screens: [left, right]) == across)
    let partial = CGRect(x: -1240, y: -42, width: 360, height: 200)
    #expect(FloatLayout.reachable(partial, screens: [left, right]) == partial)
    let lost = CGRect(x: -1610, y: 700, width: 360, height: 200)
    let rescued = FloatLayout.reachable(lost, screens: [left, right])
    #expect(rescued.size == lost.size)
    #expect(rescued.maxY <= left.maxY)
    #expect(rescued.midX >= left.minX + 32)
    let below = CGRect(x: 390, y: -350, width: 360, height: 200)
    #expect(FloatLayout.reachable(below, screens: [left, right]).maxY >= right.minY + 36)
    #expect(FloatLayout.reachable(across, screens: []) == across)
}
