import AppKit
import NookCore
import SwiftUI

/// Clipboard history, like Maccy: everything you copy, newest first. Type to
/// search, click (or ⌘1–9, or Return) to copy it back. Hover a clip to see all of it and where it
/// came from.
///
/// Battery: macOS has no "clipboard changed" event, so Nook compares one number (the pasteboard's
/// change count) on a 1 s timer with wide leeway, paused while the screen sleeps; the contents are
/// read only when that number moves. Or, in Settings, only when you switch apps: no timer at all.
@Observable
final class ClipboardTool: NookTool {
    let id = "clipboard"
    let name = "Clipboard"
    let symbol = "doc.on.clipboard"
    var tint: Color { .teal }
    var showsTile: Bool { Pref.bool(Pref.clipboardShow) }

    private(set) var history = ClipHistory()
    @ObservationIgnored private let store = JSONStore<ClipHistory>.appSupport("clipboard")
    @ObservationIgnored private var lastChange = NSPasteboard.general.changeCount
    @ObservationIgnored private var tick: DispatchSourceTimer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    static var imageFolder: URL { JSONStore<ClipHistory>.appSupport("clipboard").url.deletingLastPathComponent().appendingPathComponent("Clipboard") }

    @ObservationIgnored private var sleeping = false

    func start() {
        history = store.load().value ?? ClipHistory()
        ClipSession.shared.onPair = { [weak self] in
            self?.lastChange = NSPasteboard.general.changeCount
        }
        SyncHost.shared.receive = { [weak self] text, png, from in
            self?.device = from.isEmpty ? nil : from
            ClipSession.shared.receive?(text, png)
            self?.device = nil
        }
        SyncHost.shared.missed = { [weak self] in self?.catchUp($0) }
        ClipSession.shared.receive = { [weak self] text, png in
            guard let self, Pref.bool(Pref.clipboardShow) else { return }
            let pb = NSPasteboard.general
            if let text {
                pb.clearContents()
                pb.setString(text, forType: .string)
            } else if let png, png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]), png.count >= 24 {
                let dimension = { (offset: Int) in png[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) } }
                let width = dimension(16), height = dimension(20)
                guard (1...12000).contains(width), (1...12000).contains(height),
                      width * height <= 32_000_000, NSBitmapImageRep(data: png) != nil else { return }
                pb.clearContents()
                pb.setData(png, forType: .png)
            } else { return }
            self.check(remote: true)
        }
        let ws = NSWorkspace.shared.notificationCenter
        observers = [
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            },
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleeping = true; self?.stopTicking(); ClipSession.shared.stop() }
            },
            ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleeping = false; self?.rest(false); ClipSession.shared.resume(); SyncHost.shared.woke() }
            },
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rearm() }
            },
        ]
        rearm()
        ClipSession.shared.resume()
        SyncHost.shared.resume()
    }

    @ObservationIgnored private var panels = 0
    @ObservationIgnored private var resting = false
    @ObservationIgnored private var back: Any?

    func panelVisible(_ visible: Bool) {
        panels = max(0, panels + (visible ? 1 : -1))
        if visible { check(); readPictures() }
        stopTicking()
        rearm()
    }

    /// Stay responsive while visible without increasing background wakeups.
    private func rearm() {
        if !Pref.bool(Pref.clipboardShow) { if ClipSession.shared.active { ClipSession.shared.stop() }; if SyncHost.shared.active { SyncHost.shared.turn(false) } }
        let wanted = !sleeping && Pref.bool(Pref.clipboardShow) && ClipboardWatch.current(Pref.clipboardWatch) == .often
        guard wanted != (tick != nil) else { return }
        if !wanted { return stopTicking() }
        let t = DispatchSource.makeTimerSource(queue: .main)
        // Opening the history looks at once, so while it is up this only has to keep up with you.
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let interval: DispatchTimeInterval = panels > 0 ? .milliseconds(350) : resting ? .seconds(15) : .seconds(low ? 2 : 1)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(panels > 0 ? 80 : resting ? 5000 : 500))
        t.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.check()
                // Nobody at the keyboard copies nothing: hardly look at all until they're back.
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 30
                if self.panels == 0, idle != self.resting { self.rest(idle) }
            }
        }
        t.resume()
        tick = t
    }

    /// The first touch of the pointer ends the rest at once, and then nothing is listening.
    private func rest(_ on: Bool) {
        resting = on
        if let back { NSEvent.removeMonitor(back) }
        back = on ? NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
            MainActor.assumeIsolated { if self?.resting == true { self?.rest(false) } }
        } : nil
        stopTicking()
        rearm()
    }

    private func stopTicking() {
        tick?.cancel()
        tick = nil
    }

    /// Reads the pasteboard only if it changed since last time.
    func check(remote: Bool = false) {
        let pb = NSPasteboard.general
        guard !sleeping || remote, pb.changeCount != lastChange, Pref.bool(Pref.clipboardShow) else { return }
        let change = pb.changeCount, types = pb.types ?? []
        // On Windows another program can have it open. Nothing can be read then, not even whether it is a secret: look again next time.
        guard !types.contains(.init("app.nook.busy")) else { return }
        lastChange = change
        // Password managers mark what they copy; never keep it.
        let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        guard !types.contains(where: { secret.contains($0.rawValue) }) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let app = remote || front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
        var clip: Clip?
        if types.contains(.fileURL), let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            clip = Clip(files: urls.map(\.path), app: app?.localizedName, bundle: app?.bundleIdentifier, at: .now)
        } else if let text = pb.string(forType: .string) {
            guard !text.isEmpty, text.utf8.count <= ClipHistory.longest else { return }
            let made = Clip(text: text, app: remote ? device ?? "ClipSync" : app?.localizedName, bundle: app?.bundleIdentifier, at: .now)
            return inTurn { [self] in
                if !remote { ClipSession.shared.share(text: text); SyncHost.shared.share(text: text) }
                keep(made)
            }
        } else if let raw = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            let isPNG = types.contains(.png), name = UUID().uuidString + ".png", file = Self.imageFolder.appendingPathComponent(name)
            let made = Clip(image: name, app: remote ? device ?? "ClipSync" : app?.localizedName, bundle: app?.bundleIdentifier, at: .now)
            // A big screenshot takes a while to turn into a file, so that happens out of your way.
            let before = turn, mine = UUID()
            turnID = mine
            turn = Task {
                await before?.value
                defer { if turnID == mine { turn = nil } }
                guard let png = await Self.keep(raw, isPNG: isPNG, at: file) else { return }
                if !remote { ClipSession.shared.share(png: png); SyncHost.shared.share(png: png) }
                keep(made)
            }
            return
        }
        if let clip { inTurn { [self] in keep(clip) } }
    }

    /// The picture still being saved. What is copied after it waits, or it would be listed and sent on as the older of the two.
    @ObservationIgnored private var turn: Task<Void, Never>?
    @ObservationIgnored private var turnID = UUID()
    private func inTurn(_ work: @escaping @MainActor () -> Void) {
        guard let before = turn else { return work() }
        let mine = UUID()
        turnID = mine
        turn = Task {
            await before.value
            work()
            if turnID == mine { turn = nil }
        }
    }

    /// Which of your devices a copy is coming in from.
    @ObservationIgnored private var device: String?

    /// Copied on another device while this one was asleep or away. All of it goes in the list, in its place, and the newest
    /// on the clipboard too, unless something was copied here since.
    private func catchUp(_ missed: [SyncHost.Missed]) {
        guard Pref.bool(Pref.clipboardShow) else { return }
        check()
        for one in missed {
            if one.now, history.clips.allSatisfy({ $0.last < one.at }) { SyncHost.shared.receive?(one.text, one.png, one.from); continue }
            let from = one.from.isEmpty ? "ClipSync" : one.from
            if let text = one.text { insert(Clip(text: text, app: from, at: one.at)) }
            else if let png = one.png, NSBitmapImageRep(data: png) != nil {
                let name = UUID().uuidString + ".png", file = Self.imageFolder.appendingPathComponent(name), clip = Clip(image: name, app: from, at: one.at)
                let near = history.clips.filter { abs($0.last.timeIntervalSince(one.at)) < 86400 }.compactMap(\.image).map { Self.imageFolder.appendingPathComponent($0) }
                Task { if await Self.isNew(png, beside: near), await Self.keep(png, isPNG: true, at: file) != nil { insert(clip) } }
            }
        }
    }
    private func insert(_ clip: Clip) {
        var next = history
        let dropped = next.insert(clip, keep: ClipboardKeep.current(Pref.clipboardKeep).count)
        guard next != history else { return }
        history = next
        removeImages(dropped)
        saveSoon()
    }
    /// Whether a picture isn't one that is here already.
    @concurrent private static func isNew(_ png: Data, beside files: [URL]) async -> Bool {
        !files.contains { file in
            guard (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == png.count else { return false }
            return (try? Data(contentsOf: file)) == png
        }
    }

    @concurrent private static func keep(_ raw: Data, isPNG: Bool, at file: URL) async -> Data? {
        guard let png = isPNG ? raw : NSBitmapImageRep(data: raw)?.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? png.write(to: file)) == nil ? nil : png
    }

    private func keep(_ clip: Clip) {
        var next = history
        let dropped = next.add(clip, keep: ClipboardKeep.current(Pref.clipboardKeep).count)
        // Newly captured rows must be immediately clickable at their final position.
        history = next
        removeImages(dropped)
        saveSoon()
        if clip.image != nil { readPictures() }
    }

    /// Puts a clip on the clipboard and leaves the history in its order.
    func put(_ clip: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let text = clip.text {
            pb.setString(text, forType: .string)
        } else if let files = clip.files {
            pb.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
        } else if let image = clip.image, let picture = NSImage(contentsOf: Self.imageFolder.appendingPathComponent(image)) {
            pb.writeObjects([picture])
        }
        lastChange = pb.changeCount
    }

    /// Plain words, on the clipboard and in the history like anything else you copy.
    func put(text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        check()
    }

    // MARK: Words in pictures

    @ObservationIgnored private var reading = false
    /// Read on this Mac, one at a time and only while you're looking through what you copied,
    /// so a screenshot can be found by what it says.
    func readPictures() {
        guard !reading, panels > 0, let next = history.ordered.first(where: { $0.image != nil && $0.words == nil }), let image = next.image else { return }
        reading = true
        Task {
            let words = await PictureText.read(Self.imageFolder.appendingPathComponent(image))
            reading = false
            if let i = history.clips.firstIndex(where: { $0.id == next.id }) { history.clips[i].words = words ?? ""; saveSoon() }
            readPictures()
        }
    }

    // MARK: Straight into the app

    /// Types ⌘V for you. macOS lets an app do that only once you allow it under Accessibility.
    func paste(_ clip: Clip) {
        put(clip)
        AppModel.shared.notch.hide()
        Self.pressPaste()
    }
    static func pressPaste() {
        guard AXIsProcessTrusted() else { return Allow.ask(.access) }
        // The keyboard is back with the app in front by then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            #if PORT
            Windows.call("keys.paste")
            #else
            let source = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let key = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
                key?.flags = .maskCommand
                key?.post(tap: .cgSessionEventTap)
            }
            #endif
        }
    }
    /// ⌃⌘1–9: the last nine things you copied.
    func quick(_ n: Int) {
        check()
        guard history.clips.indices.contains(n - 1) else { return }
        put(history.clips[n - 1])
        Self.pressPaste()
    }

    /// Puts a clip back on the clipboard (it moves to the top), then closes the notch if set.
    func copy(_ clip: Clip, pastes: Bool = true) {
        let after = ClipboardAfter.current(Pref.clipboardAfter)
        if after == .paste, pastes { return paste(clip) }
        put(clip)
        if let i = history.clips.firstIndex(where: { $0.id == clip.id }) {
            var next = history
            var moved = next.clips.remove(at: i)
            moved.last = .now
            next.clips.insert(moved, at: 0)
            history = next
            saveSoon()
        }
        if after != .stay { AppModel.shared.notch.putAway() }
    }

    func togglePin(_ id: UUID) {
        guard let i = history.clips.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.layout) { history.clips[i].pinned.toggle() }
        saveSoon()
    }

    func delete(_ id: UUID) {
        guard let i = history.clips.firstIndex(where: { $0.id == id }) else { return }
        var next = history
        let gone = next.clips.remove(at: i)
        withAnimation(Motion.layout) { history = next }
        saveSoon()
        offerBack("Deleted", [(i, gone)])
    }

    private func offerBack(_ words: String, _ gone: [(at: Int, clip: Clip)]) {
        AppModel.shared.notch.removed(words, gone: { [weak self] in self?.removeImages(gone.map(\.clip)) }) { [weak self] in
            guard let self else { return }
            var next = history
            for (i, clip) in gone where !next.clips.contains(where: { $0.id == clip.id }) { next.clips.insert(clip, at: min(i, next.clips.count)) }
            history = next
            saveSoon()
        }
    }

    /// Keeps pinned clips.
    func clear() {
        let gone = history.clips.enumerated().filter { !$0.element.pinned }.map { (at: $0.offset, clip: $0.element) }
        guard !gone.isEmpty else { return }
        withAnimation(Motion.layout) { history.clips.removeAll { !$0.pinned } }
        saveSoon()
        offerBack("Cleared", gone)
    }

    private func removeImages(_ clips: [Clip]) {
        let model = AppModel.shared, plan = model.tool("plan") as? PlanTool
        // Put in the tray, or what a reminder is about, a picture is wanted for longer than the history.
        func wanted(_ name: String) -> Bool {
            model.notch.tray.items.files.contains { $0.lastPathComponent == name } || plan?.items.contains { $0.about?.url?.contains(name) == true } == true
        }
        for name in clips.compactMap(\.image) where !wanted(name) { try? FileManager.default.removeItem(at: Self.imageFolder.appendingPathComponent(name)) }
    }

    private func saveSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        try? store.save(history)
    }

    func willTerminate() { AppModel.shared.notch.forgetRemoved(); ClipSession.shared.stop(); SyncHost.shared.stop(); if saveWork != nil { saveNow() } }

    func settings() -> AnyView { AnyView(ClipboardSettingsPage()) }

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "on", "off": UserDefaults.standard.set(cmd.action.lowercased() == "on", forKey: Pref.clipboardShow)
        case "", "open", "show":
            UserDefaults.standard.set(true, forKey: Pref.clipboardShow)
            AppModel.shared.notch.reveal(id, typing: true)
        case "copy":
            let all = history.ordered
            // A web page can open a link that asks for this, and must not have your copy typed into it.
            if let n = cmd.args.first.flatMap(Int.init), all.indices.contains(n - 1) { copy(all[n - 1], pastes: false) }
        case "clear": clear()
        case "sync":
            let session = ClipSession.shared
            if cmd.args.first == "off" { session.stop("Off") } else if ClipSession.hub != nil { session.connectHub() } else { UserDefaults.standard.set(true, forKey: Pref.clipSyncKeep); session.resume() }
        case "text": ScreenPick.text()
        case "colour", "color": ScreenPick.colour()
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        if cmd.action.lowercased() == "sync" {
            switch cmd.args.first?.lowercased() {
            case nil, "status": return Companion.clipSync.report(json: cmd.json)
            case "on": return .forward("Connecting to the computer Nook is paired with.")
            case "off": return .forward("Sharing copies is off.")
            default: return .failure("Usage: nook clipboard sync [status [--json]|on|off]")
            }
        }
        let clips = store.load().value?.ordered ?? []
        switch cmd.action.lowercased() {
        case "list":
            if cmd.json {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return .output(String(decoding: (try? encoder.encode(clips)) ?? Data("[]".utf8), as: UTF8.self))
            }
            return .output(clips.enumerated().map { "\($0.offset + 1). \($0.element.pinned ? "📌 " : "")\($0.element.title.prefix(80))" }.joined(separator: "\n"))
        case "copy":
            guard let n = cmd.args.first.flatMap(Int.init), clips.indices.contains(n - 1) else { return .failure("Usage: nook clipboard copy <number from list>") }
            return .forward("Copied: \(clips[n - 1].title.prefix(60))")
        case "", "open", "show": return .forward("Opened the clipboard.")
        case "on": return .forward("Clipboard history is on.")
        case "off": return .forward("The Clipboard tile is hidden; copies aren't kept.")
        case "clear": return .forward("Cleared (pinned clips stay).")
        case "search":
            let found = ClipHistory(clips: clips).matching(cmd.args.joined(separator: " "))
            return .output(clips.enumerated().filter { c in found.contains { $0.id == c.element.id } }.map { "\($0.offset + 1). \($0.element.title.prefix(80))" }.joined(separator: "\n"))
        case "text": return .forward("Drag over the words on your screen. They’ll be on the clipboard.")
        case "colour", "color": return .forward("Click a colour on your screen. Its code will be on the clipboard.")
        default: return .failure("Usage: nook clipboard [open|list|search <words>|copy <n>|text|colour|clear|on|off|sync]")
        }
    }

    var cliUsage: [String] { ["nook clipboard [open|list|search <words>|copy <n>|clear|on|off|sync]  clipboard history",
                              "nook clipboard text|colour              copy words or a colour from the screen"] }
}

nonisolated enum ClipboardWatch: String, Choice {
    case often, switching
    var label: String { self == .often ? "Every copy" : "Only when I switch apps" }
}

nonisolated enum ClipboardKeep: String, Choice {
    // Small, medium and large are the names it had with three sizes.
    case ten, quarter, small, hundred, medium, half, large
    var label: String { "\(count) clips" }
    var count: Int { [10, 25, 50, 100, 200, 500, 1000][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum ClipboardAfter: String, Choice {
    case close, stay, paste
    var label: String {
        switch self {
        case .close: "Copies it and closes"
        case .stay: "Copies it and stays open"
        case .paste: "Pastes it into the app I’m in"
        }
    }
}

private struct ClipboardSettingsPage: View {
    @AppStorage(Pref.clipboardShow) private var show = true
    @AppStorage(Pref.clipboardFlip) private var flip = false
    @AppStorage(Pref.clipboardQuick) private var quick = false
    @AppStorage(Pref.clipboardAfter) private var after = ClipboardAfter.close.rawValue

    var body: some View {
        Form {
            Section {
                ChoicePicker("Keep the newest", key: Pref.clipboardKeep, ClipboardKeep.self, segmented: false)
                Toggle("Scrolling to a clip on Home copies it", isOn: $flip)
                ChoicePicker("Choosing a clip", key: Pref.clipboardAfter, ClipboardAfter.self, segmented: false)
                Toggle("Paste the last nine with ⌃⌘1 to ⌃⌘9", isOn: $quick)
                if quick || after == ClipboardAfter.paste.rawValue { PasteAccess() }
            } footer: {
                Note("Everything you copy, newest first, like Maccy. Type to search; click, Return or ⌘1–9 to copy one back. Hover a clip to see all of it and which app it came from. Use the pin to keep an item, or right-click to delete. Password managers' copies are never kept. With a lower limit, the oldest go the next time you copy something; pinned ones always stay. Also: nook clipboard list.")
            }
            Section {
                ChoicePicker("Notice copies", key: Pref.clipboardWatch, ClipboardWatch.self, segmented: false)
            } footer: {
                Note("Every copy: one number is read once a second, half as often in Low Power Mode, hardly at all while you’re away, and never while the screen sleeps. Only when I switch apps: no background work at all, but several copies in one app keep just the last.")
            }
            Section("Your phone and other computers") {
                LabeledContent("Copy here, paste there") { Button("Open ClipSync…") { AppModel.shared.settings.show("clipsync") } }
            }
            Section {
                Button("Clear history (keeps pinned)") { (AppModel.shared.tool("clipboard") as? ClipboardTool)?.clear() }
            }
        }
    }
}

/// Pasting for you needs one switch in System Settings.
private struct PasteAccess: View {
    @State private var allowed = AXIsProcessTrusted()
    var body: some View {
        Group {
            if allowed { Note("Nook presses ⌘V for you.") }
            else { LabeledContent("macOS has to allow Nook to paste") { Button("Allow…") { Allow.ask(.access) } } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in allowed = AXIsProcessTrusted() }
    }
}

// MARK: - Panel

/// An app's icon by bundle id, looked up once per app.
struct AppIcon: View {
    let bundle: String?
    @MainActor private static var cache: [String: NSImage] = [:]
    @MainActor static func rest() { cache = [:] }

    var body: some View {
        if let bundle, let icon = Self.icon(bundle) {
            Image(nsImage: icon).resizable()
        } else {
            Image(systemName: "doc.on.clipboard").resizable().scaledToFit().foregroundStyle(.tertiary)
        }
    }

    private static func icon(_ bundle: String) -> NSImage? {
        if let hit = cache[bundle] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundle] = icon
        return icon
    }
}
