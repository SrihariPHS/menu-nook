import Foundation
import Testing
@testable import NookCore

/// It has to find exactly what the system's search finds.
@Suite struct TextSearchTests {
    private static let bits = ["a", "A", "s", "S", "ss", "k", "i", "I", "e", "f", "fi", " ", "\n", "\r\n", "’", "“", "–", "…", "é", "É", "ß", "ẞ", "ſ", "\u{212A}", "\u{301}",
                               "\u{200D}", "\u{200B}", "ﬁ", "İ", "ı", "🙂", "漢", "\u{AD}", "µ", "ÿ", "Å", "\u{2028}", "\u{202F}", "×", ".", "{", "@", "`", "[", "\0"]
    /// The same "random" text every time.
    private struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) } }

    @Test func sameAsTheSystem() {
        var dice = Dice(s: 7)
        func make(_ from: [String], _ count: ClosedRange<Int>) -> String { (0..<Int.random(in: count, using: &dice)).map { _ in from.randomElement(using: &dice)! }.joined() }
        for _ in 0..<20_000 {
            // Long enough to go past the 32 it looks at together, and awkward or plain.
            let text = make(Bool.random(using: &dice) ? Self.bits : ["a", "S", "k", "i", " ", "é", "’", "f", "@", "`"], 0...80), typed = make(["a", "s", "S", "k", "i", "e", "f", "ss", " ", "I", ".", "é", "@", "`"], 1...4)
            #expect(TextSearch(typed).finds(in: text) == text.localizedCaseInsensitiveContains(typed), "\(typed.debugDescription) in \(text.debugDescription)")
        }
    }

    @Test(arguments: [0, 1, 30, 31, 32, 33, 63, 64, 65]) func atEveryEdge(_ before: Int) {
        let pad = String(repeating: "x", count: before)
        #expect(TextSearch("Needle").finds(in: pad + "nEEDLE"))
        #expect(TextSearch("n").finds(in: pad + "N"))
        #expect(!TextSearch("needles").finds(in: pad + "needle"))
    }

    @Test func clipsAreFoundByWordsAppAndPicture() {
        let at = Date(timeIntervalSince1970: 0)
        var picture = Clip(image: "a.png", app: "Preview", at: at); picture.words = "Invoice total"
        var pinned = Clip(text: "second INVOICE", at: at); pinned.pinned = true
        let h = ClipHistory(clips: [Clip(text: "nothing", app: "Invoices", at: at), picture, Clip(files: ["/tmp/invoice.pdf"], at: at), Clip(text: "else", at: at), pinned])
        #expect(h.matching(" invoice ").map(\.id) == [h.clips[4].id, h.clips[0].id, h.clips[1].id, h.clips[2].id])
        #expect(h.matching("image").map(\.id) == [h.clips[1].id])
        #expect(h.matching("zebra").isEmpty && h.matching(" ").count == 5)
    }

    @Test func severalWordsAreNeverALink() {
        for text in ["example.com and more", "see example.com", "a\tb.com", "one.com\r\ntwo.com", "é example.com x"] { #expect(FloatURL.pastedLink(text) == nil) }
        for text in [" example.com ", "\n\texample.com\r\n", "\u{A0}example.com\u{A0}", "https://example.com/é"] { #expect(FloatURL.pastedLink(text) != nil) }
    }
}
