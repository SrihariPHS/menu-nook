import AppKit
import ClipSyncCore
import CryptoKit
import Network
import Security
import SwiftUI

/// One explicitly paired device, only new copies, no history exchange.
/// Nook peers use Network.framework PSK TLS. The original ClipSync app has
/// a separate, explicitly selected plain TCP mode for private networks.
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
        attach(NWConnection(to: endpoint, using: Self.parameters(key, legacy: legacy)))
    }

    func attach(_ link: NWConnection) {
        active = true
        status = "Pairing…"
        connection = link
        deadline = Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, let link, self.connection === link, !self.connected else { return }
            self.stop("Pairing timed out. Check the code and network.")
        }
        link.stateUpdateHandler = { [weak self, weak link] state in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                switch state {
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
                        self.stop(self.connected ? "Encrypted connection lost." : "Pairing failed. Check the code and try again.")
                    }
                case .failed, .cancelled: self.stop("Connection ended. Check the code and network.")
                default: break
                }
            }
        }
        link.start(queue: .main)
    }

    func stop(_ reason: String = "Disconnected") {
        deadline?.cancel()
        deadline = nil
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
        send(.clip(clip, sender: identity, codeHash: hash))
    }

    private func send(_ message: Envelope) {
        guard let link = connection, let data = try? WireCoding.framed(message) else { return }
        link.send(content: data, completion: .contentProcessed { [weak self, weak link] error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                if let self, let link, self.connection === link { self.stop("Transfer interrupted.") }
            }
        })
    }

    private func read(_ link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak link] bytes, _, ended, error in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                do {
                    if let bytes { self.decoder.append(bytes) }
                    while let data = try self.decoder.nextPayload() {
                        self.accept(try WireCoding.decode(Envelope.self, from: data))
                        guard self.connection === link else { return }
                    }
                } catch { self.stop("Invalid ClipSync message."); return }
                if ended || error != nil { self.stop("The other Mac disconnected.") }
                else { self.read(link) }
            }
        }
    }

    private func accept(_ envelope: Envelope) {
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
            onPair?()
            return
        }
        guard envelope.senderID == remote, envelope.kind == .clip, let clip = envelope.clip, clip.isWithinLimits else { return }
        switch clip.kind {
        case .text: receive?(clip.text, nil)
        case .image: receive?(nil, clip.imageData)
        }
    }
}

struct SyncControls: View {
    @State private var session = ClipSession.shared
    @State private var code = ""
    @State private var original = false
    @AppStorage("clipboard.show") private var history = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("ClipSync", systemImage: "arrow.triangle.2.circlepath").font(.headline)
                Spacer()
                if session.active {
                    Button(session.connected ? "Disconnect" : "Cancel") { session.stop(); code = "" }
                }
            }
            Text(session.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if !session.active {
                if !history { Note("Turn on clipboard history first to use its copy detection.") }
                Picker("Pair with", selection: $original) {
                    Text("Nook").tag(false)
                    Text("Original ClipSync").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Note(original ? "Unencrypted. Use only with your own Mac on a trusted private network, with a sync code set." :
                    "Encrypted between two Macs. Choose Create code on one Mac and Join on the other.")
                HStack {
                    if !original { Button("Create code") { session.host() } }
                    Button("Join…") { session.browse(legacy: original) }
                }.disabled(!history)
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
            Note("While connected, new text and images replace the clipboard on both Macs. History and files stay local. Sharing stops on sleep or quit.")
        }
        .onDisappear { code = "" }
        .animation(Motion.layout, value: session.connected)
    }
}
