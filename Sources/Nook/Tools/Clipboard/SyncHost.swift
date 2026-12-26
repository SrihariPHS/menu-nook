import AppKit
#if !PORT
import CoreImage.CIFilterBuiltins
import Network
#endif
import NookCore
import SwiftUI

/// ClipSync, run by Nook: copies and the files in the tray pass between this Mac, your phone and your other computers. Nook
/// starts ClipSync's own program while it is wanted and they talk over a pipe, so nothing else
/// listens and ClipSync's pairings stay its own. Nook watches the clipboard already, so ClipSync doesn't.
@Observable
final class SyncHost {
    static let shared = SyncHost()

    /// `busy`: ClipSync is already running by itself. `old`: a ClipSync from before it could do this.
    enum Stage { case missing, off, starting, on, busy, old }
    struct Device: Identifiable, Equatable {
        let id: String, name: String, phone: Bool, here: Bool, on: Bool
        /// Files may go to it, and it takes them now: its tray is shared too.
        var files = true, shares = false
        var symbol: String { phone ? "iphone" : name.localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer" }
    }
    /// `away` is the same thing over Tailscale, which works from anywhere.
    struct Invite: Equatable { var url = "", away = "", code = "", address = ""; var until = Date.distantFuture }
    /// A computer that is showing a code now, on this network or your Tailscale.
    struct Found: Equatable, Identifiable { let name: String, address: String, away: Bool; var id: String { address } }

    private(set) var stage = Stage.off
    private(set) var devices: [Device] = []
    /// The tray is shared: the same files here, on your phone and on your other computers.
    private(set) var filesOn = false
    /// What is on the shared shelf, newest first.
    private(set) var shelf: [ShelfFile] = []
    private(set) var found: [Found] = []
    private(set) var looking = false
    private(set) var phoneOn = false
    /// This Mac joined another computer's ClipSync rather than passing copies on itself.
    private(set) var joined = false
    private(set) var phone: Invite?
    private(set) var computer: Invite?
    private(set) var problem: String?
    private(set) var ends: Date?
    /// Someone new is connected, to say so where the code was.
    private(set) var welcomed: String?
    /// Another of your computers is showing a code, and this one isn't connected to any yet.
    private(set) var offer: Found?

    /// What was copied on another device while this one was away. `now`: recent enough to still be what you'd paste.
    struct Missed { let text: String?, png: Data?, from: String, at: Date, now: Bool }
    /// The words or the picture, and the device it is from.
    @ObservationIgnored var receive: ((String?, Data?, String) -> Void)?
    @ObservationIgnored var missed: (([Missed]) -> Void)?
    /// The last thing copied while ClipSync was resting or starting.
    @ObservationIgnored private var held: (text: String?, png: Data?)?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var began = Date.distantPast
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var lines = LineReader(limit: 14_000_000)
    @ObservationIgnored private var rest: DispatchSourceTimer?
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var wantsPhone = false
    @ObservationIgnored private var share = JSONStore<TrayShare>.appSupport("tray-share").load().value ?? TrayShare()
    @ObservationIgnored private var me = ""
    /// Files seen on the shelf since it started, so only ones that arrive after that are announced.
    @ObservationIgnored private var known: Set<String>?
    /// The list has been read once. Before that, an empty one would look like everything was taken off.
    @ObservationIgnored private var heardShelf = false
    #if !PORT
    @ObservationIgnored private var road: NWPathMonitor?
    #endif
    @ObservationIgnored private var round = 0

    static var wanted: Bool { Pref.bool(Pref.syncOn) }
    static var binary: URL? {
        // Checks use a stand-in.
        if let test = ProcessInfo.processInfo.environment["NOOK_CLIPSYNC"] { return test.isEmpty ? nil : URL(filePath: test) }
        return inside ?? installed
    }
    /// The one that comes with Nook, updated whenever Nook is.
    #if PORT
    static let inside: URL? = { let url = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().appending(path: "clipsync.exe"); return FileManager.default.fileExists(atPath: url.path) ? url : nil }()
    /// One you installed yourself. Windows can find Nook's own just as well, which is not that.
    static var installed: URL? {
        guard let path = Windows.values("app.find", ["file": "clipsync.exe"]).text("path") else { return nil }
        let found = URL(filePath: path).standardizedFileURL
        return found.path.lowercased() == inside?.standardizedFileURL.path.lowercased() ? nil : found
    }
    #else
    static let inside = { let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/clipsync"); return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil }()
    /// One you installed yourself. It shares its pairings with Nook's.
    static var installed: URL? {
        ["\(NSHomeDirectory())/.local/bin/clipsync", "/opt/homebrew/bin/clipsync", "/usr/local/bin/clipsync"].first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }
    #endif
    var anyoneHere: Bool { devices.contains { $0.here && $0.on } }
    var active: Bool { stage == .on || stage == .starting }
    /// On, with nothing to pass copies to: easily taken for working.
    var unconnected: Bool { Self.wanted && stage == .on && devices.isEmpty }
    /// The first ClipSync, an app of its own. Its copies and these would cross.
    static var older: NSRunningApplication? {
        #if PORT
        nil
        #else
        Companion.clipSync.running
        #endif
    }

    // MARK: On and off

    /// With Nook, if you left it on.
    func resume() { if Self.wanted { start() } else if stage == .off || stage == .missing { stage = Self.binary == nil ? .missing : .off } }

    /// The screen is back on: whoever is around is looked for at once.
    func woke() {
        guard Self.wanted else { return }
        // Another ClipSync had them: it may have been closed since.
        if process == nil, stage == .off || stage == .busy { start() } else { send(["do": "wake"]) }
    }

    func start(takeOver: Bool = false) {
        guard process == nil else { return }
        guard let binary = Self.binary else { stage = .missing; return }
        // Turned off a moment ago, and that one is still letting go.
        if Helpers.wait("clipsync", then: { [weak self] in self?.start(takeOver: takeOver) }) { (problem, stage) = (nil, .starting); return }
        began = .now
        (problem, stage, configured) = (nil, .starting, false)
        lines = LineReader(limit: 14_000_000)
        round += 1
        let mine = round, p = Process(), to = Pipe(), from = Pipe()
        p.executableURL = binary
        p.arguments = takeOver ? ["host", "--take-over"] : ["host"]
        (p.standardInput, p.standardOutput, p.standardError) = (to, from, FileHandle.nullDevice)
        from.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in SyncHost.shared.hear(data, mine) }
        }
        p.terminationHandler = { p in let code = p.terminationStatus; Task { @MainActor in SyncHost.shared.ended(code, mine) } }
        #if !PORT
        _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        do { try p.run() } catch { stage = .off; problem = "ClipSync couldn’t start. \(error.localizedDescription)"; return }
        (process, input) = (p, to.fileHandleForWriting)
        followNetwork()
    }

    /// At home, out, and back: ClipSync tries again as soon as there is a new way through, and rarely otherwise.
    private func followNetwork() {
        #if !PORT
        road?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in if path.status == .satisfied { Task { @MainActor in SyncHost.shared.send(["do": "wake"]) } } }
        monitor.start(queue: .global(qos: .utility))
        road = monitor
        #endif
    }
    private func leaveNetwork() {
        #if !PORT
        road?.cancel(); road = nil
        #endif
    }

    func stop() {
        rest?.cancel(); rest = nil
        // It saves and leaves by itself.
        if let process { Helpers.leave("clipsync", process, input) } else { Helpers.wait("clipsync", then: nil) }
        leaveNetwork()
        round += 1
        (process, input, ends, phone, computer, welcomed, offer, held) = (nil, nil, nil, nil, nil, nil, nil, nil)
        devices = devices.map { .init(id: $0.id, name: $0.name, phone: $0.phone, here: false, on: $0.on, files: $0.files) }
        (shelf, known, heardShelf, found, looking) = ([], nil, false, [], false)
        share.rest()
        stage = Self.binary == nil ? .missing : .off
    }

    func turn(_ on: Bool) {
        let d = UserDefaults.standard
        guard !on else {
            d.set(true, forKey: Pref.syncOn)
            // The clipboard history is what notices a copy.
            if !Strip.isOn("clipboard") { Strip.set("clipboard", true); d.set(true, forKey: Pref.syncClipboard) }
            if Pref.bool(Pref.syncKept) { d.set(false, forKey: Pref.syncKept); d.set(true, forKey: Pref.clipSyncKeep); ClipSession.shared.resume() }
            return start()
        }
        // Stopped before anything is saved: Clipboard hears of every setting that changes, and stops what it finds running.
        // The pairing between two Nooks goes too, and so does a history that was only on for this.
        tries = 0
        stop()
        ClipSession.shared.stop()
        d.set(false, forKey: Pref.syncOn)
        d.set(false, forKey: Pref.trayShare)
        if Pref.bool(Pref.clipSyncKeep) { d.set(false, forKey: Pref.clipSyncKeep); d.set(true, forKey: Pref.syncKept) }
        if Pref.bool(Pref.syncClipboard) { d.set(false, forKey: Pref.syncClipboard); Strip.set("clipboard", false) }
    }

    private func ended(_ code: Int32, _ mine: Int) {
        guard mine == round else { return }
        let before = stage
        (process, input) = (nil, nil)
        leaveNetwork()
        rest?.cancel(); rest = nil
        (phone, computer, ends) = (nil, nil, nil)
        (shelf, known, heardShelf, found, looking) = ([], nil, false, [], false)
        share.rest()
        if code == 3 || before == .busy { stage = .busy; return }
        // It left without a word: one that doesn't know how to be hosted.
        if before == .starting { stage = .old; return }
        stage = .off
        if Date.now.timeIntervalSince(began) > 600 { tries = 0 }
        // It comes back by itself. Only when that keeps failing is it yours to deal with.
        guard Self.wanted, tries < 3 else { problem = "ClipSync stopped. Turn it on again to carry on sharing."; return }
        tries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + [2, 15, 60][tries - 1]) { [weak self] in
            MainActor.assumeIsolated { if let self, self.process == nil, self.stage == .off, Self.wanted { self.start() } }
        }
    }

    // MARK: Talking to it

    private func send(_ d: [String: Any]) {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: d) else { return }
        data.append(10)
        // A picture can fill the pipe, and nothing here may wait for that.
        let body = data
        Self.writes.async { try? input.write(contentsOf: body) }
    }
    /// A picture takes a moment to encode, so that is done over there too.
    private func send(png: Data) {
        guard let input else { return }
        Self.writes.async { try? input.write(contentsOf: pictureLine(png)) }
    }
    private static let writes = DispatchQueue(label: "nook.clipsync", qos: .userInitiated)

    private func hear(_ data: Data, _ mine: Int) {
        guard mine == round else { return }
        guard let whole = lines.add(data) else { return stop() }
        for line in whole { if let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { took(d) } }
    }

    private func took(_ d: [String: Any]) {
        func text(_ key: String) -> String { d[key] as? String ?? "" }
        func until() -> Date { (try? Date(text("expires"), strategy: .iso8601)) ?? .now.addingTimeInterval(300) }
        switch text("event") {
        case "status":
            configured = d["configured"] as? Bool ?? false
            guard configured else { me = ""; return send(["do": "setup", "name": Self.name]) }
            me = text("id")
            withAnimation(Motion.page) {
                stage = .on
                joined = text("role") == "client"
                filesOn = d["shelf"] as? Bool ?? false
                phoneOn = d["phoneOn"] as? Bool ?? false
                devices = (d["devices"] as? [[String: Any]] ?? []).compactMap { v in
                    guard let id = v["id"] as? String else { return nil }
                    return Device(id: id, name: v["name"] as? String ?? "A device", phone: v["kind"] as? String == "phone", here: v["online"] as? Bool ?? false, on: v["on"] as? Bool ?? true, files: v["files"] as? Bool ?? true, shares: v["shelf"] as? Bool ?? false)
                }
            }
            // Changed while ClipSync was away, or before it was up.
            if Pref.bool(Pref.trayShare) != filesOn { send(["do": "set", "id": "local", "what": "files", "on": !filesOn]) }
            if !devices.isEmpty {
                offer = nil
                if let held { self.held = nil; share(text: held.text, png: held.png) }
            }
            if phoneOn, wantsPhone { wantsPhone = false; send(["do": "phone-invite"]) }
            used()
        case "phone-invite": withAnimation(Motion.page) { (welcomed, phone) = (nil, Invite(url: text("url").isEmpty ? text("awayURL") : text("url"), away: text("url").isEmpty ? "" : text("awayURL"), until: until())) }
        case "invite": withAnimation(Motion.page) { (welcomed, computer) = (nil, Invite(away: text("awayAddress"), code: text("code"), address: text("address"), until: until())) }
        case "paired":
            withAnimation(Motion.page) { (phone, computer, welcomed) = (nil, nil, text("name")) }
            Haptic.tick(major: true)
        case "clip":
            used()
            if text("kind") == "text" { receive?(text("text"), nil, text("from")) } else { receive?(nil, Data(base64Encoded: text("png")), text("from")) }
        case "missed":
            used()
            missed?((d["clips"] as? [[String: Any]] ?? []).compactMap { v in
                let words = v["text"] as? String, png = (v["png"] as? String).flatMap { Data(base64Encoded: $0) }
                guard words != nil || png != nil, let at = v["at"] as? Double else { return nil }
                return Missed(text: words, png: png, from: v["from"] as? String ?? "", at: Date(timeIntervalSince1970: at / 1000), now: v["now"] as? Bool ?? false)
            })
        case "waiting":
            guard devices.isEmpty, !text("name").isEmpty, !text("address").isEmpty else { return }
            let one = Found(name: text("name"), address: text("address"), away: text("via") == "tailscale")
            offer = one
            Alerts.clear("clipsync")
            Alerts.card(.init(symbol: "link", tint: .white, title: "Connect to \(one.name)?", subtitle: "Type the code it is showing, and what you copy on one is on the other.",
                              actions: [.init(id: "no", title: "Not now"), .init(id: "yes", title: "Type the code", prominent: true)], tag: "clipsync")) { [weak self] in
                if $0 == "yes" { AppModel.shared.notch.hide(); AppModel.shared.settings.show("clipsync") } else { self?.offer = nil }
            }
        case "joined": withAnimation(Motion.page) { (welcomed, problem) = (text("name"), nil) }; Haptic.tick(major: true)
        case "nearby":
            let list = (d["computers"] as? [[String: Any]] ?? []).compactMap { v -> Found? in
                guard let name = v["name"] as? String, let address = v["address"] as? String else { return nil }
                return Found(name: name, address: address, away: v["via"] as? String == "tailscale")
            }
            withAnimation(Motion.page) { (found, looking) = (list, false) }
        case "shelf":
            guard d["on"] as? Bool == true else { (shelf, known, heardShelf) = ([], nil, false); return }
            heardShelf = true
            let list = (d["items"] as? [[String: Any]] ?? []).compactMap(ShelfFile.init)
            withAnimation(Motion.layout) { shelf = list }
            reconcile()
            announce()
            used()
        case "shelf-problem": share.refuse(text("path"), text("message")); trayShare += 1
        case "error": wantsPhone = false; withAnimation(Motion.page) { problem = text("message") }
        case "busy": stage = .busy
        default: break
        }
    }
    #if PORT
    private static var name: String { String(ProcessInfo.processInfo.hostName.prefix(60)) }
    #else
    private static var name: String { String((Host.current().localizedName ?? "This Mac").prefix(60)) }
    #endif

    // MARK: What you do

    func share(text: String? = nil, png: Data? = nil) {
        guard Self.wanted else { return }
        // Resting, or on its way: it is woken, and gets the newest of these once it is up.
        guard stage == .on else {
            if stage == .off || stage == .starting { held = (text, png) }
            if stage == .off, process == nil { start() }
            return
        }
        guard !devices.isEmpty else { return }
        if let text { send(["do": "clip", "text": text]) } else if let png { send(png: png) }
        used()
    }
    func addPhone() {
        problem = nil
        if phoneOn { send(["do": "phone-invite"]) } else { wantsPhone = true; send(["do": "phone", "on": true]) }
    }
    // MARK: The shared tray

    /// Bumped when what can't be shared changes, so the tray says so.
    private(set) var trayShare = 0
    private var tray: NotchController.Tray { AppModel.shared.notch.tray }
    var sharing: Bool { filesOn && stage == .on && Pref.bool(Pref.trayShare) }

    /// Turns sharing on or off. On brings ClipSync up too, since nothing can be shared without it.
    func shareTray(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.trayShare)
        problem = nil
        share.rest()
        if on, !active { turn(true) } else { send(["do": "set", "id": "local", "what": "files", "on": on]) }
        if !on { (shelf, known, heardShelf) = ([], nil, false) }
    }
    /// The tray changed here.
    func trayChanged() {
        guard Pref.bool(Pref.trayShare) else { return }
        // Resting, or another ClipSync has it: what changed is caught up when it is back.
        if stage == .off, Self.wanted { return start() }
        reconcile()
    }
    private func reconcile() {
        guard sharing, heardShelf, !me.isEmpty, !settling else { return }
        settling = true
        defer { settling = false }
        // When the tray itself was lost, so is what was shared from it: the shelf puts the files back. Kept, it would read as
        // everything having been taken out here, and take it off every other device.
        if NotchController.Tray.lost { NotchController.Tray.lost = false; share = TrayShare() }
        let before = share
        let steps = share.sync(files: tray.items.files, shelf: shelf, me: me, folder: Self.copies)
        if !steps.drop.isEmpty || !steps.show.isEmpty {
            withAnimation(Motion.layout) {
                steps.drop.forEach { tray.items.lose($0) }
                if !steps.show.isEmpty { tray.items.add(steps.show) }
            }
        }
        if !steps.put.isEmpty { send(["do": "shelf-add", "paths": steps.put]) }
        steps.takeOff.forEach { send(["do": "shelf-remove", "id": $0]) }
        steps.bringBack.forEach { send(["do": "shelf-restore", "id": $0]) }
        if share != before { try? JSONStore<TrayShare>.appSupport("tray-share").save(share) }
    }
    @ObservationIgnored private var settling = false
    @ObservationIgnored private var told: DispatchWorkItem?
    /// Where ClipSync keeps the files it was sent.
    private static var copies: String {
        if let test = ProcessInfo.processInfo.environment["CLIPSYNC_DIR"] { return test + "/shelf" }
        #if PORT
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["APPDATA"] ?? "").appendingPathComponent("ClipSync-v2/shelf").path
        #else
        return URL.applicationSupportDirectory.appending(path: "ClipSync-v2/shelf").path
        #endif
    }
    /// Says when a file has come from another device, once it is all here. Not for what was there already.
    private func announce() {
        let here = shelf.filter(\.here), ids = Set(here.map(\.id))
        defer { known = ids }
        guard let known, UserDefaults.standard.object(forKey: Pref.trayTell) as? Bool ?? true else { return }
        let new = here.filter { !$0.mine && !known.contains($0.id) }
        guard let first = new.first else { return }
        let notch = AppModel.shared.notch, title = new.count == 1 ? first.name : "\(new.count) files"
        if notch.isOpen { if notch.state.page != "tray" { notch.confirm("\(title) from \(first.from)", symbol: "tray.and.arrow.down.fill") }; return }
        // One card, about the newest, and it goes by itself: the file is in the tray either way.
        Alerts.clear("tray")
        told?.cancel()
        let leave = DispatchWorkItem { Alerts.clear("tray") }
        told = leave
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: leave)
        Alerts.card(.init(symbol: "tray.and.arrow.down.fill", tint: .white, title: title, subtitle: "From \(first.from), in your tray.",
                          actions: [.init(id: "no", title: "OK"), .init(id: "show", title: "Show", prominent: true)], tag: "tray")) { if $0 == "show" { notch.select("tray") } }
    }
    /// Why a file is only on this computer, or nil if it is shared or on its way.
    func alone(_ file: URL) -> String? { _ = trayShare; return sharing ? share.refused[file.standardizedFileURL.path] : nil }
    /// Who a file came from, or nil if it was put in here.
    func sender(_ file: URL) -> String? {
        guard sharing, let id = share.item(for: file), let item = shelf.first(where: { $0.id == id }), !item.mine else { return nil }
        return item.from
    }
    var coming: [ShelfFile] { sharing ? shelf.filter { !$0.here } : [] }
    /// Devices that have the tray now.
    var trayDevices: [Device] { devices.filter { $0.on && $0.files && ($0.phone || $0.shares) } }

    /// Looks for a computer that is showing a code, for a second or two.
    func look() {
        looking = true
        problem = nil
        send(["do": "nearby"])
    }

    func addComputer() { problem = nil; send(["do": "invite"]) }
    /// This Mac stops passing copies on and uses another computer's ClipSync instead.
    func join(_ address: String, code: String) {
        problem = nil
        // What it is paired with now stays until the other computer has said yes.
        send(["do": "join", "replace": true, "name": Self.name, "address": address.trimmingCharacters(in: .whitespaces), "code": code])
    }
    func set(_ d: Device, on: Bool) { send(["do": "set", "id": d.id, "what": "sync", "on": on]) }
    func setFiles(_ d: Device, on: Bool) { send(["do": "set", "id": d.id, "what": "files", "on": on]) }
    func forget(_ d: Device) {
        send(["do": "forget", "id": d.id])
        // The last phone gone, so there's no page to keep open for one.
        if d.phone, !devices.contains(where: { $0.phone && $0.id != d.id }) { send(["do": "phone", "on": false]) }
    }
    func forgetOffer() { offer = nil; Alerts.clear("clipsync") }
    func closeInvite() { withAnimation(Motion.page) { (phone, computer, welcomed, problem) = (nil, nil, nil, nil) } }

    // MARK: When it isn't used

    func used() {
        rest?.cancel(); rest = nil
        ends = stage == .on ? OnDemand.ends(after: Pref.int(Pref.syncRest, 0), inUse: filesOn || anyoneHere || phone != nil || computer != nil, from: .now) : nil
        guard let ends else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + ends.timeIntervalSinceNow, leeway: .seconds(60))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stop() } }
        t.resume()
        rest = t
    }
}

// MARK: - Its devices, and adding one

/// Who copies go to, and how to add a phone or a computer. The same in Settings and on the Clipboard page.
struct SyncDevices: View {
    @State private var host = SyncHost.shared
    @State private var joining = false
    @State private var address = ""
    @State private var code = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let invite = host.phone { PhoneInvite(invite: invite).transition(.blurFade) }
            else if let invite = host.computer { computer(invite).transition(.blurFade) }
            else if joining { join.transition(.blurFade) }
            else {
                if let name = host.welcomed { Label("\(name) is connected. Copy something here to see it there.", systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold)).transition(.blurFade) }
                ForEach(host.devices) { DeviceRow(device: $0) }
                if host.devices.isEmpty { Text("Nothing to share with yet. Add your phone or another computer.").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                HStack(spacing: 8) {
                    if !host.joined {
                        HoodButton(title: "Add a phone", symbol: "qrcode", filled: true, label: true) { host.addPhone() }
                        HoodButton(title: "Add a computer", symbol: "plus", label: true) { host.addComputer() }
                    }
                    if host.devices.isEmpty || host.joined { HoodButton(title: host.joined ? "Join a different one" : "Join another computer", symbol: "arrow.right.circle", label: true) { withAnimation(Motion.page) { joining = true } } }
                    // Phones pair with the computer that passes things on.
                    if host.joined, let hub = host.devices.first(where: { !$0.phone }) { Text("Add phones on \(hub.name)").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.74)) }
                }
            }
            if let problem = host.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).transition(.blurFade) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Another computer is showing a code: here is where it goes.
        .onChange(of: host.offer, initial: true) { _, one in if let one, !joining { (joining, address) = (true, one.address) } }
        .animation(Motion.page, value: host.devices)
        .animation(Motion.page, value: host.problem)
    }

    private func computer(_ invite: SyncHost.Invite) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("On the other computer").font(.system(size: 15, weight: .semibold))
            Text("In Nook, open Settings, ClipSync and choose “Join another computer”. If it isn’t connected to anything yet, it asks you by itself. Type in the code. Without Nook, run “clipsync join NAME ADDRESS”.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            fact("Code", invite.code)
            HStack(spacing: 10) { fact(invite.away.isEmpty ? "Address" : "On this network", invite.address); if !invite.away.isEmpty { fact("With Tailscale", invite.away) } }
            HStack {
                Text("Works once, until \(invite.until.formatted(date: .omitted, time: .shortened)).").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72))
                Spacer()
                HoodButton(title: "Done", symbol: "checkmark", label: true) { host.closeInvite() }
            }
        }
        .privacySensitive()
    }
    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.72))
            Text(value).font(.system(size: 14, weight: .semibold, design: .monospaced)).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private var join: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Join another computer").font(.system(size: 15, weight: .semibold))
            Text("On that one, open Nook’s Settings, ClipSync and choose “Add a computer”. It shows a code.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            ForEach(host.found) { one in
                Press { withAnimation(Motion.page) { address = one.address } } label: {
                    HStack(spacing: 10) {
                        Glyph("desktopcomputer").font(.system(size: 15, weight: .medium)).frame(width: 24)
                        Text(one.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Text(one.away ? "Tailscale" : "On this network").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
                        Spacer()
                        if address == one.address { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                    }
                    .padding(.horizontal, 12).frame(height: 44).background(.white.opacity(address == one.address ? 0.16 : 0.07), in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(SoftPress(scale: 0.98)).accessibilityAddTraits(address == one.address ? .isSelected : [])
            }
            if host.found.isEmpty {
                HStack(spacing: 8) {
                    if host.looking { ProgressView().controlSize(.small); Text("Looking for it…").font(.system(size: 12.5, weight: .medium)) }
                    else {
                        Text("It isn’t showing a code yet, or this network keeps devices apart.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                        Spacer(minLength: 4)
                        HoodButton(title: "Look again", symbol: "arrow.clockwise", label: true) { host.look() }
                    }
                }
                .frame(height: 30)
                WellField(prompt: "Or type its address", symbol: "desktopcomputer", text: $address, focus: $typing)
            }
            TextField("Code", text: $code).textFieldStyle(.plain).font(.system(size: 14, weight: .medium, design: .monospaced)).padding(.horizontal, 13).frame(height: 36).well(radius: 18).privacySensitive()
                .onSubmit(joinNow)
            HStack(spacing: 8) {
                HoodButton(title: "Join", symbol: "checkmark", filled: true, label: true, action: joinNow).disabled(address.isEmpty || code.isEmpty).opacity(address.isEmpty || code.isEmpty ? 0.5 : 1)
                HoodButton(title: "Cancel", symbol: "xmark", label: true) { host.forgetOffer(); address = ""; withAnimation(Motion.page) { joining = false } }
            }
        }
        // Only one there: it is the one you mean.
        .onChange(of: host.found) { _, now in if address.isEmpty, now.count == 1 { address = now[0].address } }
        .onAppear { host.look() }
    }
    private func joinNow() {
        guard !address.isEmpty, !code.isEmpty else { return }
        host.join(address, code: code)
        (code, address) = ("", "")
        host.forgetOffer()
        withAnimation(Motion.page) { joining = false }
    }
}

private struct DeviceRow: View {
    let device: SyncHost.Device
    private var host: SyncHost { .shared }
    private var words: String {
        if !device.on { return "Paused" }
        if !device.here { return device.phone ? "Open the page on your phone to connect" : "Not connected right now" }
        guard host.sharing, device.files else { return "Connected" }
        return device.phone || device.shares ? "Connected, with the same tray" : "Connected. Turn on sharing in its tray too"
    }
    var body: some View {
        HStack(spacing: 12) {
            Glyph(device.symbol).font(.system(size: 17, weight: .medium)).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(words).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
            }
            Spacer(minLength: 8)
            HoodButton(title: "Forget \(device.name)", symbol: "xmark") { SyncHost.shared.forget(device) }
            Toggle(isOn: Binding(get: { device.on }, set: { SyncHost.shared.set(device, on: $0) })) { EmptyView() }.toggleStyle(HoodSwitch()).accessibilityLabel("Share with \(device.name)")
        }
        .padding(.horizontal, 12).frame(height: 50).background(.white.opacity(0.07), in: .rect(cornerRadius: 15, style: .continuous))
        .contextMenu {
            if host.sharing { Toggle("Share the tray with \(device.name)", isOn: Binding(get: { device.files }, set: { host.setFiles(device, on: $0) })) }
            Button("Forget \(device.name)") { host.forget(device) }
        }
        .privacySensitive()
    }
}

/// The square to point a phone's camera at.
private struct PhoneInvite: View {
    let invite: SyncHost.Invite
    /// Over Tailscale rather than this Wi-Fi.
    @State private var away = false
        var body: some View {
        HStack(alignment: .center, spacing: 18) {
            if let code = Self.square(away ? invite.away : invite.url) {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 148, height: 148).padding(11).background(.white, in: .rect(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("Code to scan with your phone")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Point your phone’s camera at this").font(.system(size: 16, weight: .semibold))
                if !invite.away.isEmpty { LensPicker(options: [(false, "On this Wi-Fi"), (true, "Anywhere")], selection: Binding(get: { away }, set: { away = $0 ?? false })) }
                Text(away ? "Your phone needs Tailscale, signed in as you are here. This works at home and away. Open the link, then add the page to your home screen to keep it."
                    : "Open the link it finds. Your phone has to be on the same Wi-Fi as this Mac. Then add the page to your home screen to keep it.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                Text("Works once, until \(invite.until.formatted(date: .omitted, time: .shortened)).").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72))
                HStack(spacing: 8) {
                    HoodButton(title: "Done", symbol: "checkmark", label: true) { SyncHost.shared.closeInvite() }
                    HoodButton(title: "Make a new code", symbol: "arrow.clockwise") { SyncHost.shared.addPhone() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private static func square(_ text: String) -> NSImage? {
        guard !text.isEmpty else { return nil }
        #if PORT
        guard let rows = QRCode.make(text) else { return nil }
        var path = Path()
        for (y, row) in rows.enumerated() { for (x, on) in row.enumerated() where on { path.addRect(CGRect(x: x, y: y, width: 1, height: 1)) } }
        return NSImage(path: path, size: CGSize(width: rows.count, height: rows.count))
        #else
        let filter = CIFilter.qrCodeGenerator()
        (filter.message, filter.correctionLevel) = (Data(text.utf8), "M")
        guard let image = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: image.transformed(by: .init(scaleX: 8, y: 8))), picture = NSImage(size: rep.size)
        picture.addRepresentation(rep)
        return picture
        #endif
    }
}
