import Testing
@testable import NookCore

/// Plain letters are compared as bytes and everything else as characters. The answers have to be the same.
@Suite struct TypedLettersTests {
    @Test(arguments: [
        ("timer", "Timer", 100), ("reel", "Instagram", 95), ("timers", "Timer", 92), ("tim", "Timer", 90), ("sett sys", "System Settings", 75),
        ("vsc", "Visual Studio Code", 65), ("ree", "Instagram", 60), ("inst reel", "Instagram", 40), ("timre", "Timer", 35), ("rele", "Instagram", 30),
        ("view", "Preview", 20), ("tmr", "Timer", 15), ("xyz", "Timer", nil),
    ] as [(String, String, Int?)]) func everyWayToMatch(_ typed: String, _ name: String, _ want: Int?) {
        #expect(TypedSearch.score(typed, name: name, also: ["reel"]) == want)
        // A name in another alphabet among the others sends the same words the other way round.
        #expect(TypedSearch.score(typed, name: name, also: ["reel", "日本"]) == want)
    }

    @Test func accentsQuotesAndOtherAlphabets() {
        #expect(TypedSearch.score("cafe", name: "Café Notes") == 90)
        #expect(TypedSearch.score("CAFÉ", name: "cafe") == 100)
        #expect(TypedSearch.score("its", name: "It’s") == 100)
        #expect(TypedSearch.score("日本", name: "日本語") == 90)
        #expect(TypedSearch.score("wechat", name: "微信", also: ["WeChat"]) == 95)
        #expect(TypedSearch.score("заметка", name: "Заметки") == 35)
    }

    @Test func nothingToCompare() {
        for typed in ["", "  ", "!?", "\r\n", "🙂"] { #expect(TypedSearch.score(typed, name: "Timer") == nil) }
        #expect(TypedSearch.score("timer", name: "") == nil)
        #expect(TypedSearch.score("timer", name: "🙂", also: ["", "–"]) == nil)
    }
}
