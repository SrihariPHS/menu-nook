import AppKit
import CoreAudio
import IOKit.ps
import NookCore
import SwiftUI

// What sits by the camera while the notch is closed: a timer, what's playing, the battery, a to-do
// that's nearly due. It can drip out of the camera as dots or pills, or widen the notch itself.

nonisolated enum LiveKind: String, Choice {
    case timer, video, music, charging, reminder, word, event, sound, sharing, files, copied, awake, question, unread, flick
    static let standard = "timer,video,charging,reminder,word,event,sound,sharing,flick"
    var label: String {
        switch self {
        case .timer: "Timers"
        case .reminder: "Reminders"
        case .word: "Words to remember"
        case .event: "Calendar"
        case .sound: "Headphones"
        case .sharing: "Clipboard sharing"
        case .files: "Files in the tray"
        case .copied: "What I copy"
        case .awake: "Keeping awake"
        case .question: "Questions to answer"
        case .video: "Floating video"
        case .unread: "Unread messages"
        case .flick: "What Flick is doing"
        default: rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .timer: "timer"
        case .video: "pip.fill"
        case .music: "music.note"
        case .charging: "bolt.fill"
        case .reminder: "bell.fill"
        case .word: "textformat.abc"
        case .event: "calendar"
        case .sound: "headphones"
        case .sharing: "arrow.triangle.2.circlepath"
        case .files: "tray.fill"
        case .copied: "doc.on.clipboard"
        case .awake: "cup.and.saucer.fill"
        case .question: "text.bubble.fill"
        case .unread: "message.fill"
        case .flick: "cursorarrow.rays"
        }
    }
    /// The question its switch answers.
    var asks: String {
        switch self {
        case .timer: "Show running timers"
        case .video: "Show the floating video"
        case .music: "Show what’s playing"
        case .charging: "Show the battery when I plug in, or when it’s low"
        case .reminder: "Show reminders that are nearly due"
        case .word: "Show words to remember"
        case .event: "Show what’s next on the calendar"
        case .sound: "Say when headphones connect"
        case .sharing: "Show while the clipboard is shared"
        case .files: "Show while there are files in the tray"
        case .copied: "Say when something is copied"
        case .awake: "Show while the Mac is kept awake"
        case .question: "Keep an unanswered question there"
        case .unread: "Show how many messages are unread"
        case .flick: "Show what Flick is doing"
        }
    }
    /// What a tool can show by the camera, for that tool's own settings.
    static func of(_ tool: String) -> [LiveKind] {
        switch tool {
        case "timer": [.timer]
        case "float": [.video]
        case "media": [.music, .sound]
        case "plan": [.reminder, .event, .word]
        case "clipboard": [.copied, .sharing]
        case "tray": [.files]
        case "awake": [.awake]
        case "stats": [.charging]
        case "speak": [.question]
        case "inbox": [.unread]
        case "flick": [.flick]
        default: []
        }
    }
    /// The tool it belongs to.
    @MainActor var tool: String { Strip.all.first { Self.of($0).contains(self) } ?? "float" }
    static func list(_ saved: String = Pref.string(Pref.liveKinds)) -> [LiveKind] {
        var seen = Set<LiveKind>()
        return Arrange.list(saved).compactMap(LiveKind.init).filter { seen.insert($0).inserted }
    }
}
nonisolated enum LiveShape: String, Choice {
    case dot, pill, notch
    var label: String { ["Dots", "Pills", "Part of the notch"][Self.allCases.firstIndex(of: self)!] }
    static var now: LiveShape { current(Pref.liveShape) }
}
nonisolated enum LiveSide: String, Choice {
    case right, left, below
    var label: String { rawValue.capitalized }
    var phrase: String { ["to the right", "to the left", "below the camera"][Self.allCases.firstIndex(of: self)!] }
    /// The kinds dragged to a side of their own; the rest go where Settings says.
    static func own(_ saved: String = Pref.string(Pref.liveSides)) -> [LiveKind: LiveSide] {
        Dictionary(Arrange.list(saved).compactMap { part in
            let bits = part.split(separator: ":").map(String.init)
            guard bits.count == 2, let kind = LiveKind(rawValue: bits[0]), let side = LiveSide(rawValue: bits[1]) else { return nil }
            return (kind, side)
        }, uniquingKeysWith: { $1 })
    }
    static func of(_ kind: LiveKind) -> LiveSide { own()[kind] ?? current(Pref.liveSide) }
    static func put(_ kind: LiveKind, _ side: LiveSide) {
        var all = own()
        all[kind] = side == current(Pref.liveSide) ? nil : side
        UserDefaults.standard.set(all.map { $0.key.rawValue + ":" + $0.value.rawValue }.sorted().joined(separator: ","), forKey: Pref.liveSides)
    }
}
/// What a dot that measures something shows.
nonisolated enum LiveDial: String, Choice {
    case both, ring, number, fill, icon
    var label: String { ["Ring and number", "Ring", "Number", "Filling up", "Icon"][Self.allCases.firstIndex(of: self)!] }
}
nonisolated enum LiveMorph: String, Choice {
    case drip, joined, pop, fade
    var label: String { ["Drip out", "Stay joined", "Pop", "Fade"][Self.allCases.firstIndex(of: self)!] }
}
nonisolated enum LiveTimers: String, Choice {
    case next, all, chosen
    var label: String { ["The next one", "All of them", "Ones I pick"][Self.allCases.firstIndex(of: self)!] }
}
nonisolated enum LiveCharge: String, Choice {
    case moment, always
    var label: String { self == .moment ? "When I plug in" : "Until it’s full" }
}
nonisolated enum LiveWords: String, Choice {
    case due, always
    var label: String { self == .due ? "When one is due" : "Always, one each hour" }
}
nonisolated enum LiveLead: String, Choice {
    case quarter = "15", half = "30", hour = "60"
    var label: String { ["15 min before", "30 min before", "1 hour before"][Self.allCases.firstIndex(of: self)!] }
}

struct LiveItem: Identifiable, Equatable {
    var id: String
    var kind: LiveKind
    /// All of it, for when there is room.
    var title: String
    /// A word or two.
    var text = ""
    var symbol: String
    var level: Double?
    var timer: NookTimer?
    var plan: UUID?
    var paused = false
    /// The call it joins.
    var link: URL?
    /// Something was just hidden, and this puts it back.
    var undo = false

    /// What its button does.
    var action: (name: String, symbol: String)? {
        if undo { return ("Undo", "arrow.uturn.backward") }
        return switch kind {
        case .flick: paused ? ("Open", "arrow.up.right") : ("Stop", "stop.fill")
        case .timer, .video, .music: paused ? ("Resume", "play.fill") : ("Pause", "pause.fill")
        case .reminder: ("Done", "checkmark")
        case .word: ("Got it", "checkmark")
        case .awake: ("Let it sleep", "moon.zzz.fill")
        case .sharing: ("Stop sharing", "stop.fill")
        case .question: ("Answer", "arrow.up.right")
        case .event: link == nil ? nil : ("Join", "video.fill")
        case .charging, .sound, .files, .copied, .unread: nil
        }
    }
    static func == (a: LiveItem, b: LiveItem) -> Bool {
        a.id == b.id && a.title == b.title && a.text == b.text && a.symbol == b.symbol && a.level == b.level && a.timer == b.timer && a.paused == b.paused && a.link == b.link
    }
}

/// Knows what is going on. Everything here is told to Nook: no polling, and one timer for the next
/// moment anything changes by itself.
@Observable
final class LiveCenter {
    static let shared = LiveCenter()
    private(set) var items: [LiveItem] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var tick: DispatchSourceTimer?
    @ObservationIgnored private var prefs: [String] = []
    @ObservationIgnored private var music: [MusicApp: LiveItem] = [:]
    @ObservationIgnored private var ears: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var power: CFRunLoopSource?
    @ObservationIgnored private var battery: (percent: Int?, onBattery: Bool) = (nil, true)
    @ObservationIgnored private var chargeUntil = Date.distantPast
    @ObservationIgnored private var low: Int?
    @ObservationIgnored private var output: (id: AudioObjectID, until: Date)?
    @ObservationIgnored private lazy var swapped: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.soundMoved() } }
    @ObservationIgnored private var newest: (id: UUID, at: Date)?
    @ObservationIgnored private var copiedUntil = Date.distantPast
    @ObservationIgnored private var hidden: (what: LiveItem, until: Date, back: () -> Void)?

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        settingsChanged()
    }

    private func settingsChanged() {
        let now = [Pref.notchActivity, Pref.floatShow].map { Pref.bool($0) ? "1" : "0" }
            + [Pref.liveKinds, Pref.liveSides, Pref.liveSide, Pref.liveTimers, Pref.livePicks, Pref.liveSkips, Pref.liveCharge, Pref.liveWords, Pref.liveLead, Pref.musicPlayer].map(Pref.string)
        guard now != prefs else { return }
        prefs = now
        let on = Pref.bool(Pref.notchActivity) ? Set(LiveKind.list()) : []
        listen(to: on.contains(.music))
        watchPower(on.contains(.charging))
        watchSound(on.contains(.sound))
        if !on.contains(.copied) { newest = nil }
        watchUnread(on.contains(.unread))
        rebuild()
    }

    private func rebuild() {
        turn += 1
        let mine = turn
        let (new, next) = withObservationTracking { make(.now) } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.turn == mine else { return }
                self.rebuild()
            }
        }
        if new != items { items = new }
        tick?.cancel()
        tick = nil
        guard let next else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(0.5, next.timeIntervalSinceNow), leeway: .seconds(2))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.rebuild() } }
        t.resume()
        tick = t
    }

    /// Everything to show now, and when that next changes by itself.
    private func make(_ now: Date) -> ([LiveItem], Date?) {
        guard Pref.bool(Pref.notchActivity) else { return ([], nil) }
        let model = AppModel.shared
        var out: [LiveItem] = [], next: [Date] = []
        for kind in LiveKind.list() {
            switch kind {
            case .timer:
                guard let tool = model.tool("timer") as? TimerTool else { continue }
                let mine = tool.timers.filter { $0.owner == nil && $0.state != .finished }
                // Your choice in Settings, with the ones you picked by hand added and the ones you hid left out.
                let picks = Self.picks, skips = Self.skips, soonest = mine.filter { !skips.contains($0.id.uuidString) && $0.endDate != nil }.min { $0.endDate! < $1.endDate! } ?? mine.last { !skips.contains($0.id.uuidString) }
                let shown = mine.filter { timer in
                    let id = timer.id.uuidString
                    guard !skips.contains(id) else { return false }
                    return switch LiveTimers.current(Pref.liveTimers) {
                    case .next: timer.id == soonest?.id || picks.contains(id)
                    case .all: true
                    case .chosen: picks.contains(id)
                    }
                }.sorted { ($0.endDate ?? .distantFuture) < ($1.endDate ?? .distantFuture) }
                out += shown.map { timer in
                    let plain = timer.name.isEmpty ? "Timer" : timer.name, study = timer.study
                    return LiveItem(id: timer.id.uuidString, kind: kind, title: study.map { ($0.resting ? "Break" : "Studying") + (timer.name.isEmpty ? "" : ", " + timer.name) } ?? plain,
                                    symbol: study.map { $0.resting ? "cup.and.saucer.fill" : "graduationcap.fill" } ?? "timer", timer: timer, paused: timer.state == .paused)
                }
            case .video:
                guard Pref.bool(Pref.floatShow), let video = (model.tool("float") as? FloatTool)?.activeVideo else { continue }
                let paused = video.video.paused
                out.append(LiveItem(id: "video", kind: kind, title: video.state.title.isEmpty ? "Floating video" : video.state.title, text: paused ? "Paused" : "Playing", symbol: "pip.fill", paused: paused))
            case .music:
                if let playing = MusicApp.used.compactMap({ music[$0] }).first { out.append(playing) }
            case .charging:
                guard let percent = battery.percent else { continue }
                if let low { out.append(LiveItem(id: "battery", kind: kind, title: "Battery at \(low)%", text: "\(low)%", symbol: "battery.25percent", level: Double(low) / 100)) }
                else if !battery.onBattery, LiveCharge.current(Pref.liveCharge) == .always && percent < 100 || now < chargeUntil {
                    out.append(LiveItem(id: "battery", kind: kind, title: percent >= 100 ? "Fully charged" : "Plugged in, \(percent)%", text: "\(percent)%", symbol: "bolt.fill", level: Double(percent) / 100))
                }
                if now < chargeUntil { next.append(chargeUntil) }
            case .reminder:
                guard let plan = model.tool("plan") as? PlanTool else { continue }
                let lead = (Double(Pref.string(Pref.liveLead)) ?? 30) * 60
                for item in plan.items where item.kind == .todo && !item.isDone {
                    guard let at = item.remindAt, at > now - 3600 else { continue }
                    guard at - lead <= now else { next.append(at - lead); continue }
                    let left = at.timeIntervalSince(now), minutes = Int((left / 60).rounded(.up))
                    out.append(LiveItem(id: item.id.uuidString, kind: kind, title: item.title, text: left > 0 ? "\(minutes) min" : "Now", symbol: left > 0 ? "bell.fill" : "bell.badge.fill", plan: item.id))
                    next.append(left > 0 ? at - Double(minutes - 1) * 60 : at + 3600)
                }
            case .word:
                guard let plan = model.tool("plan") as? PlanTool else { continue }
                let learning = plan.items.filter { $0.kind == .note && $0.remember != nil }
                let due = learning.filter { ($0.remindAt ?? .distantFuture) <= now }.min { $0.remindAt! < $1.remindAt! }
                if LiveWords.current(Pref.liveWords) == .always, !learning.isEmpty {
                    let hour = Int(now.timeIntervalSince1970 / 3600)
                    next.append(Date(timeIntervalSince1970: Double(hour + 1) * 3600))
                    let item = due ?? learning.sorted { $0.created < $1.created }[hour % learning.count]
                    out.append(word(item))
                } else if let due { out.append(word(due)) }
                next += learning.compactMap(\.remindAt).filter { $0 > now }
            case .event:
                guard let plan = model.tool("plan") as? PlanTool else { continue }
                let lead = (Double(Pref.string(Pref.liveLead)) ?? 30) * 60
                for event in plan.links.agenda where event.start > now - 600 {
                    guard event.start - lead <= now else { next.append(event.start - lead); continue }
                    let left = event.start.timeIntervalSince(now), minutes = Int((left / 60).rounded(.up))
                    out.append(LiveItem(id: "event" + event.id, kind: kind, title: event.title, text: left > 0 ? "\(minutes) min" : "Now", symbol: event.join == nil ? "calendar" : "video.fill", link: event.join))
                    next.append(left > 0 ? event.start - Double(minutes - 1) * 60 : event.start + 600)
                }
            case .sound:
                guard let output, now < output.until else { continue }
                let (name, symbol) = Sound.describe(output.id)
                out.append(LiveItem(id: "sound", kind: kind, title: "Sound plays on \(name)", text: name, symbol: symbol))
                next.append(output.until)
            case .sharing:
                guard ClipSession.shared.connected || SyncHost.shared.anyoneHere else { continue }
                out.append(LiveItem(id: "sharing", kind: kind, title: "Sharing the clipboard", text: "Sharing", symbol: kind.symbol))
            case .files:
                let count = model.notch.tray.items.files.count
                guard count > 0 else { continue }
                out.append(LiveItem(id: "files", kind: kind, title: count == 1 ? "1 file in the tray" : "\(count) files in the tray", text: count == 1 ? "1 file" : "\(count) files", symbol: kind.symbol))
            case .copied:
                guard let tool = model.tool("clipboard") as? ClipboardTool, tool.showsTile else { continue }
                let clip = tool.history.clips.max { $0.last < $1.last }
                // What was already there isn't news.
                if let clip, newest?.id != clip.id || newest?.at != clip.last {
                    if newest != nil { copiedUntil = now + 3 }
                    newest = (clip.id, clip.last)
                }
                guard let clip, now < copiedUntil else { continue }
                out.append(LiveItem(id: "copied", kind: kind, title: clip.title, text: "Copied", symbol: kind.symbol))
                next.append(copiedUntil)
            case .awake:
                guard let tool = model.tool("awake") as? AwakeTool, tool.reason != nil else { continue }
                out.append(LiveItem(id: "awake", kind: kind, title: "Keeping this Mac awake", text: tool.badge == "auto" ? "" : tool.badge ?? "", symbol: "cup.and.heat.waves.fill"))
            case .question:
                guard let waiting = (model.tool("speak") as? SpeakTool)?.waiting, now < waiting.until else { continue }
                out.append(LiveItem(id: "question", kind: kind, title: waiting.prompt.text, text: "Question", symbol: kind.symbol))
                next.append(waiting.until)
            case .unread:
                // Messages' own count, when Nook may read it, is right up to the second; its badge is the same number.
                let count = Badges.shared.chats
                guard count > 0 else { continue }
                let from = Badges.chat.filter { Badges.shared.apps[$0] != nil }, name = from.count == 1 ? NSRunningApplication.runningApplications(withBundleIdentifier: from[0]).first?.localizedName : nil
                out.append(LiveItem(id: "unread", kind: kind, title: "\(count) unread" + (name.map { " in " + $0 } ?? ""), text: "\(count)", symbol: kind.symbol))
            case .flick:
                // `paused` here means there is nothing to stop, only something to look at.
                let link = FlickLink.shared, s = link.state
                guard link.stage == .on, s.active, !FlickPill.shared.out else { continue }
                let waits = !s.access.isEmpty, going = s.working || s.call
                let title = waits ? s.access : going ? "Flick: " + s.phase : s.paused ? "Flick is paused" : s.failed ? "Flick couldn’t finish" : "Flick has finished"
                out.append(LiveItem(id: "flick", kind: kind, title: title, text: waits ? "Allow?" : s.working ? "Working" : s.call ? (s.muted ? "Muted" : "Listening") : s.paused ? "Paused" : "Done",
                                    symbol: waits ? "hand.raised.fill" : s.call && !s.working ? (s.muted ? "mic.slash.fill" : "mic.fill") : going ? kind.symbol : s.paused ? "pause.fill" : s.failed ? "exclamationmark.triangle.fill" : "checkmark", paused: waits || !going))
            }
        }
        if let hidden, now < hidden.until {
            out.append(hidden.what)
            next.append(hidden.until)
        }
        return (out, next.filter { $0 > now }.min())
    }
    private func word(_ item: PlanItem) -> LiveItem {
        LiveItem(id: item.id.uuidString, kind: .word, title: item.title, text: String(item.title.prefix { $0 != ":" && $0 != "-" }).trimmingCharacters(in: .whitespaces), symbol: "textformat.abc", plan: item.id)
    }

    // MARK: Timers you picked

    static var picks: Set<String> { Set(Arrange.list(Pref.string(Pref.livePicks))) }
    static func shows(_ timer: NookTimer) -> Bool { shared.items.contains { $0.id == timer.id.uuidString } }
    static var skips: Set<String> { Set(Arrange.list(Pref.string(Pref.liveSkips))) }
    /// Showing or hiding one by hand is about that one. What other timers do stays as you set it.
    static func pick(_ timer: NookTimer, _ on: Bool) {
        let d = UserDefaults.standard, timers = (AppModel.shared.tool("timer") as? TimerTool)?.timers.map(\.id.uuidString) ?? []
        var picks = picks, skips = skips
        if on { picks.insert(timer.id.uuidString); skips.remove(timer.id.uuidString) } else { picks.remove(timer.id.uuidString); skips.insert(timer.id.uuidString) }
        // Timers long gone are dropped here.
        d.set(timers.filter(picks.contains).joined(separator: ","), forKey: Pref.livePicks)
        d.set(timers.filter(skips.contains).joined(separator: ","), forKey: Pref.liveSkips)
        if on, !LiveKind.list().contains(.timer) { d.set((["timer"] + LiveKind.list().map(\.rawValue)).joined(separator: ","), forKey: Pref.liveKinds) }
    }

    // MARK: Music

    private func listen(to on: Bool) {
        guard on != !ears.isEmpty else { return }
        guard on else {
            ears.forEach { $0.0.removeObserver($0.1) }
            ears = []
            music = [:]
            return
        }
        let all = DistributedNotificationCenter.default(), space = NSWorkspace.shared.notificationCenter
        for app in MusicApp.allCases {
            ears.append((all, all.addObserver(forName: app.notification, object: nil, queue: .main) { [weak self] note in
                let info = note.userInfo, state = info?["Player State"] as? String, name = info?["Name"] as? String, artist = info?["Artist"] as? String
                MainActor.assumeIsolated { self?.heard(app, state, name, artist) }
            }))
            if let process = app.process {
                let id = app.bundleID, pid = process.processIdentifier
                Task { if let now = await MusicApp.playing(id, pid: pid), music[app] == nil { heard(app, now.state, now.track, now.artist) } }
            }
        }
        ears.append((space, space.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let app = MusicApp.allCases.first(where: { $0.bundleID == id }) { self?.heard(app, nil, nil, nil) } }
        }))
    }
    private func heard(_ app: MusicApp, _ state: String?, _ name: String?, _ artist: String?) {
        guard !ears.isEmpty else { return }
        // Paused music leaves: what stays by the camera is what is going on.
        music[app] = state?.lowercased() == "playing" && name?.isEmpty == false
            ? LiveItem(id: "music", kind: .music, title: [name, artist].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", "), text: name ?? "", symbol: app.symbol) : nil
        rebuild()
    }

    // MARK: Battery

    private func watchPower(_ on: Bool) {
        guard on != (power != nil) else { return }
        if let power { CFRunLoopRemoveSource(CFRunLoopGetMain(), power, .commonModes); self.power = nil; low = nil; return }
        battery = Power.read()
        let source = IOPSNotificationCreateRunLoopSource({ _ in DispatchQueue.main.async { LiveCenter.shared.powerChanged(Power.read()) } }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        power = source
    }
    func powerChanged(_ new: (percent: Int?, onBattery: Bool)) {
        let old = battery
        guard new.percent != old.percent || new.onBattery != old.onBattery else { return }
        battery = new
        if old.onBattery, !new.onBattery { chargeUntil = .now + 6 }
        if new.onBattery { chargeUntil = .distantPast }
        // Said once as it passes each mark, not all the way down.
        low = nil
        if new.onBattery, let was = old.percent, let now = new.percent, let mark = [20, 10, 5].first(where: { was > $0 && now <= $0 }) {
            low = min(mark, now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.low = nil; self?.rebuild() }
        }
        rebuild()
    }

    // MARK: Unread messages

    @ObservationIgnored private var unreadEars: [NSObjectProtocol] = []
    /// macOS doesn't say when a Dock badge changes. Switching apps is when you'd look, so that's when Nook does.
    private func watchUnread(_ on: Bool) {
        guard on != !unreadEars.isEmpty else { return }
        let space = NSWorkspace.shared.notificationCenter
        unreadEars.forEach(space.removeObserver)
        unreadEars = []
        ChatHistory.shared.watch(on)
        guard on else { return }
        Badges.shared.look()
        unreadEars = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.screensDidWakeNotification].map {
            space.addObserver(forName: $0, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Badges.shared.look() } }
        }
    }

    // MARK: Headphones and speakers

    private static var outputAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private func watchSound(_ on: Bool) {
        guard on != (output != nil) else { return }
        let system = AudioObjectID(kAudioObjectSystemObject)
        if on {
            output = (Sound.output, .distantPast)
            AudioObjectAddPropertyListenerBlock(system, &Self.outputAddress, .main, swapped)
        } else {
            output = nil
            AudioObjectRemovePropertyListenerBlock(system, &Self.outputAddress, .main, swapped)
        }
    }
    /// Sound went somewhere else: say where for a few seconds.
    func soundMoved(to device: AudioObjectID = Sound.output) {
        guard let was = output, was.id != device, device != kAudioObjectUnknown else { return }
        output = (device, .now + 5)
        rebuild()
    }

    // MARK: Doing things

    func act(_ item: LiveItem) {
        let model = AppModel.shared
        if item.undo { let back = hidden?.back; hidden = nil; back?(); return rebuild() }
        switch item.kind {
        case .timer:
            guard let tool = model.tool("timer") as? TimerTool, let now = tool.timers.first(where: { $0.id == item.timer?.id }) else { return }
            now.state == .paused ? tool.resume(now.id) : tool.pause(now.id)
        case .video: (model.tool("float") as? FloatTool)?.activeVideo?.togglePlay()
        case .music:
            guard let app = MusicApp.used.first(where: { music[$0] != nil }), let process = app.process, let url = process.bundleURL else { return }
            let pid = process.processIdentifier
            Task.detached(priority: .userInitiated) { _ = MusicApp.send(.play, url: url, pid: pid) }
        case .reminder: if let id = item.plan { (model.tool("plan") as? PlanTool)?.toggleDone(id) }
        case .word: if let id = item.plan { (model.tool("plan") as? PlanTool)?.revised(id) }
        case .awake: (model.tool("awake") as? AwakeTool)?.toggle()
        case .sharing: ClipSession.shared.stop(); SyncHost.shared.turn(false)
        case .question: (model.tool("speak") as? SpeakTool)?.answerWaiting()
        case .flick: item.paused ? open(item) : FlickLink.shared.act(FlickLink.shared.state.working ? "stop" : "hangup")
        case .event: if let link = item.link { PlanLinks.join(link) }
        case .charging, .sound, .files, .copied, .unread: break
        }
    }

    /// Opens the page it belongs to.
    func open(_ item: LiveItem) {
        if item.undo || item.kind == .question { return act(item) }
        AppModel.shared.notch.select(Self.page(of: item))
    }

    /// Its page, turned to the right part of it.
    static func page(of item: LiveItem) -> String {
        let plan = AppModel.shared.tool("plan") as? PlanTool
        switch item.kind {
        case .timer: return "timer"
        case .video: return "float"
        case .music, .sound: return "media"
        case .charging: return Pref.bool(Pref.statsShow) ? "stats" : "home"
        case .awake: return "awake"
        case .question: return "ask"
        case .sharing, .copied: return "clipboard"
        case .files: return "tray"
        case .flick: return "flick"
        case .unread: UserDefaults.standard.set("chats", forKey: Pref.inboxTab); return "inbox"
        case .event: return "plan"
        case .reminder, .word:
            plan?.show(item.kind == .word ? .note : .todo)
            if plan?.expanded != item.plan { plan?.expanded = item.plan }
            return "plan"
        }
    }

    static func hide(_ kind: LiveKind) { set(kind, false) }
    static func shows(_ kind: LiveKind) -> Bool { Pref.bool(Pref.notchActivity) && LiveKind.list().contains(kind) }
    static func set(_ kind: LiveKind, _ on: Bool) {
        let list = LiveKind.list(), d = UserDefaults.standard
        if on != list.contains(kind) { d.set((on ? list + [kind] : list.filter { $0 != kind }).map(\.rawValue).joined(separator: ","), forKey: Pref.liveKinds) }
        if on { d.set(true, forKey: Pref.notchActivity) }
    }

    /// Hides one from where it is, and offers it back for a few seconds. One timer of several goes by
    /// itself; a question is skipped, and the next one will still show.
    func dismiss(_ item: LiveItem) {
        guard !item.undo else { hidden = nil; return rebuild() }
        if item.kind == .question { (AppModel.shared.tool("speak") as? SpeakTool)?.skipWaiting(); return }
        let d = UserDefaults.standard, keys = [Pref.liveKinds, Pref.liveSkips, Pref.livePicks], was = keys.map(Pref.string)
        let one = item.timer.flatMap { timer in items.count { $0.kind == .timer } > 1 ? timer : nil }
        var note = LiveItem(id: "undo", kind: item.kind, title: one.map { "\($0.name.isEmpty ? "Timer" : $0.name) hidden" } ?? "\(item.kind.label) hidden", symbol: "eye.slash.fill")
        note.undo = true
        hidden = (note, .now + 7, { for (key, value) in zip(keys, was) { d.set(value, forKey: key) } })
        if let one { Self.pick(one, false) } else { Self.hide(item.kind) }
        rebuild()
    }

    // MARK: From the command line

    static let usage = "Usage: nook live [list|show <kind>|hide <kind>|shape dot|pill|notch|island notch|dip|pill|dynamic|dot|always|activity|never|lock|unlock|center|still|standard|quick|<-100…100>|side right|left|below [kind]|timers next|all|chosen|dial both|ring|number|fill|icon|morph drip|joined|pop|fade|on|off]\nKinds: " + LiveKind.allCases.map(\.rawValue).joined(separator: ", ")
    static func valid(_ cmd: NookCommand) -> Bool {
        let arg = cmd.args.first ?? ""
        return switch cmd.action {
        case "on", "off": true
        case "show", "hide": LiveKind(rawValue: arg) != nil
        case "shape": LiveShape(rawValue: arg) != nil
        case "island": IslandForm(rawValue: arg) != nil || ["always", "activity", "never", "lock", "unlock", "center", "still", "standard", "quick"].contains(arg) || Int(arg).map { (-100...100).contains($0) } == true
        case "side": LiveSide(rawValue: arg) != nil && (cmd.args.count < 2 || LiveKind(rawValue: cmd.args[1]) != nil)
        case "timers": LiveTimers(rawValue: arg) != nil
        case "dial": LiveDial(rawValue: arg) != nil
        case "morph": LiveMorph(rawValue: arg) != nil
        default: false
        }
    }
    static func perform(_ cmd: NookCommand) {
        guard valid(cmd) else { return }
        let d = UserDefaults.standard, arg = cmd.args.first ?? ""
        switch cmd.action {
        case "on", "off": d.set(cmd.action == "on", forKey: Pref.notchActivity)
        case "show": LiveKind(rawValue: arg).map { set($0, true) }
        case "hide": LiveKind(rawValue: arg).map(hide)
        case "shape": d.set(arg, forKey: Pref.liveShape)
        case "island":
            if let form = IslandForm(rawValue: arg) { form.select() }
            else if ["lock", "unlock"].contains(arg) { d.set(arg == "lock", forKey: Pref.islandLocked) }
            else if ["still", "standard", "quick"].contains(arg) { d.set(arg, forKey: Pref.islandMotion) }
            else if let percent = Int(arg == "center" ? "0" : arg) { d.set(Double(percent) / 100, forKey: Pref.islandPosition) }
            else { d.set(arg, forKey: Pref.island) }
        case "side":
            // "side left" moves them all, "side left video" one kind.
            if let kind = cmd.args.dropFirst().first.flatMap(LiveKind.init), let side = LiveSide(rawValue: arg) { LiveSide.put(kind, side) }
            else { d.set(arg, forKey: Pref.liveSide); d.removeObject(forKey: Pref.liveSides) }
        case "timers": d.set(arg, forKey: Pref.liveTimers)
        case "dial": d.set(arg, forKey: Pref.liveDial)
        case "morph": d.set(arg, forKey: Pref.liveMorph)
        default: break
        }
    }
}

/// Where the Mac's sound goes.
enum Sound {
    static var output: AudioObjectID { read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(kAudioObjectUnknown)) }

    static func describe(_ device: AudioObjectID) -> (name: String, symbol: String) {
        let raw: Unmanaged<CFString>? = read(device, kAudioObjectPropertyName, nil)
        let name = raw.map { $0.takeRetainedValue() as String } ?? "Speakers"
        let way: UInt32 = read(device, kAudioDevicePropertyTransportType, 0)
        let symbol = switch true {
        case name.contains("AirPods Max"): "airpodsmax"
        case name.contains("AirPods Pro"): "airpodspro"
        case name.contains("AirPods"): "airpods.gen3"
        case way == kAudioDeviceTransportTypeBuiltIn && !name.contains("eadphone"): "speaker.wave.2.fill"
        case way == kAudioDeviceTransportTypeHDMI, way == kAudioDeviceTransportTypeDisplayPort: "tv"
        case way == kAudioDeviceTransportTypeAirPlay: "airplay.audio"
        default: "headphones"
        }
        return (name, symbol)
    }
    private static func read<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ none: T) -> T {
        var value = none, size = UInt32(MemoryLayout<T>.size)
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : none
    }
}

// MARK: - Drawing

/// A drop leaving the camera's edge. The neck behind it thins as it goes and lets go just before
/// it settles. `near` is how far its near side is from the edge, `size` is across and along.
nonisolated private struct DripShape: Shape {
    var near: CGFloat, along: CGFloat, lateral: CGFloat, neck: CGFloat
    /// What the neck holds on to: the camera, or the drop before it.
    var base: CGFloat = 0
    let side: LiveSide, wall: CGPoint

    // Not animatable itself: `Drop` works out every frame, and a second spring here would lag behind it.

    /// `n` out from the edge, `t` along it.
    private func at(_ n: CGFloat, _ t: CGFloat) -> CGPoint {
        switch side {
        case .right: CGPoint(x: wall.x + n, y: wall.y + t)
        case .left: CGPoint(x: wall.x - n, y: wall.y + t)
        case .below: CGPoint(x: wall.x + t, y: wall.y + n)
        }
    }

    func path(in rect: CGRect) -> Path {
        let a = at(near, -lateral / 2), b = at(near + along, lateral / 2), r = min(along, lateral) / 2
        var p = Path(roundedRect: CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)), cornerRadius: r, style: .continuous)
        let reach = r * 2.2, gap = near - base, k = max(0, min(1, 1 - gap / reach)) * neck
        if k > 0.02, gap > -r {
            // Both ends meet their circle at a tangent. The camera's edge is flat, so there it flares.
            let angle = 0.25 + 0.95 * k, dip = r * (1 - cos(angle)), ct = r * sin(angle), pinch = r * (base > 0 ? 0.62 : 0.92) * pow(k, 0.8)
            let foot = base > 0 ? ct : r * (0.4 + 0.5 * k), from = base > 0 ? base - dip : 0, root = from - (base > 0 ? r * 0.3 : 3)
            let middle = base > 0 ? (from + near + dip) / 2 : near * 0.45
            var q = Path()
            q.move(to: at(root, -foot))
            q.addLine(to: at(from, -foot))
            q.addQuadCurve(to: at(near + dip, -ct), control: at(middle, -pinch))
            q.addLine(to: at(near + dip, ct))
            q.addQuadCurve(to: at(from, foot), control: at(middle, pinch))
            q.addLine(to: at(root, foot))
            q.closeSubpath()
            p = p.union(q)
        }
        return p
    }
}

/// One thing by the camera, anywhere from inside it (0) to its place (1).
private struct Drop<Content: View>: View, Animatable {
    var out: CGFloat, start: CGFloat, width: CGFloat, lane: CGFloat
    let size: CGFloat, side: LiveSide, wall: CGPoint, morph: LiveMorph, first: Bool
    /// The pointer is on it.
    let over: Bool
    /// The whole view it is placed in.
    let room: CGSize
    let hover: @MainActor (Bool) -> Void
    let content: Content

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(out, start), .init(width, lane)) }
        set { (out, start, width, lane) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }

    var body: some View {
        let below = side == .below
        // It leaves as a drop, and only then stretches to whatever it has to say.
        let travels = morph == .drip || morph == .joined, pops = morph == .pop
        let wide = travels ? size + (width - size) * max(0, min(1, (out - 0.5) / 0.5)) : width
        let near = travels ? -(size + 4) + (start + size + 4) * out : start
        let edge = below ? CGPoint(x: wall.x + lane, y: wall.y) : wall
        let mid = below ? CGPoint(x: edge.x, y: edge.y + near + size / 2) : CGPoint(x: edge.x + (side == .right ? 1 : -1) * (near + wide / 2), y: edge.y)
        let shape = DripShape(near: near, along: below ? size : wide, lateral: below ? wide : size, neck: morph == .joined ? 1 : morph == .drip ? max(0, min(1, (0.965 - out) * 4.5)) : 0,
                              base: morph == .joined && !first && !below ? max(0, start - LiveRowView.gap) * max(0, min(1, out)) : 0, side: side, wall: edge)
        ZStack(alignment: .topLeading) {
            shape.fill(.black).allowsHitTesting(false)
            content
                .frame(width: wide, height: size).clipped()
                .contentShape(.capsule)
                .notchHover(hover)
                .opacity(travels ? max(0, min(1, (out - 0.45) / 0.4)) : 1)
                .position(mid)
        }
        // It swells under the pointer, so you know it is yours before it has opened out.
        .scaleEffect((pops ? 0.35 + 0.65 * max(0, out) : 1) * (over && Motion.moves ? 1 + 2.4 / max(size, wide) : 1), anchor: UnitPoint(x: mid.x / max(1, room.width), y: mid.y / max(1, room.height)))
        .opacity(travels ? 1 : max(0, min(1, pops ? out * 2.5 : out)))
    }
}

@Observable
final class LiveRowModel {
    struct Entry: Identifiable { var item: LiveItem; var out = false; var id: String { item.id } }
    var entries: [Entry] = []
    var hovered: String?
    var room: CGFloat = 400
    @ObservationIgnored private var gone: DispatchWorkItem?
    @ObservationIgnored private var staying = Set<String>()

    func show(_ items: [LiveItem]) {
        staying = Set(items.map(\.id))
        let known = Set(entries.map(\.id))
        for item in items { if let i = entries.firstIndex(where: { $0.id == item.id }), entries[i].item != item { withAnimation(Motion.page) { entries[i].item = item } } }
        let fresh = items.filter { !known.contains($0.id) }
        if !fresh.isEmpty { entries += fresh.map { Entry(item: $0) } }
        let order = items.map(\.id), leaving = entries.filter { !staying.contains($0.id) }
        withAnimation(Motion.spring(0.5, bounce: 0.12)) {
            for i in entries.indices where !staying.contains(entries[i].id) { entries[i].out = false }
            entries = order.compactMap { id in entries.first { $0.id == id } } + entries.filter { !staying.contains($0.id) }
        }
        if let hovered, !staying.contains(hovered) { self.hovered = nil }
        // New ones come out once they have been drawn inside the camera, one after another.
        DispatchQueue.main.async { [self] in
            for (n, i) in entries.indices.filter({ staying.contains(entries[$0].id) && !entries[$0].out }).enumerated() {
                withAnimation(Motion.spring(0.78, bounce: 0.26).delay(0.1 * Double(n))) { entries[i].out = true }
            }
        }
        gone?.cancel()
        guard !leaving.isEmpty else { return }
        let work = DispatchWorkItem { [self] in entries.removeAll { !$0.out && !staying.contains($0.id) } }
        gone = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }
}

/// The row itself. `wall` is the camera's edge, in this view.
struct LiveRowView: View {
    let model: LiveRowModel
    let shape: LiveShape, side: LiveSide
    let size: CGFloat, wall: CGPoint
    var preview = false
    @AppStorage(Pref.liveMorph) private var morph = LiveMorph.drip.rawValue
    @State private var space = CGSize.zero

    /// `clear` is the extra the first keeps from the camera, so it reads as its own drop.
    static let gap: CGFloat = 6, clear: CGFloat = 5

    /// What is out, how wide each is and where it starts.
    static func layout(_ model: LiveRowModel, shape: LiveShape, size: CGFloat) -> (shown: [LiveItem], widths: [CGFloat], starts: [CGFloat]) {
        let shown = model.entries.filter(\.out).map(\.item)
        let wanted = shown.map { $0.id == model.hovered || $0.undo ? LiveFace.width($0, size, full: true) : shape == .pill ? LiveFace.width($0, size, full: false) : size }
        let widths = LiveRow.fit(wanted, dot: size, gap: gap, room: model.room - clear)
        return (shown, widths, LiveRow.starts(widths, gap: gap))
    }

    var body: some View {
        let (shown, widths, starts) = Self.layout(model, shape: shape, size: size), held = LiveHand.shared.item?.id
        let morph = Motion.moves ? LiveMorph(rawValue: morph) ?? .drip : .fade, clear = morph == .joined ? 2 : Self.clear
        let total = widths.reduce(-Self.gap) { $0 + $1 + Self.gap }
        ZStack(alignment: .topLeading) {
            ForEach(model.entries) { entry in
                let i = shown.firstIndex { $0.id == entry.id }, fits = i.map { $0 < widths.count } ?? false
                let width = fits ? widths[i!] : size, over = model.hovered == entry.id, full = over || entry.item.undo
                Drop(out: fits ? 1 : 0, start: clear + (side == .below || !fits ? Self.gap : starts[i!]), width: width,
                     lane: side == .below && fits ? starts[i!] - Self.gap + width / 2 - total / 2 : 0, size: size, side: side, wall: wall, morph: morph, first: (i ?? 0) == 0, over: over, room: space,
                     hover: { inside in
                         guard !preview, LiveHand.shared.item == nil else { return }
                         withAnimation(Motion.spring(0.38, bounce: 0.18)) { model.hovered = inside ? entry.id : model.hovered == entry.id ? nil : model.hovered }
                     },
                     content: LiveFace(item: entry.item, size: size, wide: width > size + 8, full: full && width > size + 8, preview: preview))
                    // In your hand, its place is kept but it isn't drawn twice.
                    .opacity(entry.id == held && !preview ? 0 : 1).animation(nil, value: held)
                    .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { _ in if !preview { LiveHand.shared.take(entry.item) } })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self, of: \.size) { space = $0 }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// What a dot or a pill shows.
struct LiveFace: View {
    let item: LiveItem
    let size: CGFloat
    let wide: Bool, full: Bool
    var preview = false
    @AppStorage(Pref.liveDial) private var chosen = LiveDial.both.rawValue
    @AppStorage(Pref.liveColour) private var colour = true

    /// Long words are cut short rather than left to run along the menu bar.
    static func width(_ item: LiveItem, _ size: CGFloat, full: Bool) -> CGFloat {
        func words(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width) }
        let clock: CGFloat = item.timer.map { $0.remaining(at: .now) >= 3600 ? 54 : ProcessInfo.processInfo.isLowPowerModeEnabled ? 28 : 38 } ?? 0
        let text = full ? words(item.title) + (item.timer == nil ? 0 : clock + 7) + ([.reminder, .event].contains(item.kind) ? words(item.text) + 7 : 0) : max(clock, words(item.text))
        guard text > 0 else { return size }
        return min(full ? 280 : 150, size + text + 13) + (full ? (item.action != nil ? size : 0) + (item.undo ? 0 : size - 6) : 0)
    }

    var body: some View {
        HStack(spacing: 0) {
            glyph.frame(width: size, height: size)
            if wide {
                HStack(spacing: 7) {
                    if full || item.timer == nil { Text(full ? item.title : item.text).lineLimit(1).truncationMode(.tail) }
                    if let timer = item.timer { CountdownLabel(timer: timer, compact: true, preview: preview) { _, label in Text(label).monospacedDigit().fixedSize() }.opacity(item.paused ? 0.6 : 1) }
                    if full, [.reminder, .event].contains(item.kind) { Text(item.text).foregroundStyle(.white.opacity(0.7)).fixedSize() }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, full && (item.action != nil || !item.undo) ? 2 : 11)
                .transition(.opacity)
                if full, let action = item.action {
                    Press { LiveCenter.shared.act(item) } label: {
                        Glyph(action.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                            .frame(width: size - 7, height: size - 7).background(.white.opacity(0.92), in: .circle).frame(width: size, height: size)
                    }
                    .buttonStyle(SoftPress(scale: 0.84)).help(action.name).accessibilityLabel(action.name).transition(.blurFade)
                }
                if full, !item.undo {
                    Press { LiveCenter.shared.dismiss(item) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: size - 6, height: size).contentShape(.rect)
                    }
                    .buttonStyle(SoftPress(scale: 0.8)).help(hides).accessibilityLabel(hides).transition(.blurFade)
                }
            }
        }
        .contentShape(.capsule)
        .onTapGesture { if !preview { LiveCenter.shared.open(item) } }
        .contextMenu { if !preview { menu } }
        .help(preview ? "" : item.title)
        .accessibilityElement(children: preview ? .ignore : .contain)
        .accessibilityLabel(item.title).accessibilityValue(item.text).accessibilityAddTraits(.isButton)
        .accessibilityAction { LiveCenter.shared.open(item) }
    }

    private var hides: String { item.kind == .question ? "Skip this question" : "Hide \(item.kind.label.lowercased())" }

    @ViewBuilder private var menu: some View {
        if let action = item.action { Button(action.name) { LiveCenter.shared.act(item) } }
        if !item.undo {
            if let timer = item.timer { Button("Hide this timer") { LiveCenter.pick(timer, false) } }
            Button(hides) { LiveCenter.shared.dismiss(item) }
            if LiveShape.now != .notch {
                Divider()
                ForEach(LiveSide.allCases.filter { $0 != LiveSide.of(item.kind) }) { side in
                    Button("Move \(side.phrase)") { LiveSide.put(item.kind, side); AppModel.shared.notch.islands?.refreshActivity() }
                }
            }
        }
        Divider()
        if AppModel.shared.tool(item.kind.tool) != nil { Button("\(NotchController.made(item.kind.tool)?.name ?? "Tool") settings…") { AppModel.shared.notch.options(item.kind.tool) } }
        Button("Choose what shows here…") { AppModel.shared.settings.show("camera") }
    }

    @ViewBuilder private var glyph: some View {
        if let timer = item.timer {
            CountdownLabel(timer: timer, compact: true, preview: preview, cadence: CountdownCadence(mode: .minutes, ringSteps: RingSteps.current(Pref.ringSteps).count)) { date, _ in
                let left = timer.remaining(at: date)
                measure(max(0, 1 - timer.progress(at: date)), tint: .orange, number: left >= 3600 ? "\(Int(left / 3600))h" : "\(Int((left / 60).rounded(.up)))", symbol: "timer")
            }
        } else if let level = item.level {
            let charging = item.symbol == "bolt.fill"
            measure(level, tint: charging ? .green : .red, number: "\(Int((level * 100).rounded()))", symbol: item.symbol)
        } else if item.kind == .word {
            Text("Aa").font(.system(size: size * 0.46, weight: .semibold, design: .serif))
        } else {
            symbol(item.symbol, 0.44)
        }
    }

    /// Something with an amount: a timer running down, a battery filling.
    private func measure(_ level: Double, tint: Color, number: String, symbol name: String) -> some View {
        let dial = LiveDial(rawValue: chosen) ?? .both, ink = colour ? tint : .white, line = max(2, size * 0.09)
        // A pill already has the number beside it.
        let number = wide ? nil : number, sign = item.paused ? "pause.fill" : name
        return ZStack {
            if dial == .both || dial == .ring {
                Circle().stroke(ink.opacity(0.28), lineWidth: line)
                Circle().trim(from: 0, to: level).stroke(ink, style: .init(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            if dial == .fill {
                Circle().fill(ink.opacity(0.24))
                Circle().fill(ink).mask(alignment: .bottom) { Rectangle().frame(height: (size - 7) * level) }
            }
            if item.paused { symbol(sign, dial == .icon || dial == .number ? 0.42 : 0.3) }
            else if dial == .icon || wide && dial == .number { symbol(sign, 0.46).foregroundStyle(ink) }
            else if dial == .both, item.timer == nil { symbol(sign, 0.34) }
            else if let number, dial == .both || dial == .number {
                let large = dial == .number
                Text(number).font(.system(size: size * (number.count > 2 ? 0.29 : 0.36) * (large ? 1.35 : 1), weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(large ? ink : .white)
            }
        }
        .frame(width: size - 7, height: size - 7)
    }
    private func symbol(_ name: String, _ share: CGFloat) -> some View {
        Glyph(name).font(.system(size: size * share, weight: .semibold))
    }
}

// MARK: - On the screen

/// The row by one display's camera (or its island). The window is only as big as the row may get,
/// and takes clicks only where something is drawn.
final class LiveShelf {
    let screen: NSScreen, side: LiveSide
    let panel: NSPanel
    let model = LiveRowModel()
    private var covered = false
    private var laid: [CGFloat] = []
    private(set) var edge = NSRect.zero, size: CGFloat = 26, shape = LiveShape.dot

    init(screen: NSScreen, side: LiveSide) {
        self.screen = screen
        self.side = side
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Nook Live Items"
        panel.level = .nookShelf
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// `edge`: what it hangs off, on the screen: the camera, the camera with its wings, or an island.
    func update(_ items: [LiveItem], edge: NSRect, shape: LiveShape, covered: Bool) {
        self.covered = covered
        (self.edge, self.shape) = (edge, shape)
        size = Self.size(edge)
        guard !covered, !items.isEmpty else {
            model.show([])
            let leaving = panel
            DispatchQueue.main.asyncAfter(deadline: .now() + (covered ? 0.3 : 0.6)) { [weak self] in
                // A window being dragged from still has to hear the button come up.
                guard let self, model.entries.allSatisfy({ !$0.out }), LiveHand.shared.item == nil else { return }
                leaving.orderOut(nil)
                leaving.contentView = nil
                laid = []
            }
            return
        }
        let inside: CGFloat = side == .below ? min(40, edge.height) : 40
        let room = side == .right ? Self.room(right: edge, on: screen) : side == .left ? min(170, edge.minX - screen.frame.minX - 60) : 560
        let long = max(room, 330)
        let frame = switch side {
        case .right: NSRect(x: edge.maxX - inside, y: edge.minY, width: inside + long, height: edge.height)
        case .left: NSRect(x: edge.minX - long, y: edge.minY, width: inside + long, height: edge.height)
        case .below: NSRect(x: edge.midX - 320, y: edge.minY - size - 22, width: 640, height: size + 22 + inside)
        }
        let wall = switch side {
        case .right: CGPoint(x: inside, y: edge.height / 2)
        case .left: CGPoint(x: long, y: edge.height / 2)
        case .below: CGPoint(x: 320, y: inside)
        }
        model.room = room
        let now = [frame.minX, frame.minY, frame.width, frame.height, size, CGFloat(LiveShape.allCases.firstIndex(of: shape)!), CGFloat(LiveSide.allCases.firstIndex(of: side)!)]
        if panel.contentView == nil || now != laid {
            laid = now
            panel.setFrame(frame, display: false)
            let host = Host(rootView: LiveRowView(model: model, shape: shape, side: side, size: size, wall: wall))
            host.sizingOptions = []
            panel.contentView = host
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        model.show(items)
    }

    static func size(_ edge: NSRect) -> CGFloat { min(edge.height - 2, max(17, min(30, max(22, edge.height - 8)) * CGFloat(min(1.2, max(0.7, Pref.double(Pref.liveSize)))))) }

    /// Where each one's middle is on the screen.
    var middles: [(id: String, at: NSPoint)] {
        let (shown, widths, starts) = LiveRowView.layout(model, shape: shape, size: size), total = widths.reduce(-LiveRowView.gap) { $0 + $1 + LiveRowView.gap }
        return zip(shown, zip(widths, starts)).map { item, place in
            let out = LiveRowView.clear + place.1 + place.0 / 2
            let at = switch side {
            case .right: NSPoint(x: edge.maxX + out, y: edge.midY)
            case .left: NSPoint(x: edge.minX - out, y: edge.midY)
            case .below: NSPoint(x: edge.midX + place.1 - LiveRowView.gap + place.0 / 2 - total / 2, y: edge.minY - LiveRowView.clear - LiveRowView.gap - size / 2)
            }
            return (item.id, at)
        }
    }

    func stop() { panel.orderOut(nil); panel.contentView = nil }

    /// How far it is to the first menu bar icon.
    private static func room(right edge: NSRect, on screen: NSScreen) -> CGFloat {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY, mine = Int(ProcessInfo.processInfo.processIdentifier)
        let first = windows.compactMap { w -> CGFloat? in
            guard w[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(.statusWindow)), w[kCGWindowOwnerPID] as? Int != mine,
                  let b = w[kCGWindowBounds] as? [String: CGFloat], let x = b["X"], let y = b["Y"], let wide = b["Width"],
                  abs(y - top) < 12, wide < 400, x >= edge.maxX - 4, x < screen.frame.maxX else { return nil }
            return x
        }.min() ?? screen.frame.maxX - 160
        return max(0, min(420, first - edge.maxX - 8))
    }

    private final class Host: NSHostingView<LiveRowView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
}
