import Foundation
import Testing
@testable import NookCore

/// What comes out has to be the same however the bytes were cut up on the way.
@Suite struct LineReaderTests {
    private func read(_ bytes: Data, by size: Int, limit: Int = 1_000_000) -> (lines: [Data], over: Bool) {
        var r = LineReader(limit: limit), lines: [Data] = []
        for at in stride(from: 0, to: bytes.count, by: size) {
            guard let more = r.add(bytes[at..<min(bytes.count, at + size)]) else { return (lines, true) }
            lines += more
        }
        return (lines, false)
    }

    @Test(arguments: [1, 2, 3, 7, 64, 100_000]) func sameLinesHoweverTheyAreCut(_ size: Int) {
        let words = ["one", "", "", "with a return\r", "é 日本 👩‍👩‍👧 \u{2028}", "\r", " ", String(repeating: "x", count: 5000), "\0", "last"]
        let (lines, over) = read(Data((words.joined(separator: "\n") + "\nunfinished").utf8), by: size)
        #expect(!over)
        #expect(lines == words.filter { !$0.isEmpty }.map { Data($0.utf8) })
        #expect(lines.allSatisfy { $0.startIndex == 0 })
    }

    @Test func aPictureInSmallPiecesArrivesWhole() throws {
        let png = Data((0..<2_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 8) })
        let (lines, over) = read(pictureLine(png) + Data("{}\n".utf8), by: 1000, limit: 14_000_000)
        #expect(!over && lines.count == 2 && lines.last == Data("{}".utf8))
        let said = try #require(try JSONSerialization.jsonObject(with: lines[0]) as? [String: String])
        #expect(said["do"] == "clip" && said.count == 2)
        #expect(said["png"].flatMap { Data(base64Encoded: $0) } == png)
    }

    @Test func onlyWhatIsUnfinishedCountsTowardsTheLimit() {
        var r = LineReader(limit: 4)
        #expect(r.add(Data()) == [])
        #expect(r.add(Data("123456789\n1234".utf8)) == [Data("123456789".utf8)])
        #expect(r.add(Data("5".utf8)) == nil)
        #expect(r.add(Data("6".utf8)) == nil)
        // It still has the start of it, should anyone carry on.
        #expect(r.add(Data("\nab".utf8)) == [Data("123456".utf8)])
        #expect(r.add(Data("\n".utf8)) == [Data("ab".utf8)])
    }

    @Test func aCopyGoesItsOwnWay() {
        var a = LineReader(); _ = a.add(Data("same ".utf8))
        var b = a
        #expect(a.add(Data("a\n".utf8)) == [Data("same a".utf8)])
        #expect(b.add(Data("b\n".utf8)) == [Data("same b".utf8)])
    }

    @Test(arguments: 0..<5) func theLineForAPictureSaysTheSame(_ size: Int) throws {
        let png = Data([0xFF, 0xEF, 0xBE, 0x00].prefix(size)), line = pictureLine(png)
        #expect(line.last == 10 && line.filter { $0 == 10 }.count == 1)
        #expect(try JSONSerialization.jsonObject(with: line) as? [String: String] == ["do": "clip", "png": png.base64EncodedString()])
    }
}
