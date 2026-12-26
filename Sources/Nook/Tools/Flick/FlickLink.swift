import AppKit
import NookCore
import SwiftUI

/// Nook's side of Flick. Flick listens, thinks and acts; `FlickPill` draws it and passes back what you press.
/// They talk over a socket in your own Library folder. Flick says when something changes, so nothing here asks.
@Observable
final class FlickLink {
    static let shared = FlickLink()

    typealias Stage = FlickStage
    private(set) var stage = Stage.off { didSet { if stage != oldValue { FlickPill.shared.changed() } } }
    /// It is open, on its own first steps.
    private(set) var settingUp = false
    private(set) var state = FlickState()
    /// How loud it hears you, 0 to 1.
    private(set) var level = 0.0
    /// What is in the box. It stays if the notch closes.
    var text = "" { didSet { if text != oldValue, !settling { number += 1 } } }
    /// When it quits for not being used.
    private(set) var ends: Date?

    @ObservationIgnored private var number = 0
    @ObservationIgnored private var settling = false
    @ObservationIgnored private var fd: Int32 = -1
    #if PORT
    @ObservationIgnored private var ear: Windows.Ear?
    #else
    @ObservationIgnored private var source: DispatchSourceRead?
    @ObservationIgnored private var lines = LineReader()
    #endif
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var round = 0
    /// What you press and type now is meant for Flick, not for the app it is working in.
    @ObservationIgnored private var showing = false
    @ObservationIgnored private var ears: [NSObjectProtocol] = []
    @ObservationIgnored private var rest: DispatchSourceTimer?

    nonisolated static let identifiers = ["local.srihari.Flick", "dev.flickpreview.Flick"]
    /// As much as Flick takes at once.
    private static let longest = 20_000
    static let guide = URL(string: "https://github.com/SrihariPHS/Flick")!
    /// Looked up once for each. A lazy list looks twice, and Nook stopped when Flick quit in between.
    static var running: NSRunningApplication? {
        guard !pretend else { return nil }
        for id in identifiers { if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated }) { return app } }
        return nil
    }
    /// One you installed yourself, open.
    private static var alone: NSRunningApplication? {
        pretend ? nil : identifiers.lazy.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.first { !$0.isTerminated && $0.bundleURL.map(within) != true }
    }
    /// The one that is open, or the one that comes with Nook, or one you installed yourself.
    static var url: URL? { pretend ? nil : running?.bundleURL ?? inside ?? installed }
    /// Comes with Nook and is updated with it. Its speech needs Apple silicon, so on an Intel Mac there is none.
    static let inside: URL? = {
        #if PORT
        // What it is set up from. The one that runs is in a folder of its own, with its own place in the Start menu.
        let url = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().appending(path: "Parts/Flick.exe")
        return pretend || !FileManager.default.fileExists(atPath: url.path) ? nil : url
        #elseif arch(arm64)
        let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Flick.app")
        return pretend || !FileManager.default.fileExists(atPath: url.path) ? nil : url
        #else
        return nil
        #endif
    }()
    /// One you installed yourself. It keeps itself up to date.
    static var installed: URL? {
        let places = identifiers.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            + [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")].map { $0.appending(path: "Flick.app") }
        return pretend ? nil : places.first { !within($0) && Bundle(url: $0)?.bundleIdentifier.map(identifiers.contains) == true }
    }
    private static func within(_ app: URL) -> Bool { app.path.contains(".app/Contents/Helpers/") }
    /// The one that is open is the one inside Nook.
    static var usingInside: Bool {
        #if PORT
        return inside != nil
        #else
        return running?.bundleURL.map(within) ?? (inside != nil)
        #endif
    }
    static var title: String {
        switch shared.stage {
        case .missing: "Flick isn’t on this Mac"
        case .off: "Flick is closed"
        case .opening: shared.settingUp ? "Finish setting up Flick" : "Opening Flick…"
        case .old: "Flick needs an update"
        case .stuck: "Flick isn’t answering"
        case .asking: "Allow Nook in Flick"
        case .refused: "Nook isn’t allowed in Flick"
        case .on: "Flick is open"
        }
    }
    static var icon: NSImage? { for id in identifiers { if let icon = AppArt.icon(id) { return icon } }; return nil }
    private static var path: String {
        ProcessInfo.processInfo.environment["FLICK_NOTCH_SOCKET"] ?? URL.homeDirectory.appending(path: "Library/Application Support/Flick/notch.sock").path
    }
    /// Checks use a stand-in, and leave the Flick you have open alone.
    private static var pretend: Bool { ProcessInfo.processInfo.environment["FLICK_NOTCH_SOCKET"] != nil }
    static var wanted: Bool { Pref.bool(Pref.flickShow) }

    // MARK: On and off

    func start() {
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        settingsChanged()
        // It was open when Nook updated them both.
        let d = UserDefaults.standard
        if d.bool(forKey: Pref.flickReopen) { d.removeObject(forKey: Pref.flickReopen); reopen() }
    }

    private func settingsChanged() {
        guard Self.wanted == ears.isEmpty else { return }
        let space = AppComings.center
        guard Self.wanted else {
            // Flick goes back to its own look.
            ears.forEach(space.removeObserver)
            ears = []
            return drop(to: .off)
        }
        func hear(_ name: Notification.Name, _ act: @escaping @MainActor (FlickLink) -> Void) {
            ears.append(space.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let id = app.bundleIdentifier, Self.identifiers.contains(id) else { return }
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }
        hear(AppComings.opened) { $0.find() }
        // Only if none is left: one you opened by itself quits as soon as it has handed over.
        hear(AppComings.closed) { if !$0.handing, Self.running == nil { $0.drop(to: .off) } }
        find()
    }

    /// Looks for Flick, a few times over while it starts.
    func find() {
        guard Self.wanted, fd < 0, !handing else { return }
        tries = 0
        round += 1
        settingUp = false
        guard Self.pretend || Self.running != nil else { stage = Self.url == nil ? .missing : .off; return }
        stage = .opening
        #if !PORT
        watchDoor()
        #endif
        reach(round)
    }
    private func reach(_ mine: Int) {
        guard mine == round, fd < 0, Self.wanted else { return }
        if connect() { return }
        tries += 1
        #if PORT
        // It opens the line once it has been set up, and says so then.
        guard tries < 5 else {
            settingUp = true
            // You pressed Flick and are waiting for it: what it wants is behind the other windows.
            if FlickPill.shared.out { showSetup() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + [0.3, 0.6, 1.2, 2.4][tries - 1]) { [weak self] in self?.reach(mine) }
        #else
        // Given up asking, but still listening: it is joined the moment it opens its line.
        guard let wait = FlickReach.wait(after: tries - 1, outdated: Self.outdated) else { stage = Self.outdated ? .old : .stuck; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.reach(mine) }
        #endif
    }
    #if !PORT
    /// The open one is older than the one that comes with Nook.
    private static var outdated: Bool {
        func version(_ app: URL?) -> String? { app.flatMap { Bundle(url: $0) }?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
        guard inside != nil, !usingInside else { return false }
        return FlickReach.outdated(version(running?.bundleURL), than: version(inside) ?? "1")
    }
    @ObservationIgnored private var door: DispatchSourceFileSystemObject?
    /// Flick's line appears in this folder, so it is joined as it appears rather than at the next try.
    private func watchDoor() {
        guard door == nil else { return }
        let folder = Darwin.open(URL(filePath: Self.path).deletingLastPathComponent().path, O_EVTONLY)
        guard folder >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
        s.setEventHandler { [weak self] in
            // It appears a moment before it is listened to.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                MainActor.assumeIsolated {
                    guard let self, self.door != nil, self.fd < 0, !self.handing, Self.wanted, [.opening, .stuck, .old].contains(self.stage), FileManager.default.fileExists(atPath: Self.path) else { return }
                    _ = self.connect()
                }
            }
        }
        s.setCancelHandler { close(folder) }
        s.resume()
        door = s
    }
    private func leaveDoor() { door?.cancel(); door = nil }
    #endif

    /// You opened the Flick you installed yourself. It has asked Nook to show Flick instead and is quitting, and the one
    /// inside Nook takes over. Both keep their settings, sign-in and permissions in the same place.
    func handover() {
        guard Self.wanted, !handing, !(stage == .on && Self.usingInside) else { return }
        handing = true
        if fd < 0 { stage = .opening }
        Task {
            for _ in 0..<50 where Self.alone != nil { try? await Task.sleep(for: .milliseconds(100)) }
            handing = false
            turnOn()
        }
    }
    @ObservationIgnored private var handing = false

    /// Brings Flick's own first steps to the front. Opened a second time, the one that is running does that.
    func showSetup() {
        #if PORT
        guard settingUp, let app = Self.running?.bundleURL ?? Self.installed else { return }
        Task { _ = await Windows.ask("app.open", ["path": app.path, "arguments": [String]()]) }
        #else
        Self.running?.activate()
        #endif
    }

    func turnOn() {
        if settingUp, Self.running != nil { return showSetup() }
        guard Self.running == nil, let app = Self.url else { return find() }
        open(app)
    }
    /// Open again after an update, in the notch or in its own window, whichever it was.
    func reopen() { if Self.wanted { turnOn() } else if let app = Self.inside { open(app) } }
    #if PORT
    /// Opens Flick. When Nook brought a newer one it is put in place first, which also closes the one that is open and
    /// opens it again. Flick itself keeps the one that is here if that is newer still.
    private func open(_ app: URL) {
        if Self.wanted { stage = .opening }
        let fresh = Self.inside.map { Self.installed == nil || app == $0 || Self.brought != Self.given } ?? false
        let path = fresh ? Self.inside! : app
        Task {
            let v = await Windows.ask("app.open", ["path": path.path, "arguments": fresh ? ["--quiet", "--from-nook"] : ["--login"]]) as? Windows.Values ?? [:]
            guard v.whole("id") != nil else { return drop(to: .off) }
            if fresh { Self.given = Self.brought }
            // It says when it's here. This is for one from before it did.
            for _ in 0..<40 where fd < 0 && Self.running == nil { try? await Task.sleep(for: .milliseconds(500)) }
            if fd < 0 { find() }
        }
    }
    /// Which Flick came with this Nook, and which one Nook last put in place.
    private static let brought = inside.flatMap { try? String(contentsOf: $0.deletingLastPathComponent().appending(path: "flick.txt"), encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    private static var given: String { get { UserDefaults.standard.string(forKey: Pref.flickGiven) ?? "" } set { UserDefaults.standard.set(newValue, forKey: Pref.flickGiven) } }
    /// Nook was updated and brought a newer Flick. It goes in when Flick isn't doing anything.
    private func freshen() {
        guard stage == .on, let app = Self.inside, Self.brought != Self.given, !busy, text.isEmpty, !FlickPill.shared.front else { return }
        open(app)
    }
    #else
    private func open(_ app: URL) {
        if Self.wanted { stage = .opening }
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: quiet) { _, error in
            let failed = error != nil
            Task { @MainActor in if failed { self.drop(to: .off) } else { self.find() } }
        }
    }
    #endif
    /// Closes the one you installed yourself and opens the one that comes with Nook. Yours stays where it is.
    func useInside() { if let app = Self.inside { swap(for: app) } }
    /// It is open and doesn't answer: closed and opened again.
    func restart() { if let app = Self.inside ?? Self.url { swap(for: app) } else { find() } }
    private func swap(for app: URL) {
        guard !handing else { return }
        let old = Self.running
        // Its closing is part of this, not the end of it.
        handing = true
        if fd >= 0 { drop(to: .off) }
        old?.terminate()
        stage = .opening
        Task {
            for _ in 0..<40 where old?.isTerminated == false { try? await Task.sleep(for: .milliseconds(100)) }
            #if !PORT
            // macOS would only bring the old one forward instead of opening another.
            if old?.isTerminated == false {
                old?.forceTerminate()
                for _ in 0..<20 where old?.isTerminated == false { try? await Task.sleep(for: .milliseconds(50)) }
            }
            #endif
            handing = false
            open(app)
        }
    }
    /// Closes Flick before Nook replaces both, and says whether to open it again afterwards.
    func closeForUpdate() async -> Bool {
        guard let app = Self.running, app.bundleURL.map(Self.within) == true else { return false }
        app.terminate()
        for _ in 0..<50 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
        #if !PORT
        if !app.isTerminated { app.forceTerminate() }
        #endif
        return true
    }
    /// It is doing something for you, on a call or waiting for an answer.
    var busy: Bool { stage == .on && (state.underway || state.row.contains { $0.working || $0.call || $0.asks }) }
    /// Flick asks once each time it opens, so to be asked again it has to open again.
    func askAgain() {
        guard let app = Self.running else { return turnOn() }
        app.terminate()
        stage = .opening
        Task { for _ in 0..<40 where Self.running != nil { try? await Task.sleep(for: .milliseconds(100)) }; turnOn() }
    }
    func turnOff() {
        if stage == .on { send(["do": "quit"]) } else { Self.running?.terminate() }
    }

    // MARK: The line

    /// It has said hello. Hanging up before that means you didn't allow it.
    @ObservationIgnored private var greeted = false
    /// Joined. Flick answers at once unless it has to ask you first, and only then is there a question to show.
    private func meet() {
        greeted = false
        let mine = round
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if let self, self.round == mine, self.fd >= 0, !self.greeted { self.stage = .asking }
        }
    }

    #if PORT
    /// The same line, over the pipe Flick opens on Windows. The host checks who is at the other end.
    private func connect() -> Bool {
        guard Windows.values("flick.join").yes("ok") else { return false }
        fd = 1
        meet()
        ear = Windows.on("flick") { [weak self] v in
            guard let self else { return }
            if let line = v["line"] as? [String: Any] { hear(line) } else { drop(to: greeted ? .off : .refused) }
        }
        return true
    }
    #else
    private func connect() -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Self.path
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in for (i, b) in path.utf8.enumerated() { raw[i] = b } }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        var uid = uid_t(), gid = gid_t()
        guard joined == 0, getpeereid(s, &uid, &gid) == 0, uid == getuid() else { close(s); return false }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Room for the longest request in one go.
        var room: Int32 = 1 << 18
        setsockopt(s, SOL_SOCKET, SO_SNDBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(s, F_SETFL, O_NONBLOCK)
        fd = s
        leaveDoor()
        lines = LineReader()
        meet()
        let reader = DispatchSource.makeReadSource(fileDescriptor: s, queue: .main)
        reader.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read() } }
        reader.setCancelHandler { close(s) }
        reader.resume()
        source = reader
        return true
    }

    private func read() {
        var bytes = [UInt8](repeating: 0, count: 65536)
        while fd >= 0 {
            let n = Darwin.read(fd, &bytes, bytes.count)
            if n > 0 {
                guard let whole = lines.add(Data(bytes[0..<n])) else { return drop(to: .off) }
                for line in whole { if let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { hear(d) } }
            } else if n < 0, errno == EAGAIN || errno == EINTR { return }
            // Hung up before saying hello: you didn't allow it.
            else { return drop(to: greeted ? .off : .refused) }
        }
    }
    #endif

    private func drop(to new: Stage) {
        // The source closes it when macOS gets round to it, which can take seconds. This is now.
        #if PORT
        if fd >= 0 { Windows.stop(ear); ear = nil; Windows.call("flick.leave") }
        #else
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        source?.cancel()
        source = nil
        leaveDoor()
        #endif
        fd = -1
        round += 1
        rest?.cancel()
        rest = nil
        ends = nil
        level = 0
        state = FlickState()
        stage = new == .off && Self.url == nil && !Self.pretend ? .missing : new
        FlickPill.shared.changed()
        AppModel.shared.updater.flickFinished()
    }

    #if PORT
    func send(_ d: [String: Any]) { if fd >= 0 { Windows.call("flick.send", ["line": d]) } }
    #else
    func send(_ d: [String: Any]) {
        guard fd >= 0, let body = try? JSONSerialization.data(withJSONObject: d) else { return }
        let data = body + Data([10])
        var sent = 0, waits = 0
        data.withUnsafeBytes { raw in
            while sent < data.count, waits < 20 {
                let n = write(fd, raw.baseAddress! + sent, data.count - sent)
                if n > 0 { sent += n; continue }
                guard n < 0, errno == EAGAIN || errno == EINTR else { break }
                var ready = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&ready, 1, 10)
                waits += 1
            }
        }
        if sent < data.count { drop(to: .off) }
    }
    #endif

    // MARK: What Flick says

    private func hear(_ d: [String: Any]) {
        if d["hello"] as? String == "flick" {
            greeted = true
            stage = .on
            // An older Flick has only one to show, and doesn't know this word.
            send(["do": "hello", "version": 2])
            if !text.isEmpty { send(["do": "draft", "text": String(text.prefix(Self.longest)), "number": number]) }
            send(["do": "front", "on": showing])
        }
        guard stage == .on else { return }
        if let loud = d["level"] as? Double { level = loud }
        if let how = d["show"] as? String { FlickPill.shared.open(toggling: how == "toggle") }
        if let new = d["state"] as? [String: Any] { took(FlickState(new)) }
    }

    private func took(_ new: FlickState) {
        let was = state
        if let box = new.box(holding: text, number: number) { settling = true; text = box; settling = false }
        guard new != was else { return }
        state = new
        if !new.call { level = 0 }
        if !busy { AppModel.shared.updater.flickFinished() }
        #if PORT
        freshen()
        #endif
        FlickPill.shared.changed()
        doze()
    }

    // MARK: What you do

    /// Tells Flick whether your clicks and keys are for it, so it doesn't take them for you wanting the Mac back.
    func front() {
        let on = FlickPill.shared.front
        guard on != showing else { return }
        showing = on
        send(["do": "front", "on": on])
        if !on, !text.isEmpty { keepWords() }
        doze()
    }
    private func keepWords() { send(["do": "draft", "text": String(text.prefix(Self.longest)), "number": number]) }
    /// To another Flick, or a new one. The words in the box stay with the one they were for.
    func turn(to id: String?) {
        keepWords()
        send(id.map { ["do": "turn", "id": $0] } ?? ["do": "add"])
    }
    func act(_ what: String, on one: FlickState.One) { send(["do": what, "id": one.id]) }
    /// You have seen what it said.
    func seen() { if state.unread, stage == .on { act("seen") } }
    var canSend: Bool { stage == .on && state.takes && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.attachment.isEmpty) }
    func submit() {
        guard canSend else { return }
        send(["do": "submit", "text": String(text.prefix(Self.longest)), "number": number])
        // Empty at once, or putting the line away would hand Flick the same words again. If it can't take them, it sends them back.
        settling = true; text = ""; settling = false
    }
    func answer(_ allow: Bool, key: String) { send(["do": "answer", "key": key, "allow": allow]) }
    func act(_ what: String) { send(["do": what]) }

    // MARK: When it isn't used

    /// Quits Flick once it has sat unused for as long as you chose. Never, unless you ask.
    func doze() {
        rest?.cancel()
        rest = nil
        ends = stage == .on ? OnDemand.ends(after: Pref.int(Pref.flickUnused, 0), inUse: showing || busy, from: .now) : nil
        guard let ends else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + ends.timeIntervalSinceNow, leeway: .seconds(20))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.turnOff() } }
        t.resume()
        rest = t
    }
}
