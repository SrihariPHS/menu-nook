import Foundation

public struct MailHeader: Sendable, Decodable {
    public let sender: String
    public let subject: String
    public let date: String
    public let unread: Bool
    public let messageID: String?

    public init(from decoder: Decoder) throws {
        var row = try decoder.unkeyedContainer()
        func text(_ value: String) -> String {
            value.prefix(512).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        sender = text(try row.decode(String.self))
        let title = text(try row.decode(String.self))
        subject = title.isEmpty ? "No subject" : title
        date = text(try row.decode(String.self))
        unread = try row.decode(Bool.self)
        messageID = row.isAtEnd ? nil : try row.decodeIfPresent(String.self)
    }

    public static func parse(_ data: Data) throws -> [MailHeader] {
        Array(try JSONDecoder().decode([MailHeader].self, from: data).prefix(8))
    }
}

/// MiniCast video channel. Nook never opens the remote input or file transfer channel.
public struct CastStream: Sendable {
    public enum Invalid: Error { case length }
    private var buffer = Data()
    public init() {}
    public static func isPrivateHost(_ input: String) -> Bool {
        let octets = input.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ part in UInt8(part).map { String($0) == part } ?? false }) else { return false }
        let n = octets.compactMap { Int($0) }
        return n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1]))
            || (n[0] == 100 && (64...127).contains(n[1]))
    }

    public static func packet(_ kind: UInt8, _ data: Data) -> Data {
        var size = UInt32(data.count).bigEndian
        return Data([kind]) + withUnsafeBytes(of: &size) { Data($0) } + data
    }

    public mutating func push(_ bytes: Data) throws -> [(kind: UInt8, payload: Data)] {
        buffer.append(bytes)
        var packets: [(UInt8, Data)] = []
        while buffer.count >= 5 {
            let length = buffer.prefix(5).dropFirst().reduce(0) { $0 << 8 | Int($1) }
            guard length <= 16 * 1024 * 1024 else { throw Invalid.length }
            guard buffer.count >= length + 5 else { break }
            packets.append((buffer.first!, Data(buffer.dropFirst(5).prefix(length))))
            buffer.removeFirst(length + 5)
        }
        return packets
    }

    /// Annex B uses both three- and four-byte start codes.
    public static func units(_ data: Data) -> [Data] {
        var result = [Data]()
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var start: Int?, zeros = 0
            for i in raw.indices {
                if raw[i] == 0 { zeros += 1; continue }
                if raw[i] == 1 && zeros >= 2 {
                    if let start, start < i - zeros { result.append(Data(raw[start..<(i - zeros)])) }
                    start = i + 1
                }
                zeros = 0
            }
            if let start, start < raw.count { result.append(Data(raw[start...])) }
        }
        return result
    }
}
