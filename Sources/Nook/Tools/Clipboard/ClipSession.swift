import AppKit
import ClipSyncCore
import CryptoKit
import Network
import NookCore
import Security
import SwiftUI

/// One explicitly paired device, only new copies, no history exchange.
/// Nook peers use Network.framework PSK TLS. ClipSync 2 is a hub on any computer, joined with its own
/// encrypted link. The first ClipSync app has a separate, explicitly selected plain TCP mode.
@Observable
final class ClipSession {
    static let shared = ClipSession()
    private(set) var status = "Disconnected"
    private(set) var connected = false
    private(set) var active = false
    private(set) var devices: [NWEndpoint] = []
    private(set) var hostCode = ""
    private(set) var legacy = false
    @ObservationIgnored var receive: ((String?, Data?) -> Void)?
    @ObservationIgnored var onPair: (() -> Void)?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var decoder = FrameDecoder()
    @ObservationIgnored private var hash = ""
    @ObservationIgnored private var remote: String?
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var hosting = false
    @ObservationIgnored private var retry: DispatchWorkItem?
    @ObservationIgnored private var tries = 0

    // MARK: Staying paired (opt-in)

    /// The pairing, kept in the login keychain: the code, which side listens, and the other name.
    private struct Pairing: Codable { var code: String, hosting: Bool, peer: String }
    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.nook.Nook.clipsync",
                                              kSecAttrAccount as String: "pairing"]
    private static var pairing: Pairing? {
        get {
            var found: CFTypeRef?
            let query = item.merging([kSecReturnData as String: true]) { a, _ in a }
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return try? JSONDecoder().decode(Pairing.self, from: data)
        }
        set {
            SecItemDelete(item as CFDictionary)
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
            SecItemAdd(item.merging([kSecValueData as String: data]) { a, _ in a } as CFDictionary, nil)
        }
    }

    func forget() {
        UserDefaults.standard.set(false, forKey: Pref.clipSyncKeep)
        Self.pairing = nil
        Self.hub = nil
        retry?.cancel()
    }

    /// Turned on while connected: remember this one. Off: forget it.
    func keep(_ on: Bool) {
        // A hub stays paired. Forgetting it is its own button.
        guard on else { return secure != nil ? UserDefaults.standard.set(false, forKey: Pref.clipSyncKeep) : forget() }
        UserDefaults.standard.set(true, forKey: Pref.clipSyncKeep)
        if connected, secure == nil { Self.pairing = Pairing(code: key, hosting: hosting, peer: peerName) }
    }
    private(set) var peerName = ""

    /// Back to the Mac it was paired with: listens, or waits for it to appear nearby. Bonjour
    /// says when it does, so nothing polls.
    func resume() {
        guard !active, Pref.bool(Pref.clipSyncKeep), Pref.bool(Pref.clipboardShow) else { return }
        if Self.hub != nil { return connectHub() }
        guard let saved = Self.pairing else { return }
        if saved.hosting {
            guard let service = try? NWListener(using: Self.parameters(saved.code, legacy: false)) else { return }
            service.service = .init(name: identity.name, type: "_nookclip._tcp")
            listen(service, code: saved.code)
            hostCode = ""
            status = "Waiting for \(saved.peer)"
        } else {
            browse(legacy: false)
            status = "Looking for \(saved.peer)"
            rejoin = saved
        }
    }
    @ObservationIgnored private var rejoin: Pairing?

    private func dropped(_ reason: String) {
        stop(reason)
        guard Pref.bool(Pref.clipSyncKeep), tries < 6 else { return }
        tries += 1
        let work = DispatchWorkItem { [weak self] in self?.resume() }
        retry = work
        // 4, 8, 16… seconds, then it waits for the next wake.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2 * pow(2, Double(tries)), execute: work)
    }

    // MARK: A ClipSync 2 hub

    /// The computer that passes copies on, its key, and this Mac's own. Kept in the login keychain.
    struct Hub: Codable { var address: String, key: Data, name: String, me: Data }
    private static let hubItem: [String: Any] = item.merging([kSecAttrAccount as String: "hub"]) { _, b in b }
    private(set) static var hub: Hub? {
        get {
            var found: CFTypeRef?
            guard SecItemCopyMatching(hubItem.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return try? JSONDecoder().decode(Hub.self, from: data)
        }
        set {
            SecItemDelete(hubItem as CFDictionary)
            if let newValue, let data = try? JSONEncoder().encode(newValue) { SecItemAdd(hubItem.merging([kSecValueData as String: data]) { a, _ in a } as CFDictionary, nil) }
        }
    }
    @ObservationIgnored private var secure: SecureLink?
    @ObservationIgnored private var pairing: (address: String, me: Curve25519.KeyAgreement.PrivateKey)?
    @ObservationIgnored private var beat: DispatchSourceTimer?

    /// Joins with the code `clipsync invite` shows. Each code works once, for five minutes.
    func pairHub(_ address: String, code: String) {
        guard let at = SecureLink.address(address) else { status = "Enter the computer’s name or address."; return }
        guard let code = SecureLink.code(code) else { status = "The code has 20 letters and numbers."; return }
        stop()
        let me = Curve25519.KeyAgreement.PrivateKey()
        guard let link = try? SecureLink(.pair(code: code), me: me, name: identity.name) else { return }
        (secure, pairing) = (link, (address.trimmingCharacters(in: .whitespaces), me))
        dial(at)
    }
    func connectHub() {
        guard let hub = Self.hub, let at = SecureLink.address(hub.address), let me = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hub.me),
              let link = try? SecureLink(.link(hub: hub.key), me: me, name: identity.name) else { return }
        let before = tries
        stop(); tries = before
        (secure, peerName) = (link, hub.name)
        dial(at)
        status = "Connecting to \(hub.name)…"
    }
    private func dial(_ at: (host: String, port: UInt16)) {
        let tcp = NWProtocolTCP.Options(); tcp.connectionTimeout = 10; tcp.noDelay = true
        attach(NWConnection(host: .init(at.host), port: .init(rawValue: at.port)!, using: NWParameters(tls: nil, tcp: tcp)))
    }

    /// The hub lets go of anyone silent for 35 seconds. Only while connected, and loosely timed.
    private func keepTalking() {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 24, repeating: 24, leeway: .seconds(6))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { guard let self else { return }; self.send(Envelope(kind: .hello, senderID: self.identity.id, senderName: self.identity.name, version: 2)) } }
        t.resume(); beat = t
    }

    /// Bytes from a hub: the handshake first, then what it passes on.
    private func fromHub(_ bytes: Data, on link: NWConnection) throws -> Data {
        let was = secure!.ready
        let (reply, plain) = try secure!.read(bytes)
        if !reply.isEmpty { link.send(content: reply, completion: .contentProcessed { _ in }) }
        guard secure!.ready else { return Data() }
        if let pairing {
            // The hub says 1 once it has written this Mac down.
            guard let yes = plain.first else { return Data() }
            guard yes == 1, let key = secure!.hub else { throw SecureLink.Failure.handshake }
            let name = secure!.hubName.isEmpty ? pairing.address : secure!.hubName
            Self.hub = Hub(address: pairing.address, key: key, name: name, me: pairing.me.rawRepresentation)
            stop("Paired with \(name)")
            active = true
            // The hub reads its own list again every 200 ms, and hangs up on anyone not on it yet.
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.connectHub() } }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            return Data()
        }
        if !was {
            deadline?.cancel()
            if !secure!.hubName.isEmpty { peerName = secure!.hubName }
            (connected, tries) = (true, 0)
            status = "Sharing through " + String(peerName.prefix(48))
            keepTalking(); used(); onPair?()
        }
        return plain
    }

    // MARK: Turning itself off

    @ObservationIgnored private var idle: DispatchSourceTimer?
    /// Something was shared, so it stays on for a while longer.
    private func used() {
        idle?.cancel(); idle = nil
        guard connected, let end = OnDemand.ends(after: Pref.int(Pref.clipSyncUnused, 240), inUse: false, from: .now) else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + end.timeIntervalSinceNow, leeway: .seconds(60))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stop(Pref.bool(Pref.clipSyncKeep) ? "Off, because nothing was shared for a while. It’s back when this Mac next wakes." : "Off, because nothing was shared for a while.") } }
        t.resume(); idle = t
    }
    func restAgain() { used() }

    private let identity = PeerIdentity(id: UUID().uuidString, name: Host.current().localizedName ?? "Mac")

    static func parameters(_ code: String, legacy: Bool) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        if legacy { return NWParameters(tls: nil, tcp: tcp) }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let key = Data(SHA256.hash(data: Data(code.utf8))).withUnsafeBytes { DispatchData(bytes: $0) }
        let label = Data("Nook ClipSync".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, label as __DispatchData)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: 0x00A8)!)
        return NWParameters(tls: tls, tcp: tcp)
    }

    func host() {
        let code = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20))
        do {
            let service = try NWListener(using: Self.parameters(code, legacy: false))
            service.service = .init(name: identity.name, type: "_nookclip._tcp")
            listen(service, code: code)
        } catch { stop("Couldn’t start the pairing session.") }
    }

    func listen(_ service: NWListener, code: String) {
        stop()
        active = true
        hostCode = code
        (key, hosting) = (code, true)
        status = "Waiting for the other Mac"
        listener = service
        service.newConnectionHandler = { [weak self, weak service] link in
            DispatchQueue.main.async {
                guard let self, let service, self.listener === service, self.connection == nil else { link.cancel(); return }
                self.attach(link)
            }
        }
        service.stateUpdateHandler = { [weak self, weak service] state in
            if case .failed = state {
                DispatchQueue.main.async {
                    guard let self, let service, self.listener === service else { return }
                    self.stop("Couldn’t share. Check Local Network access.")
                }
            }
        }
        service.start(queue: .main)
    }

    func browse(legacy: Bool) {
        stop()
        self.legacy = legacy
        active = true
        status = "Looking for nearby Macs…"
        let b = NWBrowser(for: .bonjour(type: legacy ? "_clipsync._tcp" : "_nookclip._tcp", domain: nil), using: .tcp)
        browser = b
        b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
            DispatchQueue.main.async {
                guard let self, let b, self.browser === b else { return }
                self.devices = results.map(\.endpoint).sorted { $0.debugDescription < $1.debugDescription }
                if let saved = self.rejoin {
                    let there = self.devices.first { if case .service(let name, _, _, _) = $0 { name == saved.peer } else { false } }
                    if let there { self.join(there, code: saved.code) }
                    return
                }
                self.status = self.devices.isEmpty ? "Looking for nearby Macs…" : "Choose your Mac"
            }
        }
        b.stateUpdateHandler = { [weak self, weak b] state in
            switch state {
            case .failed, .waiting:
                DispatchQueue.main.async {
                    guard let self, let b, self.browser === b else { return }
                    self.status = "Check Wi-Fi and Local Network access."
                }
            default: break
            }
        }
        b.start(queue: .main)
    }

    // Display Nook codes in groups of four. Original ClipSync codes can contain spaces.
    static func pairingKey(_ code: String, legacy: Bool) -> String? {
        if legacy {
            let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let key = code.filter { !$0.isWhitespace && $0 != "-" }
        guard key.count == 20, key.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return key.uppercased()
    }

    var displayedCode: String {
        stride(from: 0, to: hostCode.count, by: 4).map {
            String(hostCode.dropFirst($0).prefix(4))
        }.joined(separator: " ")
    }

    func join(_ endpoint: NWEndpoint, code: String) {
        guard let key = Self.pairingKey(code, legacy: legacy), devices.contains(endpoint) else { return }
        hash = legacy ? PairingCode.hash(key) : ""
        browser?.cancel()
        browser = nil
        devices = []
        (self.key, hosting) = (key, false)
        attach(NWConnection(to: endpoint, using: Self.parameters(key, legacy: legacy)))
    }

    func attach(_ link: NWConnection) {
        active = true
        status = "Pairing…"
        connection = link
        deadline = Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, let link, self.connection === link, !self.connected else { return }
            self.lost()
        }
        link.stateUpdateHandler = { [weak self, weak link] state in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                switch state {
                case .ready where self.secure != nil:
                    guard let first = try? self.secure!.start() else { return self.stop("The code has 20 letters and numbers.") }
                    link.send(content: first, completion: .contentProcessed { _ in })
                    self.read(link)
                case .ready:
                    self.send(.hello(sender: self.identity, codeHash: self.hash))
                    self.read(link)
                case .waiting(.tls), .failed(.tls):
                    // Network.framework can leave an invalid PSK in .waiting for the entire timeout.
                    // Keep the host available so a typing mistake doesn't invalidate its code.
                    if !self.connected, self.listener != nil {
                        self.deadline?.cancel()
                        self.connection = nil
                        link.cancel()
                        self.decoder = FrameDecoder()
                        self.status = "Pairing failed. Try this code again on the other Mac."
                    } else {
                        self.dropped(self.connected ? "Encrypted connection lost." : "Pairing failed. Check the code and try again.")
                    }
                case .failed, .cancelled: self.lost()
                default: break
                }
            }
        }
        link.start(queue: .main)
    }

    /// Says what to check, and for a hub that has been joined before, tries again.
    private func lost() {
        guard secure != nil else { return dropped(connected ? "The other Mac disconnected." : "Couldn’t connect. Check the code and network.") }
        if pairing != nil { return stop("That didn’t work. Check the address, and use a new code: each one works once, for five minutes.") }
        dropped(connected ? "\(peerName) disconnected." : "Couldn’t reach \(peerName). Check that ClipSync is running there and still lists this Mac.")
    }

    func stop(_ reason: String = "Disconnected") {
        (secure, pairing) = (nil, nil)
        beat?.cancel(); beat = nil
        idle?.cancel(); idle = nil
        deadline?.cancel()
        deadline = nil
        retry?.cancel()
        rejoin = nil
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        devices = []
        hostCode = ""
        hash = ""
        remote = nil
        decoder = FrameDecoder()
        active = false
        connected = false
        legacy = false
        status = reason
    }

    func share(text: String? = nil, png: Data? = nil) {
        guard connected else { return }
        let clip = ClipSyncCore.Clip(kind: text == nil ? .image : .text, text: text, imageData: png,
                                     originID: identity.id, originName: identity.name)
        guard clip.isWithinLimits else { return }
        if secure != nil {
            // A hub hangs up on blank text, and on pictures it can’t read or that are over 24 megapixels.
            if let text, text.contains("\0") || text.allSatisfy(\.isWhitespace) { return }
            if let png, !Self.hubTakes(png) { return }
            send(Envelope(kind: .clip, senderID: identity.id, senderName: identity.name, version: 2, clip: clip))
        } else { send(.clip(clip, sender: identity, codeHash: hash)) }
        used()
    }

    private static func hubTakes(_ png: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceGetType(source) as String? == "public.png",
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int else { return false }
        return w * h <= 24_000_000
    }

    private func send(_ message: Envelope) {
        guard let link = connection, var data = try? WireCoding.framed(message) else { return }
        if secure != nil { guard let sealed = try? secure!.write(data) else { return }; data = sealed }
        link.send(content: data, completion: .contentProcessed { [weak self, weak link] error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                if let self, let link, self.connection === link { self.lost() }
            }
        })
    }

    private func read(_ link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak link] bytes, _, ended, error in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                do {
                    if let bytes { self.decoder.append(self.secure == nil ? bytes : try self.fromHub(bytes, on: link)) }
                    guard self.connection === link else { return }
                    while let data = try self.decoder.nextPayload() {
                        self.accept(try WireCoding.decode(Envelope.self, from: data))
                        guard self.connection === link else { return }
                    }
                } catch { if self.secure != nil { self.lost() } else { self.stop("Invalid ClipSync message.") }; return }
                if ended || error != nil { self.lost() }
                else { self.read(link) }
            }
        }
    }

    private func accept(_ envelope: Envelope) {
        if secure != nil {
            guard envelope.version == 2, envelope.kind == .clip, let clip = envelope.clip, clip.isWithinLimits else { return }
            used()
            return clip.kind == .text ? receive?(clip.text, nil) ?? () : receive?(nil, clip.imageData) ?? ()
        }
        guard envelope.version == ProtocolVersion.current, envelope.codeHash == hash,
              envelope.senderID != identity.id else { return stop("Check the pairing code on both Macs.") }
        if !connected {
            guard envelope.kind == .hello else { return stop("Pairing failed.") }
            deadline?.cancel()
            listener?.cancel()
            listener = nil
            hostCode = ""
            remote = envelope.senderID
            status = "Syncing with " + String(envelope.senderName.prefix(48))
            connected = true
            tries = 0
            peerName = envelope.senderName
            if Pref.bool(Pref.clipSyncKeep), !legacy { Self.pairing = Pairing(code: key, hosting: hosting, peer: peerName) }
            used()
            onPair?()
            return
        }
        guard envelope.senderID == remote, envelope.kind == .clip, let clip = envelope.clip, clip.isWithinLimits else { return }
        used()
        switch clip.kind {
        case .text: receive?(clip.text, nil)
        case .image: receive?(nil, clip.imageData)
        }
    }
}

struct SyncControls: View {
    @State private var session = ClipSession.shared
    @State private var code = ""
    enum Way { case nook, hub, old }
    @State private var way: Way
    init(way: Way? = nil) { _way = State(initialValue: way ?? (ClipSession.hub != nil ? .hub : .nook)) }
    private var original: Bool { way == .old }
    @State private var address = ""
    @AppStorage(Pref.clipSyncUnused) private var unused = 240
    @AppStorage("clipboard.show") private var history = true
    @AppStorage(Pref.clipSyncKeep) private var keep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Share copies between computers", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 13, weight: .semibold))
                Spacer()
                if session.active {
                    Button(session.connected ? "Disconnect" : "Cancel") { session.stop(); code = "" }
                }
            }
            Text(session.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if !session.active {
                if !history { Why("Turn on Clipboard first. Sharing sends what it notices you copy.") }
                Choose("Pair with", selection: $way, options: [(.nook, "Nook"), (.hub, "ClipSync"), (.old, "Older ClipSync")])
                if way == .hub { hub } else {
                Note(original ? "Unencrypted. Use only with your own Mac on a trusted private network, with a sync code set." :
                    "Encrypted between two Macs. Choose Create code on one Mac and Join on the other.")
                HStack {
                    if !original { Button("Create code") { session.host() } }
                    Button("Join…") { session.browse(legacy: original) }
                }.disabled(!history)
                }
            } else if !session.hostCode.isEmpty {
                Text(session.displayedCode).font(.system(.body, design: .monospaced).bold())
                    .lineLimit(1).minimumScaleFactor(0.78).privacySensitive()
                Note("Enter this code in Nook on the other Mac. Keep it private.")
            } else if !session.devices.isEmpty {
                SecureField(session.legacy ? "ClipSync sync code" : "Code from the other Mac", text: $code)
                if !session.legacy {
                    Note("Enter all five groups. Spaces and dashes are optional.")
                }
                ForEach(session.devices, id: \.self) { endpoint in
                    if case .service(let name, _, _, _) = endpoint {
                        Button("Connect to " + name) { session.join(endpoint, code: code); code = "" }
                            .disabled(ClipSession.pairingKey(code, legacy: session.legacy) == nil)
                    }
                }
            }
            if session.connected || !original, !session.legacy {
                Toggle("Reconnect by itself", isOn: Binding(get: { keep }, set: { session.keep($0) }))
                if keep { Note("The pairing is kept in this Mac’s keychain. Both Macs reconnect after sleep or a restart.") }
            }
            if session.active || keep { Choose("Turn off when unused for", selection: $unused, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: unused) { session.restAgain() } }
            Note("While connected, new text and images replace the clipboard on every computer. History and files stay here. Sharing pauses on sleep or quit.")
        }
        .hoodControls()
        .onDisappear { code = "" }
        .animation(Motion.layout, value: session.connected)
    }

    /// ClipSync 2 on a Mac, Windows or Linux computer that passes copies on.
    @ViewBuilder private var hub: some View {
        if let saved = ClipSession.hub {
            Note("Encrypted. This Mac is paired with \(saved.name).")
            HStack {
                Button("Connect") { UserDefaults.standard.set(true, forKey: Pref.clipSyncKeep); session.connectHub() }.disabled(!history)
                Button("Forget it") { session.forget(); way = .nook }
            }
        } else {
            Note("Encrypted, and works with Windows and Linux too. On the computer that passes copies on, run “clipsync invite” and enter what it shows.")
            TextField("Its name or address", text: $address)
            SecureField("The code it shows", text: $code)
            Button("Pair") { UserDefaults.standard.set(true, forKey: Pref.clipSyncKeep); session.pairHub(address, code: code); code = "" }
                .disabled(!history || SecureLink.address(address) == nil || SecureLink.code(code) == nil)
            if history, !address.isEmpty || !code.isEmpty, SecureLink.address(address) == nil || SecureLink.code(code) == nil {
                Why(SecureLink.address(address) == nil ? "Enter the other computer’s name or address." : "Enter the whole code it shows.")
            }
        }
    }
}
