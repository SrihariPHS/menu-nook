import AppKit
#if !PORT
import CoreImage.CIFilterBuiltins
#endif
import NookCore
import SwiftUI

/// ClipSync, run by Nook: copies pass between this Mac, your phone and your other computers. Nook
/// starts ClipSync's own program while it is wanted and they talk over a pipe, so nothing else
/// listens and ClipSync's pairings stay its own. Nook watches the clipboard already, so ClipSync doesn't.
@Observable
final class SyncHost {
    static let shared = SyncHost()

    /// `busy`: ClipSync is already running by itself. `old`: a ClipSync from before it could do this.
    enum Stage { case missing, off, starting, on, busy, old }
    struct Device: Identifiable, Equatable {
        let id: String, name: String, phone: Bool, here: Bool, on: Bool
        var symbol: String { phone ? "iphone" : name.localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer" }
    }
    struct Invite: Equatable { var url = "", other = "", code = "", address = ""; var until = Date.distantFuture }

    private(set) var stage = Stage.off
    private(set) var devices: [Device] = []
    private(set) var filesOn: Bool?
    private(set) var folder = ""
    private(set) var phoneOn = false
    /// This Mac joined another computer's ClipSync rather than passing copies on itself.
    private(set) var joined = false
    private(set) var phone: Invite?
    private(set) var computer: Invite?
    private(set) var problem: String?
    private(set) var ends: Date?
    /// Someone new is connected, to say so where the code was.
    private(set) var welcomed: String?

    @ObservationIgnored var receive: ((String?, Data?) -> Void)?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var lines = LineReader(limit: 14_000_000)
    @ObservationIgnored private var rest: DispatchSourceTimer?
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var wantsPhone = false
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
    static var installed: URL? { Windows.values("app.find", ["file": "clipsync.exe"]).text("path").map { URL(filePath: $0) } }
    #else
    static let inside = { let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/clipsync"); return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil }()
    /// One you installed yourself. It shares its pairings with Nook's.
    static var installed: URL? {
        ["\(NSHomeDirectory())/.local/bin/clipsync", "/opt/homebrew/bin/clipsync", "/usr/local/bin/clipsync"].first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }
    #endif
    var anyoneHere: Bool { devices.contains { $0.here && $0.on } }
    var active: Bool { stage == .on || stage == .starting }

    // MARK: On and off

    /// With Nook, if you left it on.
    func resume() { if Self.wanted { start() } else if stage == .off || stage == .missing { stage = Self.binary == nil ? .missing : .off } }

    func start(takeOver: Bool = false) {
        guard process == nil else { return }
        guard let binary = Self.binary else { stage = .missing; return }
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
    }

    func stop() {
        rest?.cancel(); rest = nil
        // Closing its input is how it is told to go; it saves and leaves by itself.
        try? input?.close()
        round += 1
        (process, input, ends, phone, computer, welcomed) = (nil, nil, nil, nil, nil, nil)
        devices = devices.map { .init(id: $0.id, name: $0.name, phone: $0.phone, here: false, on: $0.on) }
        stage = Self.binary == nil ? .missing : .off
    }

    func turn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.syncOn)
        // The clipboard history is what notices a copy.
        if on, !Strip.isOn("clipboard") { Strip.set("clipboard", true) }
        if on { start() } else { stop() }
    }

    private func ended(_ code: Int32, _ mine: Int) {
        guard mine == round else { return }
        let before = stage
        (process, input) = (nil, nil)
        rest?.cancel(); rest = nil
        (phone, computer, ends) = (nil, nil, nil)
        if code == 3 || before == .busy { stage = .busy; return }
        // It left without a word: one that doesn't know how to be hosted.
        if before == .starting { stage = .old; return }
        stage = .off
        problem = "ClipSync stopped. Turn it on again to carry on sharing."
    }

    // MARK: Talking to it

    private func send(_ d: [String: Any]) {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: d) else { return }
        data.append(10)
        // A picture can fill the pipe, and nothing here may wait for that.
        let body = data
        Self.writes.async { try? input.write(contentsOf: body) }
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
            guard configured else { return send(["do": "setup", "name": Self.name]) }
            withAnimation(Motion.page) {
                stage = .on
                joined = text("role") == "client"
                filesOn = d["files"] as? Bool
                folder = text("folder")
                phoneOn = d["phoneOn"] as? Bool ?? false
                devices = (d["devices"] as? [[String: Any]] ?? []).compactMap { v in
                    guard let id = v["id"] as? String else { return nil }
                    return Device(id: id, name: v["name"] as? String ?? "A device", phone: v["kind"] as? String == "phone", here: v["online"] as? Bool ?? false, on: v["on"] as? Bool ?? true)
                }
            }
            if phoneOn, wantsPhone { wantsPhone = false; send(["do": "phone-invite"]) }
            used()
        case "phone-invite": withAnimation(Motion.page) { (welcomed, phone) = (nil, Invite(url: text("url"), other: text("otherURL"), until: until())) }
        case "invite": withAnimation(Motion.page) { (welcomed, computer) = (nil, Invite(code: text("code"), address: text("address"), until: until())) }
        case "paired":
            withAnimation(Motion.page) { (phone, computer, welcomed) = (nil, nil, text("name")) }
            Haptic.tick(major: true)
        case "clip":
            used()
            if text("kind") == "text" { receive?(text("text"), nil) } else { receive?(nil, Data(base64Encoded: text("png"))) }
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
        guard stage == .on, !devices.isEmpty else { return }
        if let text { send(["do": "clip", "text": text]) } else if let png { send(["do": "clip", "png": png.base64EncodedString()]) }
        used()
    }
    func addPhone() {
        problem = nil
        if phoneOn { send(["do": "phone-invite"]) } else { wantsPhone = true; send(["do": "phone", "on": true]) }
    }
    func addComputer() { problem = nil; send(["do": "invite"]) }
    /// This Mac stops passing copies on and uses another computer's ClipSync instead.
    func join(_ address: String, code: String) {
        problem = nil
        if configured { send(["do": "reset"]) }
        send(["do": "join", "name": Self.name, "address": address.trimmingCharacters(in: .whitespaces), "code": code])
    }
    func shareFiles(_ on: Bool) { send(["do": "set", "id": "local", "what": "files", "on": on]) }
    func set(_ d: Device, on: Bool) { send(["do": "set", "id": d.id, "what": "sync", "on": on]) }
    func forget(_ d: Device) {
        send(["do": "forget", "id": d.id])
        // The last phone gone, so there's no page to keep open for one.
        if d.phone, !devices.contains(where: { $0.phone && $0.id != d.id }) { send(["do": "phone", "on": false]) }
    }
    func closeInvite() { withAnimation(Motion.page) { (phone, computer, welcomed, problem) = (nil, nil, nil, nil) } }

    // MARK: When it isn't used

    func used() {
        rest?.cancel(); rest = nil
        ends = stage == .on ? OnDemand.ends(after: Pref.int(Pref.clipSyncUnused, 240), inUse: anyoneHere || phone != nil || computer != nil, from: .now) : nil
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
                if let sharing = host.filesOn {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle("Share Nook Shared", isOn: Binding(get: { sharing }, set: { host.shareFiles($0) }))
                                .toggleStyle(HoodSwitch())
                            if sharing {
                                HoodButton(title: "Open folder", symbol: "folder", label: true) {
                                    NSWorkspace.shared.open(URL(fileURLWithPath: host.folder, isDirectory: true))
                                }
                            }
                        }
                        Text("Copies existing and new files up to 8 MB to paired computers on this network. Turn on here and on the main computer. Existing names stay unchanged.")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(host.devices) { DeviceRow(device: $0) }
                if host.devices.isEmpty { Text("Nothing to share with yet. Add your phone or another computer.").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                HStack(spacing: 8) {
                    if !host.joined {
                        HoodButton(title: "Add a phone", symbol: "qrcode", filled: true, label: true) { host.addPhone() }
                        HoodButton(title: "Add a computer", symbol: "plus", label: true) { host.addComputer() }
                    }
                    if host.devices.isEmpty || host.joined { HoodButton(title: host.joined ? "Join a different one" : "Join one that has ClipSync", symbol: "arrow.right.circle", label: true) { withAnimation(Motion.page) { joining = true } } }
                }
            }
            if let problem = host.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).transition(.blurFade) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.page, value: host.devices)
        .animation(Motion.page, value: host.problem)
    }

    private func computer(_ invite: SyncHost.Invite) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("On the other computer").font(.system(size: 15, weight: .semibold))
            Text("In Nook: Settings, ClipSync, “Join one that has ClipSync”. On Windows or Linux: run “clipsync setup” and choose to join. Then enter these.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { fact("Address", invite.address); fact("Code", invite.code) }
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
            Text("Join the computer that has ClipSync").font(.system(size: 15, weight: .semibold))
            Text("There, choose Add a computer (or run “clipsync invite”). It shows an address and a code.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                WellField(prompt: "Address", symbol: "desktopcomputer", text: $address, focus: $typing)
                TextField("Code", text: $code).textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).padding(.horizontal, 13).frame(height: 36).well(radius: 18).privacySensitive()
            }
            HStack(spacing: 8) {
                HoodButton(title: "Join", symbol: "checkmark", filled: true, label: true) { host.join(address, code: code); code = ""; withAnimation(Motion.page) { joining = false } }.disabled(address.isEmpty || code.isEmpty).opacity(address.isEmpty || code.isEmpty ? 0.5 : 1)
                HoodButton(title: "Cancel", symbol: "xmark", label: true) { withAnimation(Motion.page) { joining = false } }
            }
        }
    }
}

private struct DeviceRow: View {
    let device: SyncHost.Device
    var body: some View {
        HStack(spacing: 12) {
            Glyph(device.symbol).font(.system(size: 17, weight: .medium)).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(!device.on ? "Paused" : device.here ? "Connected" : device.phone ? "Open the page on your phone to connect" : "Not connected right now").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
            }
            Spacer(minLength: 8)
            HoodButton(title: "Forget \(device.name)", symbol: "xmark") { SyncHost.shared.forget(device) }
            Toggle(isOn: Binding(get: { device.on }, set: { SyncHost.shared.set(device, on: $0) })) { EmptyView() }.toggleStyle(HoodSwitch()).accessibilityLabel("Share with \(device.name)")
        }
        .padding(.horizontal, 12).frame(height: 50).background(.white.opacity(0.07), in: .rect(cornerRadius: 15, style: .continuous))
        .privacySensitive()
    }
}

/// The square to point a phone's camera at.
private struct PhoneInvite: View {
    let invite: SyncHost.Invite
    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            if let code = Self.square(invite.url) {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 148, height: 148).padding(11).background(.white, in: .rect(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("Code to scan with your phone")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Point your phone’s camera at this").font(.system(size: 16, weight: .semibold))
                Text("Open the link it finds. Your phone has to be on the same Wi-Fi as this Mac. Then add the page to your home screen to keep it.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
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
