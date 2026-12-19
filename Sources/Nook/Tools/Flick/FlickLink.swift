import AppKit
import NookCore
import SwiftUI

/// Nook's side of Flick. Flick listens, thinks and acts; this shows it in the notch and passes back what you press.
/// They talk over a socket in your own Library folder. Flick says when something changes, so nothing here asks.
@Observable
final class FlickLink {
    static let shared = FlickLink()

    enum Stage: Equatable {
        /// `old` is a Flick from before it could be shown here. `asking` waits for you to allow Nook in Flick.
        case missing, off, opening, old, asking, refused, on
    }
    private(set) var stage = Stage.off
    private(set) var state = FlickState()
    /// How loud it hears you, 0 to 1.
    private(set) var level = 0.0
    /// What is in the box. It stays if the notch closes.
    var text = "" { didSet { if text != oldValue, !settling { number += 1; begin() } } }
    /// When it quits for not being used.
    private(set) var ends: Date?

    @ObservationIgnored private var number = 0
    @ObservationIgnored private var settling = false
    @ObservationIgnored private var fd: Int32 = -1
    @ObservationIgnored private var source: DispatchSourceRead?
    @ObservationIgnored private var lines = LineReader()
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var showing = false
    @ObservationIgnored private var ears: [NSObjectProtocol] = []
    @ObservationIgnored private var rest: DispatchSourceTimer?
    @ObservationIgnored private var asked = ""

    nonisolated static let identifiers = ["local.srihari.Flick", "dev.flickpreview.Flick"]
    /// As much as Flick takes at once.
    private static let longest = 20_000
    static let guide = URL(string: "https://github.com/SrihariPHS/Flick")!
    static var running: NSRunningApplication? { pretend ? nil : identifiers.lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first { !$0.isTerminated } }.first }
    static var url: URL? {
        pretend ? nil : running?.bundleURL ?? identifiers.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            ?? [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")].map { $0.appending(path: "Flick.app") }
            .first { Bundle(url: $0)?.bundleIdentifier.map(identifiers.contains) == true }
    }
    static var icon: NSImage? { identifiers.lazy.compactMap(AppArt.icon).first }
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
    }

    private func settingsChanged() {
        guard Self.wanted == ears.isEmpty else { return }
        let space = NSWorkspace.shared.notificationCenter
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
        hear(NSWorkspace.didLaunchApplicationNotification) { $0.find() }
        hear(NSWorkspace.didTerminateApplicationNotification) { $0.drop(to: .off) }
        watchPage()
        find()
    }

    /// Whether its page is the one in front of you.
    private func watchPage() {
        guard !ears.isEmpty else { return }
        let now = AppModel.shared.notch.state
        let on = withObservationTracking { now.open && now.page == "flick" } onChange: { Task { @MainActor in self.watchPage() } }
        if on != showing { appeared(on) }
    }

    /// Looks for Flick, a few times over while it starts.
    func find() {
        guard Self.wanted, fd < 0 else { return }
        tries = 0
        round += 1
        guard Self.pretend || Self.running != nil else { stage = Self.url == nil ? .missing : .off; return }
        stage = .opening
        reach(round)
    }
    private func reach(_ mine: Int) {
        guard mine == round, fd < 0, Self.wanted else { return }
        if connect() { return }
        tries += 1
        guard tries < 5 else { stage = .old; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + [0.3, 0.6, 1.2, 2.4][tries - 1]) { [weak self] in self?.reach(mine) }
    }

    func turnOn() {
        guard Self.running == nil, let app = Self.url else { return find() }
        stage = .opening
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: quiet) { _, error in
            if error != nil { Task { @MainActor in self.drop(to: .off) } }
        }
    }
    func turnOff() {
        if stage == .on { send(["do": "quit"]) } else { Self.running?.terminate() }
    }

    // MARK: The line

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
        lines = LineReader()
        stage = .asking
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
            else { return drop(to: stage == .asking ? .refused : .off) }
        }
    }

    private func drop(to new: Stage) {
        // The source closes it when macOS gets round to it, which can take seconds. This is now.
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        source?.cancel()
        source = nil
        fd = -1
        round += 1
        rest?.cancel()
        rest = nil
        ends = nil
        level = 0
        state = FlickState()
        permission()
        stage = new == .off && Self.url == nil && !Self.pretend ? .missing : new
    }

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

    // MARK: What Flick says

    private func hear(_ d: [String: Any]) {
        if d["hello"] as? String == "flick" {
            stage = .on
            if !text.isEmpty { send(["do": "draft", "text": String(text.prefix(Self.longest)), "number": number]) }
            send(["do": "front", "on": showing])
        }
        guard stage == .on else { return }
        if let loud = d["level"] as? Double { level = loud }
        if let how = d["show"] as? String { show(toggling: how == "toggle") }
        if let new = d["state"] as? [String: Any] { took(FlickState(new)) }
    }

    private func took(_ new: FlickState) {
        let was = state
        if let box = new.box(holding: text, number: number) { settling = true; text = box; settling = false }
        guard new != was else { return }
        state = new
        if !new.call { level = 0 }
        permission()
        // Its work is done and you weren't looking.
        if was.working, !new.working, new.unread, !new.call, !showing, new.access.isEmpty {
            byItself = !AppModel.shared.notch.isOpen
            AppModel.shared.notch.showWhisper("flick", stays: false)
        }
        // Out of the way of what it is about to do.
        if !was.working, new.working, new.tuck, showing {
            // A quick one may already be done.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if let self, state.working, state.access.isEmpty, showing { AppModel.shared.notch.hide() } }
        }
        doze()
    }

    private func show(toggling: Bool) {
        let notch = AppModel.shared.notch
        if toggling, showing { notch.hide() } else { notch.select("flick", focusInput: true, keyboard: true) }
    }

    /// Asks for you, wherever you are. Return doesn't answer it: it may have been meant for something else.
    private func permission() {
        guard state.accessKey != asked || showing else { return }
        Alerts.clear("flick")
        asked = state.accessKey
        guard !asked.isEmpty, !showing else { return }
        let key = asked
        Alerts.card(.init(symbol: "hand.raised.fill", tint: .white, title: state.access, subtitle: "Flick is waiting for your answer",
                          actions: [.init(id: "deny", title: "Don’t allow"), .init(id: "allow", title: "Allow")], tag: "flick")) { [weak self] id in self?.answer(id == "allow", key: key) }
    }

    // MARK: What you do

    func appeared(_ on: Bool) {
        showing = on
        send(["do": "front", "on": on])
        if on { if !byItself { seen() }; permission() } else { (byItself, begun) = (false, false) }
        if !on, !text.isEmpty { send(["do": "draft", "text": String(text.prefix(Self.longest)), "number": number]) }
        doze()
    }
    /// It came down by itself, so you may not have read it yet.
    @ObservationIgnored private var byItself = false
    func seen() {
        byItself = false
        if showing, state.unread { act("seen") }
    }
    /// You're about to ask for something: Flick notes which app you're in. Once each time the page opens.
    @ObservationIgnored private var begun = false
    func begin() {
        let notch = AppModel.shared.notch
        guard showing, !begun, notch.owns(NSApp.keyWindow) else { return }
        begun = true
        act("opened")
        seen()
    }
    var canSend: Bool { stage == .on && state.canSubmit && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.attachment.isEmpty) }
    func submit() {
        guard canSend else { return }
        send(["do": "submit", "text": String(text.prefix(Self.longest)), "number": number])
    }
    func answer(_ allow: Bool, key: String) { send(["do": "answer", "key": key, "allow": allow]) }
    func act(_ what: String) { send(["do": what]) }

    // MARK: When it isn't used

    /// Quits Flick once it has sat unused for as long as you chose. Never, unless you ask.
    func doze() {
        rest?.cancel()
        rest = nil
        ends = stage == .on ? OnDemand.ends(after: Pref.int(Pref.flickUnused, 0), inUse: showing || state.working || state.call || state.paused || !state.access.isEmpty, from: .now) : nil
        guard let ends else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + ends.timeIntervalSinceNow, leeway: .seconds(20))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.turnOff() } }
        t.resume()
        rest = t
    }
}
