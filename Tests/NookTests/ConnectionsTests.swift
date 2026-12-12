import Foundation
import Testing
import NookCore

@Test func miniCastWireBoundaries() throws {
    var stream = CastStream()
    let packet = CastStream.packet(1, Data([0,0,0,1,0x65]))
    #expect(try stream.push(packet.prefix(3)).isEmpty)
    let data = try stream.push(packet.dropFirst(3) + CastStream.packet(2, Data([42])))
    #expect(data.map(\.kind) == [1,2])
    #expect(data.last?.payload == Data([42]))
    #expect(throws: CastStream.Invalid.self) { try stream.push(Data([1,255,255,255,255])) }
    #expect(CastStream.units(Data([0,0,0,1,0x67,1,0,0,1,0x68,2,0,0,0,1,0x65])).map { $0.first! } == [103,104,101])
    for ip in ["100.75.0.4","10.1.1.5","192.168.1.2","172.23.12.2"] { #expect(CastStream.isPrivateHost(ip)) }
    for ip in ["8.8.8.8","100.200.0.1","10.1.2.256","10.x", "bad.site"] { #expect(!CastStream.isPrivateHost(ip)) }
}

@Test func mailHeadersStaySeparate() throws {
    let raw = #"[["Shop, Inc.","One\ntwo","2026",true],["A","","Yesterday",false]]"#
    let rows = try MailHeader.parse(Data(raw.utf8))
    #expect(rows.count == 2)
    #expect(rows[0].unread && rows[0].subject == "One two")
    #expect(rows[1].subject == "No subject")
    #expect(throws: (any Error).self) { try MailHeader.parse(Data("not JSON".utf8)) }
}
