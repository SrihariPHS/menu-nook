import CryptoKit
import Foundation
import Testing
@testable import ClipSyncCore

/// Messages made by ClipSync's own Noise library (flynn/noise) from fixed keys. Both ends have to agree to the byte.
struct SecureLinkTests {
    private func hex(_ s: String) -> Data { var d = Data(), i = s.startIndex; while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }; return d }
    private func framed(_ s: String) -> Data { let d = hex(s); return Data([UInt8(d.count >> 8), UInt8(d.count & 255)]) + d }
    private func key(_ b: UInt8) -> Curve25519.KeyAgreement.PrivateKey { try! .init(rawRepresentation: Data(repeating: b, count: 32)) }

    @Test func pairsLikeClipSync() throws {
        var link = try SecureLink(.pair(code: "0123 4567 89ab cdef 0123"), me: key(1), name: "Mac", ephemeral: key(3))
        #expect(try link.start() == Data("P".utf8) + framed("5dfedd3b6bd47f6fa28ee15d969d5bb0ea53774d488bdaf9df1c6e0124b3ef22171197d41ea3a284995cfe661c535ffe"))
        let bytes = framed("ac01b2209e86354fb853237b5de0f4fab13c7fcbf433a61c019369617fecf10b80b84c786a90f6c9caf1e8aec22f8eebbaa5480527b12c2cee0ab6b97f5a7849af582fa48bd7bca269b1a613a5c346abd409d43c1ef4d330d903ca797e7bed47a11c9b649261339b1eaef45d97e700")
        // The network may cut a message anywhere.
        #expect(try link.read(bytes.prefix(40)).reply.isEmpty && !link.ready)
        #expect(try link.read(Data(bytes.dropFirst(40))).reply == framed("74bc58c60b22c47f5754dde952f093f4bfaaa4dca997a0fedf222c29d79df276bd46dadd9d0d6824f5587afc11b09bb54bca3d6174ae72f185ee6b399f6b49fc4b5eb783fa79b44861ab2ad42f14"))
        #expect(link.ready && link.hubName == "Mini" && link.hub == key(2).publicKey.rawRepresentation)
        #expect(try link.write(Data("up".utf8)) == framed("c525535969616ee7f5c40db33d1302770f82"))
        #expect(try link.read(framed("71d6dc681cf8a55273caed33528228cd5c3c2d85")).plain == Data("down".utf8))
    }

    @Test func comesBackLikeClipSync() throws {
        var link = try SecureLink(.link(hub: key(2).publicKey.rawRepresentation), me: key(1), name: "Mac", ephemeral: key(3))
        #expect(try link.start() == Data("L".utf8) + framed("5dfedd3b6bd47f6fa28ee15d969d5bb0ea53774d488bdaf9df1c6e0124b3ef2209a5444ba2d3c4b9d9f3472cb62f7f25ce1bf82ba40434e4226a0fbbd23172b26fb72ca01cfa27ab4832ada06ddd3fa922c979e9b90f00c17f9a46ae7287ce84e38f0cfa0c9a574d6a34eac0d70a"))
        #expect(try link.read(framed("ac01b2209e86354fb853237b5de0f4fab13c7fcbf433a61c019369617fecf10bb1f917e75ba17dbcc06c22ee51a9fcfe73a9bc4f9d766c07034b1f8c6d7246")).reply.isEmpty)
        #expect(link.ready && link.hubName == "Mini")
        #expect(try link.write(Data("up".utf8)) == framed("62a05d143e5162f1398ad60cc1bc160b91a2"))
        #expect(try link.read(framed("f951a66e26e4fad3be0438a831c4c216a2841317")).plain == Data("down".utf8))
    }

    @Test func refusesTheWrongHubAndChangedMessages() throws {
        var wrong = try SecureLink(.link(hub: key(9).publicKey.rawRepresentation), me: key(1), name: "Mac", ephemeral: key(3))
        _ = try wrong.start()
        #expect(throws: (any Error).self) { try wrong.read(framed("ac01b2209e86354fb853237b5de0f4fab13c7fcbf433a61c019369617fecf10bb1f917e75ba17dbcc06c22ee51a9fcfe73a9bc4f9d766c07034b1f8c6d7246")) }
        var link = try SecureLink(.link(hub: key(2).publicKey.rawRepresentation), me: key(1), name: "Mac", ephemeral: key(3))
        _ = try link.start(); _ = try link.read(framed("ac01b2209e86354fb853237b5de0f4fab13c7fcbf433a61c019369617fecf10bb1f917e75ba17dbcc06c22ee51a9fcfe73a9bc4f9d766c07034b1f8c6d7246"))
        var bad = framed("f951a66e26e4fad3be0438a831c4c216a2841317"); bad[bad.count - 1] ^= 1
        #expect(throws: (any Error).self) { try link.read(bad) }
        var early = try SecureLink(.link(hub: key(2).publicKey.rawRepresentation), me: key(1), name: "Mac")
        #expect(throws: (any Error).self) { try early.write(Data([1])) }
    }

    @Test func readsCodesAndAddresses() {
        #expect(SecureLink.code("0123-4567 89ab CDEF 0123") == "0123456789ABCDEF0123")
        #expect(SecureLink.code("0123") == nil && SecureLink.code("G123456789ABCDEF0123") == nil)
        func at(_ s: String) -> String? { SecureLink.address(s).map { "\($0.host) \($0.port)" } }
        #expect(at("mini") == "mini 43821" && at(" 10.0.0.2:44000 ") == "10.0.0.2 44000" && at("[fd00::5]:44000") == "fd00::5 44000" && at("fd00::5") == "fd00::5 43821")
        #expect(at("") == nil && at("http://mini") == nil && at("mini:0") == nil && at("mini:99999") == nil && at("[]") == nil)
    }
}
