import CryptoKit
import Foundation

/// ClipSync 2's encrypted link, as a device that joins a hub. Noise XXpsk0 with a one-time code to pair,
/// then Noise IK with the hub's key pinned, then AES-256-GCM. Matches daemon/internal/secure in ClipSync.
public struct SecureLink {
    public enum Failure: Error { case handshake, message, code }
    public enum Mode { case pair(code: String), link(hub: Data) }

    /// 20 letters and digits (0–9, A–F), however they were spaced.
    public static func code(_ text: String) -> String? {
        let c = text.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
        return c.count == 20 && c.allSatisfy { $0.isASCII && $0.isHexDigit } ? c : nil
    }
    /// "mini", "192.168.1.4:43821" or "[fd00::5]:44000" as a host and port.
    public static func address(_ text: String) -> (host: String, port: UInt16)? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !t.contains(where: { " /@?#\t\n".contains($0) }) else { return nil }
        if t.hasPrefix("[") {
            guard let end = t.firstIndex(of: "]") else { return nil }
            let host = String(t[t.index(after: t.startIndex)..<end]), rest = t[t.index(after: end)...]
            if rest.isEmpty { return host.isEmpty ? nil : (host, 43821) }
            guard rest.first == ":", let port = UInt16(rest.dropFirst()), port > 0, !host.isEmpty else { return nil }
            return (host, port)
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count > 2 { return (t, 43821) }
        guard parts.count == 2 else { return (t, 43821) }
        guard let port = UInt16(parts[1]), port > 0, !parts[0].isEmpty else { return nil }
        return (String(parts[0]), port)
    }

    /// The other side, once the handshake is over.
    public private(set) var hub: Data?
    public private(set) var hubName = ""
    public var ready: Bool { send != nil }

    private let mode: Mode
    private let me: Curve25519.KeyAgreement.PrivateKey, payload: Data
    private let ephemeral: Curve25519.KeyAgreement.PrivateKey
    private var h: Data, ck: Data, k: SymmetricKey?, n: UInt64 = 0
    private var send: Box?, receive: Box?
    private var waiting = Data()

    private struct Box {
        let key: SymmetricKey
        var n: UInt64 = 0
    }

    public init(_ mode: Mode, me: Curve25519.KeyAgreement.PrivateKey, name: String, ephemeral: Curve25519.KeyAgreement.PrivateKey = .init()) throws {
        (self.mode, self.me, self.ephemeral) = (mode, me, ephemeral)
        payload = try JSONEncoder().encode(["name": String(name.prefix(60))])
        let pairing = if case .pair = mode { true } else { false }
        let title = Data((pairing ? "Noise_XXpsk0_25519_AESGCM_SHA256" : "Noise_IK_25519_AESGCM_SHA256").utf8)
        h = title.count <= 32 ? title + Data(count: 32 - title.count) : Data(SHA256.hash(data: title))
        ck = h
        mix(hash: Data((pairing ? "ClipSync/2 pair" : "ClipSync/2 link").utf8))
        if case .link(let key) = mode {
            guard key.count == 32 else { throw Failure.handshake }
            hub = key
            mix(hash: key)
        }
    }

    // MARK: Handshake

    /// The first bytes to send.
    public mutating func start() throws -> Data {
        var out = Data()
        let e = ephemeral.publicKey.rawRepresentation
        switch mode {
        case .pair(let code):
            guard let code = Self.code(code) else { throw Failure.code }
            let psk = Data(HMAC<SHA256>.authenticationCode(for: Data(code.utf8), using: .init(data: Data("ClipSync/2 pairing psk".utf8))))
            let keys = derive(psk, 3)
            ck = keys[0]; mix(hash: keys[1]); (k, n) = (.init(data: keys[2]), 0)
            out += e; mix(hash: e); mix(key: e)
            out += try seal(Data())
            return Data([0x50]) + Self.framed(out)
        case .link(let key):
            out += e; mix(hash: e)
            try mix(dh: ephemeral, key)
            out += try seal(me.publicKey.rawRepresentation)
            try mix(dh: me, key)
            out += try seal(payload)
            return Data([0x4C]) + Self.framed(out)
        }
    }

    /// The hub's answer. Pairing has one more message to send back.
    private mutating func answer(_ message: Data) throws -> Data? {
        var m = message
        guard m.count >= 32 else { throw Failure.handshake }
        let re = Data(m.prefix(32)); m = Data(m.dropFirst(32))
        mix(hash: re)
        switch mode {
        case .pair:
            mix(key: re)
            try mix(dh: ephemeral, re)
            guard m.count >= 48 else { throw Failure.handshake }
            let rs = try open(Data(m.prefix(48))); m = Data(m.dropFirst(48))
            try mix(dh: ephemeral, rs)
            try name(open(m))
            hub = rs
            var out = try seal(me.publicKey.rawRepresentation)
            try mix(dh: me, re)
            out += try seal(payload)
            split()
            return Self.framed(out)
        case .link:
            try mix(dh: ephemeral, re)
            try mix(dh: me, re)
            try name(open(m))
            split()
            return nil
        }
    }
    private mutating func name(_ data: Data) throws {
        guard !data.isEmpty else { return }
        guard data.count <= 1024, let info = try? JSONDecoder().decode([String: String].self, from: data) else { throw Failure.handshake }
        hubName = String((info["name"] ?? "").filter { !$0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } }.prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Talking

    /// Bytes from the network: what to send back, if anything, and what they said.
    public mutating func read(_ bytes: Data) throws -> (reply: Data, plain: Data) {
        waiting += bytes
        var reply = Data(), plain = Data()
        while waiting.count >= 2 {
            let size = Int(waiting[waiting.startIndex]) << 8 | Int(waiting[waiting.startIndex + 1])
            guard waiting.count >= 2 + size else { break }
            let message = Data(waiting.dropFirst(2).prefix(size)); waiting = Data(waiting.dropFirst(2 + size))
            if receive == nil { reply += try answer(message) ?? Data() } else {
                guard message.count >= 16, let box = receive else { throw Failure.message }
                plain += try Self.open(message, key: box.key, n: box.n, with: Data())
                receive!.n += 1
            }
        }
        return (reply, plain)
    }

    public mutating func write(_ plain: Data) throws -> Data {
        guard send != nil else { throw Failure.message }
        var out = Data(), rest = plain[...]
        while !rest.isEmpty {
            let piece = Data(rest.prefix(65535 - 16)); rest = rest.dropFirst(piece.count)
            out += Self.framed(try Self.seal(piece, key: send!.key, n: send!.n, with: Data()))
            send!.n += 1
        }
        return out
    }

    // MARK: Noise

    private mutating func mix(hash data: Data) { h = Data(SHA256.hash(data: h + data)) }
    private mutating func mix(key data: Data) { let keys = derive(data, 2); ck = keys[0]; (k, n) = (.init(data: keys[1]), 0) }
    private mutating func mix(dh mine: Curve25519.KeyAgreement.PrivateKey, _ theirs: Data) throws {
        let secret = try mine.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: theirs))
        mix(key: secret.withUnsafeBytes { Data($0) })
    }
    private func derive(_ input: Data, _ count: Int) -> [Data] {
        let temp = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: input, using: .init(data: ck))))
        var keys: [Data] = []
        for i in 1...count { keys.append(Data(HMAC<SHA256>.authenticationCode(for: (keys.last ?? Data()) + Data([UInt8(i)]), using: temp))) }
        return keys
    }
    private mutating func seal(_ plain: Data) throws -> Data {
        guard let k else { mix(hash: plain); return plain }
        let out = try Self.seal(plain, key: k, n: n, with: h)
        n += 1; mix(hash: out)
        return out
    }
    private mutating func open(_ box: Data) throws -> Data {
        guard let k, box.count >= 16 else { throw Failure.handshake }
        let out = try Self.open(box, key: k, n: n, with: h)
        n += 1; mix(hash: box)
        return out
    }
    private mutating func split() {
        let keys = derive(Data(), 2)
        (send, receive) = (Box(key: .init(data: keys[0])), Box(key: .init(data: keys[1])))
    }
    private static func nonce(_ n: UInt64) throws -> AES.GCM.Nonce { try .init(data: Data(count: 4) + withUnsafeBytes(of: n.bigEndian) { Data($0) }) }
    private static func seal(_ plain: Data, key: SymmetricKey, n: UInt64, with ad: Data) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: nonce(n), authenticating: ad)
        return box.ciphertext + box.tag
    }
    private static func open(_ data: Data, key: SymmetricKey, n: UInt64, with ad: Data) throws -> Data {
        try AES.GCM.open(.init(nonce: nonce(n), ciphertext: data.dropLast(16), tag: data.suffix(16)), using: key, authenticating: ad)
    }
    private static func framed(_ m: Data) -> Data { Data([UInt8(m.count >> 8), UInt8(m.count & 255)]) + m }
}
