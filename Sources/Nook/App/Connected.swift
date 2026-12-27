import AppKit
import NookCore
import SwiftUI

/// The apps Nook works with. Each is whole by itself: connecting shows it in Nook, disconnecting gives
/// it back its own windows, and Nook never needs any of them.
enum ConnectedApp: String, CaseIterable, Identifiable {
    case flick, clipsync, tandem
    /// `waiting`: chosen here, and not yet working: Flick is on its own first steps, ClipSync has nobody to pass copies to, or
    /// Tandem can't be reached yet.
    /// The rest are Flick's, which is an app of its own to open: `closed`, `opening`, `refused` (you said no in Flick) and
    /// `stuck` (open, and doesn't answer).
    enum State { case missing, found, closed, opening, waiting, refused, stuck, on, old }

    var id: String { rawValue }
    var name: String { ["Flick", "ClipSync", "Tandem"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["cursorarrow.rays", "arrow.trianglehead.2.clockwise", "macbook.and.iphone"][Self.allCases.firstIndex(of: self)!] }
    var blurb: String {
        switch self {
        case .flick: "Control this Mac by talking or typing."
        case .clipsync: "Copy on one device, paste on another."
        case .tandem: "Use your other computers here, and this Mac from them or your phone."
        }
    }
    /// What connecting changes, and what it doesn’t.
    var means: String {
        switch self {
        case .flick: "Talk or type, and it works in your apps for you. It comes out of the notch, and asks before anything that matters."
        case .clipsync: "What you copy, and the files in your tray if you like, go to the phone and computers you add. Encrypted, over your own network or Tailscale."
        case .tandem: "See and use your other computers and Android phones in a window here, and this Mac from any of them. Only devices you say yes to get in, over your own Tailscale."
        }
    }
    var installs: String? {
        #if PORT
        // Each has a page that says how to set it up on Windows.
        return nil
        #else
        // Nothing to install, and updated with Nook.
        if comes { return nil }
        return switch self {
        case .flick: "Builds it on this Mac, with up to 1 GB of speech models. It takes a few minutes and needs Apple’s Command Line Tools."
        case .clipsync: "A small download from its own page, checked before it is used."
        case .tandem: nil
        }
        #endif
    }
    var page: URL { URL(string: "https://github.com/SrihariPHS/" + ["Flick", "clipsync", "Tandem"][Self.allCases.firstIndex(of: self)!])! }
    /// Its own installer, the same one its page gives.
    fileprivate var script: String? {
        if installs == nil { return nil }
        return switch self {
        case .flick: "curl -fsSL https://raw.githubusercontent.com/SrihariPHS/Flick/main/install.sh | bash -s -- --no-open"
        case .clipsync: "curl -fsSL https://raw.githubusercontent.com/SrihariPHS/clipsync/main/install.sh | bash"
        case .tandem: nil
        }
    }
    /// It is inside this Nook.
    var comes: Bool { switch self { case .flick: FlickLink.inside != nil; case .clipsync: SyncHost.inside != nil; case .tandem: TandemService.inside != nil } }
    var icon: NSImage? {
        switch self {
        case .flick: FlickLink.icon
        case .clipsync: AppArt.icon(Companion.clipSync.identifier)
        case .tandem: AppArt.icon(Companion.tandem.identifier)
        }
    }

    var here: Bool {
        switch self {
        case .flick: FlickLink.url != nil
        case .clipsync: SyncHost.binary != nil || Companion.clipSync.url != nil
        case .tandem: TandemService.here
        }
    }
    /// You put it here yourself, so it is worth asking about. The ones that come with Nook just wait.
    var yours: Bool { self == .clipsync ? SyncHost.installed != nil || Companion.clipSync.url != nil : self == .flick ? FlickLink.installed != nil : Companion.tandem.url != nil }
    var connected: Bool { Pref.bool(self == .flick ? Pref.flickShow : self == .clipsync ? Pref.syncOn : Pref.tandemOn) }
    var state: State {
        guard here else { return .missing }
        guard connected else { return .found }
        switch self {
        case .flick: return Self.flickState(stage: FlickLink.shared.stage, settingUp: FlickLink.shared.settingUp)
        case .clipsync: return SyncHost.shared.stage == .old || SyncHost.binary == nil ? .old : SyncHost.shared.unconnected ? .waiting : .on
        case .tandem: return TandemService.shared.trouble != nil || TandemService.shared.state == .off ? .waiting : .on
        }
    }
    /// ClipSync and Tandem are a switch: nothing to install, and nothing left running when they are off.
    var isSwitch: Bool { self != .flick }

    /// Connected is only said once the two have spoken.
    static func flickState(stage: FlickLink.Stage, settingUp: Bool) -> State {
        switch FlickConnectionState(stage, settingUp: settingUp) {
        case .closed: .closed
        case .opening: .opening
        case .waiting: .waiting
        case .refused: .refused
        case .stuck: .stuck
        case .old: .old
        case .on: .on
        }
    }

    func connect() {
        switch self {
        case .flick: Strip.set("flick", true); FlickLink.shared.turnOn()
        case .clipsync: SyncHost.shared.turn(true)
        case .tandem: Strip.set("minicast", true); TandemService.shared.turn(true)
        }
    }
    func disconnect() {
        switch self {
        case .flick: Strip.set("flick", false)
        case .clipsync: SyncHost.shared.turn(false)
        case .tandem: TandemService.shared.turn(false)
        }
    }
}

// MARK: - Installing

/// Runs an app's own installer when you ask, and says how far it is.
@Observable
final class AppInstaller {
    static let shared = AppInstaller()
    private(set) var app: ConnectedApp?
    private(set) var step = ""
    private(set) var failed: [ConnectedApp: String] = [:]
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var heard = ""

    func install(_ app: ConnectedApp) {
        guard process == nil, let script = app.script else { return }
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/bin/bash")
        p.arguments = ["-o", "pipefail", "-c", script]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        (p.environment, p.currentDirectoryURL) = (environment, URL.homeDirectory)
        (p.standardInput, p.standardOutput, p.standardError) = (FileHandle.nullDevice, out, out)
        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            let words = String(decoding: data, as: UTF8.self)
            Task { @MainActor in AppInstaller.shared.hear(words) }
        }
        p.terminationHandler = { p in let code = p.terminationStatus; Task { @MainActor in AppInstaller.shared.ended(code) } }
        do { try p.run() } catch { failed[app] = error.localizedDescription; return }
        heard = ""
        failed[app] = nil
        withAnimation(Motion.page) { (process, self.app, step) = (p, app, "Starting…") }
    }
    func cancel() { process?.terminate() }

    private func hear(_ words: String) {
        heard = String((heard + words).suffix(4000))
        if let line = Self.lines(heard).last { withAnimation(Motion.hover) { step = line } }
    }
    private func ended(_ code: Int32) {
        guard let app else { return }
        withAnimation(Motion.page) {
            (process, self.app) = (nil, nil)
            if code == 0, app.here { app.connect() }
            else { failed[app] = code == 15 ? nil : Self.lines(heard).last.map { $0.hasPrefix("curl:") ? "It couldn’t be downloaded. Check your connection and try again." : $0 } ?? "The installer stopped early." }
        }
    }
    /// What an installer prints, without its colours, arrows and progress bars.
    private static func lines(_ text: String) -> [String] {
        text.replacing(/\u{1B}\[[0-9;]*[A-Za-z]/, with: "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "›"))) }
            .filter { $0.count > 2 && !$0.contains("##") && $0.contains(where: \.isLetter) }
    }
}

// MARK: - Showing one

/// One app and the one thing to do about it: install, connect, update or disconnect.
struct ConnectCard: View {
    let app: ConnectedApp
    var roomy = true
    @State private var installer = AppInstaller.shared
    @State private var asked = 0

    var body: some View {
        let _ = asked, state = app.state, busy = installer.app == app
        HStack(spacing: 14) {
            Group {
                if let icon = app.icon { ArrivingIcon(image: icon, symbol: app.symbol, size: roomy ? 46 : 36, coming: state == .opening, here: state == .on).saturation(state == .missing ? 0 : 1) }
                else { Glyph(app.symbol).font(.system(size: roomy ? 25 : 20, weight: .medium)) }
            }
            .frame(width: roomy ? 50 : 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(app.name).font(.system(size: roomy ? 16 : 14, weight: .semibold))
                    // One label that changes, so it goes from opening to connected in its place.
                    if let (sign, said) = mark(state) {
                        HStack(spacing: 4) { Glyph(sign); Text(said).contentTransition(.opacity) }
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).transition(.opacity)
                    }
                }
                Text(busy ? installer.step : installer.failed[app] ?? words(state)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                    .lineLimit(roomy ? 4 : 2).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView().controlSize(.small)
                HoodButton(title: "Stop", symbol: "xmark", label: true) { installer.cancel() }
            } else {
                switch state {
                case .missing:
                    if app.installs != nil { HoodButton(title: installer.failed[app] == nil ? "Install" : "Try again", symbol: "arrow.down", filled: true, label: true) { installer.install(app) }.disabled(installer.app != nil) }
                    // Tandem, which needs setting up on the other devices too, and all of them on Windows.
                    if app.installs == nil { HoodButton(title: "How to get it", symbol: "arrow.up.right", label: true) { NSWorkspace.shared.open(app.page) } }
                case .found: HoodButton(title: app.isSwitch ? "Turn on" : "Connect", symbol: app.isSwitch ? "power" : "link", filled: true, label: true) { withAnimation(Motion.page) { app.connect(); asked += 1 } }
                case .old where app == .flick && app.comes: HoodButton(title: "Use the one in Nook", symbol: "arrow.trianglehead.2.clockwise", filled: true, label: true) { FlickLink.shared.useInside() }
                case .old:
                    if app.installs != nil { HoodButton(title: "Update", symbol: "arrow.down", filled: true, label: true) { installer.install(app) }.disabled(installer.app != nil) }
                case .closed:
                    HoodButton(title: "Open Flick", symbol: "power", filled: true, label: true) { FlickLink.shared.turnOn() }
                case .opening: EmptyView()
                case .stuck, .refused:
                    HoodButton(title: state == .stuck ? "Open it again" : "Ask again", symbol: "arrow.trianglehead.2.clockwise", filled: true, label: true) { state == .stuck ? FlickLink.shared.restart() : FlickLink.shared.askAgain() }
                case .waiting:
                    if app == .flick { HoodButton(title: "Carry on", symbol: "arrow.up.right", filled: true, label: true) { FlickLink.shared.showSetup() } }
                    else if app == .tandem { if let trouble = TandemService.shared.trouble { HoodButton(title: trouble.button, symbol: "arrow.up.right", filled: true, label: true, action: trouble.act) } }
                    else if !roomy { HoodButton(title: "Add a device", symbol: "plus", filled: true, label: true) { AppModel.shared.settings.show(app.rawValue) } }
                case .on:
                    if roomy {
                        HoodButton(title: "Open", symbol: "arrow.up.right", filled: true, label: true) {
                            let page = switch app { case .flick: "flick"; case .clipsync: "clipboard"; case .tandem: "minicast" }
                            AppModel.shared.notch.select(page)
                        }
                    }
                }
                // One button for all of them, so it stays put while the state changes beside it.
                if leaves(state) { HoodButton(title: off, symbol: offSymbol, label: roomy && state != .old) { withAnimation(Motion.page) { app.disconnect(); asked += 1 } } }
            }
        }
        .padding(roomy ? 16 : 12).frame(maxWidth: .infinity, alignment: .leading).well(radius: roomy ? 22 : 18)
        .animation(Motion.page, value: busy).animation(Motion.page, value: state)
        .onReceive(AppComings.center.publisher(for: AppComings.opened)) { _ in asked += 1 }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in asked += 1 }
        .accessibilityElement(children: .contain).accessibilityLabel(app.name)
    }

    private func leaves(_ state: ConnectedApp.State) -> Bool { state != .missing && state != .found && !(state == .old && app == .flick && app.comes) }
    private func mark(_ state: ConnectedApp.State) -> (String, String)? {
        switch state {
        case .waiting: ("circle.dotted", app == .flick ? "Not finished" : app == .clipsync ? "No device yet" : TandemService.shared.problem == nil ? "Needs Tailscale" : "Not working")
        case .opening: ("circle.dotted", "Opening…")
        case .closed: ("moon.zzz", "Closed")
        case .stuck: ("exclamationmark.circle", "Not answering")
        case .refused: ("hand.raised", "Not allowed")
        case .on: ("checkmark.circle.fill", app.isSwitch ? "On" : "Connected")
        case .missing, .found, .old: nil
        }
    }
    private var off: String { app.isSwitch ? "Turn off" : "Disconnect" }
    private var offSymbol: String { app.isSwitch ? "power" : "xmark" }

    private func words(_ state: ConnectedApp.State) -> String {
        switch state {
        case .missing: roomy ? app.blurb + (app.installs.map { " " + $0 } ?? " It isn’t on this Mac.") : app.blurb
        case .found where !app.yours: roomy ? "Comes with Nook. " + app.means : app.blurb
        case .found where app.isSwitch: roomy ? "Comes with Nook, and takes over from the \(app.name) app when that isn’t open. " + app.means : app.blurb
        case .found: roomy ? "It’s on this Mac. " + app.means : "On this Mac. " + app.blurb
        case .waiting where app == .tandem: TandemService.shared.problem ?? TandemService.shared.trouble?.text ?? "It will try again by itself."
        case .waiting where app == .flick && FlickLink.shared.stage == .asking: "Flick is asking whether Nook may show it. Press Allow there and it is here."
        case .waiting: app == .flick ? "Flick is open and wants a minute with you first. Then it is here." : "It is on. Add your phone or another computer, and copies pass between them."
        case .closed: roomy ? "Flick is connected and closed. Open it here, or press its place in the notch." : app.blurb
        case .opening: "It joins the notch by itself. The first time after an update takes a little longer."
        case .stuck: "Flick is open but isn’t answering Nook. Opening it again usually puts that right."
        case .refused: "You didn’t let Nook show Flick when Flick asked. It can ask once more."
        case .on: roomy ? app.means + (app.comes ? " It is updated with Nook." : "") : app.blurb
        case .old where app == .flick && app.comes: "The Flick that is open is older than Nook. The one in Nook takes over, with the same settings and sign-in."
        case .old: "The one on this Mac is from before it could connect to Nook. Update it to carry on."
        }
    }
}

/// Its page in Settings: connect first, then everything it can be told.
struct ConnectedPage: View {
    let app: ConnectedApp
    @State private var changed = 0
    var body: some View {
        let _ = changed, on = app.connected
        VStack(alignment: .leading, spacing: 22) {
            ConnectCard(app: app)
            if on {
                switch app {
                case .flick: tool("flick")
                case .clipsync: ClipSyncSettings()
                case .tandem: tool("minicast")
                }
            } else if app == .tandem { AppModel.shared.tool("minicast")?.settings() }
        }
        .animation(Motion.page, value: on)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in if app.connected != on { changed += 1 } }
    }
    @ViewBuilder private func tool(_ id: String) -> some View {
        Form {
            Section { LabeledContent { HoodRecorder(key: Strip.shortcut(id)) } label: { Text("Shortcut"); Text("Opens or closes it").font(.system(size: 11.5)).foregroundStyle(.secondary) } }
        }
        if !LiveKind.of(id).isEmpty { LiveSwitches(tool: id) }
        if let tool = AppModel.shared.tool(id) { tool.settings() }
    }
}

private struct ClipSyncSettings: View {
    @State private var host = SyncHost.shared
    @AppStorage(Pref.syncRest) private var unused = 0
    @AppStorage(Pref.trayShare) private var shareTray = false
    @AppStorage(Pref.trayTell) private var tell = true
    var body: some View {
        Form {
            Section {
                switch host.stage {
                case .on, .starting: SyncDevices().padding(.vertical, 12)
                case .busy:
                    LabeledContent { Button("Use it here instead") { host.start(takeOver: true) } } label: { Text("ClipSync is already running by itself") }
                    Note("Only one can look after your devices at a time. They stay paired either way.")
                case .off: LabeledContent(host.problem ?? "Sharing is resting") { Button("Start again") { host.start() } }
                case .missing, .old: Note("Install or update ClipSync above, then your devices appear here.")
                }
            } header: { Text("Your devices") } footer: { Note("Text and pictures go both ways. Passwords copied from a password manager are never sent, and files go only if you share your tray.") }
            Section {
                Toggle("Keep the same tray on all of them", isOn: Binding(get: { shareTray }, set: { host.shareTray($0) }))
                if shareTray { Toggle("Tell me when a file arrives", isOn: $tell) }
            } header: { Text("Files") } footer: { Note("Put a file in the notch’s tray and it is in the tray on your other computers and on your phone’s page. Taking it out takes it out everywhere, and the original stays where it was. Right-click a device above to leave it out.") }
            Section {
                Choose("Rest when no device has been around for", selection: $unused, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: unused) { host.used() }
                if host.sharing { Note("With the tray shared it stays on, so files can arrive.") }
                else if unused == 0 { Note("It waits quietly for your devices and costs almost nothing while it does. What you copy while one is away is there when it comes back.") }
                else { Note(host.ends.map { "Nothing is connected, so it rests at \($0.formatted(date: .omitted, time: .shortened)). Copying something or opening Clipboard wakes it." } ?? "Copying something or opening Clipboard wakes it again.") }
            }
            if let older = SyncHost.older {
                Section {
                    LabeledContent { Button("Quit it") { older.terminate() } } label: { Text("The older ClipSync app is open too") }
                    Note(host.devices.isEmpty ? "It keeps its own list of devices. Add them here first, then quit it: Nook does its job." : "Nook does its job now. With both on, everything you copy is sent twice.")
                }
            }
            Section("What the other device needs") {
                Text("A phone: nothing. Scan the code once, and keep the page it opens.")
                Text("Another computer: Nook with ClipSync turned on, or ClipSync by itself on Windows and Linux.")
            }
            Section { DisclosureGroup("Two Macs that only have Nook") { SyncControls().padding(.bottom, 8) } }
        }
        .onAppear { host.resume() }
    }
}

// MARK: - Asking once

/// Notices an app Nook could work with, and asks about it one time.
enum ConnectPrompt {
    private static var watching: NSObjectProtocol?
    private static func key(_ app: ConnectedApp) -> String { "connect.asked." + app.rawValue }
    private static var fresh: [ConnectedApp] { ConnectedApp.allCases.filter { $0.yours && !$0.connected && !Pref.bool(key($0)) } }

    static func start() {
        // Once you have settled in, and again when one of them is opened for the first time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { ask() }
        watching = AppComings.center.addObserver(forName: AppComings.opened, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? ""
            MainActor.assumeIsolated {
                guard FlickLink.identifiers.contains(id) || id == Companion.clipSync.identifier || id == Companion.tandem.identifier else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { ask() }
            }
        }
    }
    /// The welcome shows them all, so there is nothing left to ask about.
    static func settled() { ConnectedApp.allCases.filter(\.yours).forEach { UserDefaults.standard.set(true, forKey: key($0)) } }

    private static func ask() {
        let found = fresh
        guard Pref.bool(Pref.onboarded), let first = found.first, !AppModel.shared.notch.state.open else { return }
        settled()
        let names = found.map(\.name).formatted(.list(type: .and)), one = found.count == 1
        Alerts.card(.init(symbol: first.symbol, tint: .white, title: one ? "\(names) is on this Mac" : "\(names) are on this Mac",
                          subtitle: one ? first.means : "Connect them to use them from the notch. They keep working by themselves too.",
                          actions: [.init(id: "no", title: "Not now"), .init(id: "look", title: one ? "Tell me more" : "Choose…"), .init(id: "yes", title: one ? "Connect" : "Connect them all", prominent: true)], tag: "connect")) { id in
            switch id {
            case "yes": found.forEach { $0.connect() }; if one, first == .flick { AppModel.shared.notch.select("flick") }
            case "look": AppModel.shared.settings.show(first.rawValue)
            default: break
            }
        }
    }
}
