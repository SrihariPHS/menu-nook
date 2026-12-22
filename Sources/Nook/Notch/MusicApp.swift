import AppKit
import NookCore
import SwiftUI

/// Transport commands go only to the chosen, already-running player, after a button press.
/// Resolve the four-character codes from that player's own scripting dictionary.
enum MusicApp: String, CaseIterable, Identifiable {
    case music = "Music", spotify = "Spotify"
    var id: Self { self }
    var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    var symbol: String { self == .music ? "music.note" : "waveform" }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var process: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
    var notification: Notification.Name {
        .init(self == .music ? "com.apple.Music.playerInfo" : "com.spotify.client.PlaybackStateChanged")
    }
    /// Nook has nothing to do with the other one when you only use one.
    static var used: [Self] { switch MusicPlayer.current(Pref.musicPlayer) { case .either: allCases; case .music: [.music]; case .spotify: [.spotify] } }
    /// Its own icon, when it is on this Mac.
    var icon: NSImage? { AppArt.icon(bundleID) }
    /// Whichever is open; with both or neither, the one you used last.
    static var preferred: Self {
        if used.count == 1 { return used[0] }
        let open = allCases.filter { $0.process != nil }
        return open.count == 1 ? open[0] : MusicApp(rawValue: Pref.string(Pref.mediaApp)) ?? .music
    }

    enum Transport: String, Sendable {
        case previous = "previous track", play = "playpause", next = "next track"
    }
    enum Response: Sendable { case ok, unavailable, denied }

    #if !PORT
    nonisolated static func codes(for action: Transport, in url: URL) -> (UInt32, UInt32)? {
        guard let bundle = Bundle(url: url),
              let dictionary = bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String,
              let file = bundle.url(forResource: dictionary, withExtension: nil),
              let document = try? XMLDocument(contentsOf: file, options: .nodeLoadExternalEntitiesNever),
              let commands = try? document.nodes(forXPath: "//command[@name='\(action.rawValue)']/@code"),
              let value = commands.first?.stringValue, value.utf8.count == 8 else { return nil }
        let bytes = Array(value.utf8)
        func four(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { ($0 << 8) | UInt32($1) } }
        return (four(bytes.prefix(4)), four(bytes.suffix(4)))
    }

    nonisolated static func send(_ action: Transport, url: URL, pid: pid_t) -> Response {
        guard let (group, code) = codes(for: action, in: url) else { return .unavailable }
        let message = NSAppleEventDescriptor(eventClass: group, eventID: code,
                                             targetDescriptor: .init(processIdentifier: pid),
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do {
            let reply = try message.sendEvent(options: [.waitForReply, .canInteract], timeout: 6)
            let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
            return error == 0 ? .ok : error == -1743 ? .denied : .unavailable
        } catch {
            return (error as NSError).code == -1743 ? .denied : .unavailable
        }
    }
    #endif
}

nonisolated enum MusicPlayer: String, Choice {
    case either, music, spotify
    var label: String { ["Music and Spotify", "Only Music", "Only Spotify"][Self.allCases.firstIndex(of: self)!] }
}

/// The app's real icon. A plain note stands in for one that isn't on this Mac.
struct MusicIcon: View {
    let app: MusicApp, size: CGFloat
    var body: some View {
        if let icon = app.icon { ArtIcon(image: icon, size: size) } else { Image(systemName: "music.note").font(.system(size: size * 0.5, weight: .medium)).frame(width: size, height: size) }
    }
}

#if !PORT
extension MusicApp {
    nonisolated static func spotifyCover(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https",
              url.host == "i.scdn.co", url.path.hasPrefix("/image/"),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }

    /// What is playing, asked only of a player you have already let Nook control, so it never
    /// brings up a permission question by itself.
    @concurrent nonisolated static func playing(_ bundleID: String, pid: pid_t) async -> (state: String, track: String, artist: String, cover: URL?)? {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        guard let address = target.aeDesc, AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, false) == noErr else { return nil }
        let art = bundleID == "com.spotify.client" ? "try\nset coverURL to artwork url of current track\nend try" : ""
        let script = """
        tell application id "\(bundleID)"
        set s to player state as text
        if s is "stopped" then return s & linefeed & linefeed
        set coverURL to ""
        \(art)
        return s & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & coverURL
        end tell
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "with timeout of 3 seconds", "-e", script, "-e", "end timeout"]
        (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard p.terminationStatus == 0, lines.count >= 3 else { return nil }
        return (lines[0], lines[1], lines[2], lines.count > 3 ? spotifyCover(lines[3]) : nil)
    }
}
#endif

/// One player as the notch shows it. It listens only while something on screen follows it.
@Observable
final class MusicModel {
    var app = MusicApp.preferred { didSet { if app != oldValue { UserDefaults.standard.set(app.rawValue, forKey: Pref.mediaApp); refresh() } } }
    private(set) var artwork: URL?
    @ObservationIgnored private var revision = 0
    private(set) var track: String?
    private(set) var artist: String?
    private(set) var playing: Bool?
    private(set) var running = false
    private(set) var problem: String?
    /// Opening out of sight, to play.
    private(set) var starting = false
    @ObservationIgnored private var busy = false

    var symbol: String { playing == true ? "pause.fill" : playing == false ? "play.fill" : "playpause.fill" }
    var line: String {
        problem ?? artist ?? (starting ? "Starting…" : running ? "Nothing playing" : app.url != nil ? "Press play to start" : "Not on this Mac")
    }
    /// What the button does while the app isn't running.
    var opens: String { app.url != nil ? "Open" : "Play in browser" }

    func refresh() {
        revision &+= 1
        let request = revision
        artwork = nil
        (track, artist, playing, problem) = (nil, nil, nil, nil)
        guard let process = app.process else { running = false; return }
        running = true
        let asked = app, pid = process.processIdentifier
        Task {
            guard let now = await MusicApp.playing(asked.bundleID, pid: pid), asked == app, request == revision, app.process?.processIdentifier == pid else { return }
            show(now.state, now.track, now.artist)
            artwork = now.cover
        }
    }

    func heard(_ note: Notification) {
        guard let state = note.userInfo?["Player State"] as? String else { return }
        running = true
        revision &+= 1
        let request = revision, oldTrack = track, oldArtist = artist
        show(state, note.userInfo?["Name"] as? String, note.userInfo?["Artist"] as? String)
        guard app == .spotify, let track else { artwork = nil; return }
        if let url = MusicApp.spotifyCover(note.userInfo?["Album Art URL"] as? String) { artwork = url; return }
        if track == oldTrack, artist == oldArtist, artwork != nil { return }
        artwork = nil
        guard let pid = app.process?.processIdentifier else { return }
        Task {
            guard let now = await MusicApp.playing(MusicApp.spotify.bundleID, pid: pid),
                  revision == request, app == .spotify, now.track == track, now.artist == artist else { return }
            artwork = now.cover
        }
    }

    private func show(_ state: String, _ name: String?, _ by: String?) {
        let stopped = state.lowercased() == "stopped"
        playing = state.lowercased() == "playing"
        track = stopped || name?.isEmpty == true ? nil : name
        artist = stopped || by?.isEmpty == true ? nil : by
    }

    /// Plays without opening its window.
    func playQuietly() {
        guard !starting, app.url != nil else { return }
        let asked = app
        (starting, problem) = (true, nil)
        Task {
            let result = await QuietPlayer.shared.play(asked)
            starting = false
            guard asked == app else { return }
            refresh()
            if result == .denied { problem = "Allow Nook under Privacy → Automation" }
            if result == .unavailable { problem = "\(asked.rawValue) didn’t answer. Open it once to sign in" }
        }
    }

    func open() {
        if let url = app.url { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        else { AppModel.shared.notch.hide(); NSWorkspace.shared.open(URL(string: "https://open.spotify.com")!) }
    }

    func send(_ action: MusicApp.Transport) {
        guard !busy, let process = app.process, let url = process.bundleURL else { return }
        let pid = process.processIdentifier, name = app.rawValue
        (busy, problem) = (true, nil)
        Task {
            let result = await Task.detached(priority: .userInitiated) { MusicApp.send(action, url: url, pid: pid) }.value
            busy = false
            guard app.process?.processIdentifier == pid else { return }
            switch result {
            case .ok: if track == nil { refresh() }
            case .denied: problem = "Allow Nook under Privacy → Automation"
            case .unavailable: problem = "\(name) didn’t answer"
            }
        }
    }
}

struct FollowsMusic: ViewModifier {
    let model: MusicModel
    private let events = NSWorkspace.shared.notificationCenter, all = DistributedNotificationCenter.default()
    func body(content: Content) -> some View {
        content
            .onAppear { model.refresh() }
            .onReceive(events.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { if changed($0) { model.refresh() } }
            .onReceive(events.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { if changed($0) { model.refresh() } }
            .onReceive(all.publisher(for: MusicApp.music.notification)) { if model.app == .music { model.heard($0) } }
            .onReceive(all.publisher(for: MusicApp.spotify.notification)) { if model.app == .spotify { model.heard($0) } }
    }
    private func changed(_ note: Notification) -> Bool {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == model.app.bundleID
    }
}

/// Plays without the player's window: Nook opens it out of sight, presses play, and quits it again once
/// it has been silent for a while. Only ever the one Nook opened, and not once you have gone to it yourself.
final class QuietPlayer {
    static let shared = QuietPlayer()
    private var mine: (app: MusicApp, pid: pid_t)?
    private var ears: [NSObjectProtocol] = []
    private var timer: DispatchSourceTimer?

    /// Opens it hidden and plays. `.unavailable` if it never answered.
    func play(_ app: MusicApp) async -> MusicApp.Response {
        guard let url = app.url else { return .unavailable }
        let quiet = NSWorkspace.OpenConfiguration()
        (quiet.activates, quiet.hides, quiet.addsToRecentItems) = (false, true, false)
        guard let process = try? await NSWorkspace.shared.openApplication(at: url, configuration: quiet) else { return .unavailable }
        mine = (app, process.processIdentifier)
        listen(to: app)
        rest(false)
        let pid = process.processIdentifier
        for _ in 0..<24 {
            try? await Task.sleep(for: .milliseconds(500))
            guard !process.isTerminated else { return .unavailable }
            // Some show their window anyway while they start.
            if !process.isActive, !process.isHidden { process.hide() }
            guard process.isFinishedLaunching else { continue }
            let said = await Task.detached(priority: .userInitiated) { MusicApp.send(.play, url: url, pid: pid) }.value
            if said != .unavailable { return said }
        }
        return .unavailable
    }

    private func listen(to app: MusicApp) {
        ears.forEach { DistributedNotificationCenter.default().removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        let pid = mine?.pid
        ears = [DistributedNotificationCenter.default().addObserver(forName: app.notification, object: nil, queue: .main) { [weak self] note in
            let going = (note.userInfo?["Player State"] as? String)?.lowercased() == "playing"
            MainActor.assumeIsolated { self?.rest(going) }
        }] + [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let who = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                // It's yours now, or gone.
                if who == pid { MainActor.assumeIsolated { self?.letGo() } }
            }
        }
    }
    private func letGo() {
        timer?.cancel()
        (mine, timer) = (nil, nil)
        ears.forEach { DistributedNotificationCenter.default().removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        ears = []
    }
    private func rest(_ playing: Bool) {
        timer?.cancel()
        timer = nil
        guard let mine, let end = OnDemand.ends(after: Pref.int(Pref.musicUnused, 15), inUse: playing, from: .now) else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + end.timeIntervalSinceNow, leeway: .seconds(20))
        t.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                if let p = mine.app.process, p.processIdentifier == mine.pid, !p.isActive { p.terminate() }
                self?.letGo()
            }
        }
        t.resume()
        timer = t
    }
}
