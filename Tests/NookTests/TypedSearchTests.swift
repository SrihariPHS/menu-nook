import Testing
@testable import NookCore

struct TypedSearchTests {
    @Test func namesComeBeforeWords() {
        let s = { TypedSearch.score($0, name: $1, also: $2) }
        #expect(s("whatsapp", "WhatsApp", []) == 100)
        #expect(s("whats app", "WhatsApp", []) == 100)
        #expect(s("wh", "WhatsApp", [])! > s("wh", "Find a whale", [])!)
        #expect(s("vsc", "Visual Studio Code", []) != nil)
        #expect(s("code", "Visual Studio Code", [])! > s("code", "Xcode", [])!)
        #expect(s("caffeine", "Awake", ["caffeine"]) == 95)
        #expect(s("cafe", "Café", []) == 100)
        #expect(s("zzz", "WhatsApp", []) == nil)
        #expect(s("", "WhatsApp", []) == nil)
        #expect(s("!!", "WhatsApp", []) == nil)
    }
    @Test func forgivesSlipsEndingsAndMissingLetters() {
        let s = { TypedSearch.score($0, name: $1, also: $2) }
        #expect(s("timre", "Timer", []) != nil)
        #expect(s("timers", "Timer", []) != nil)
        #expect(s("clipbaord", "Clipboard", []) != nil)
        #expect(s("clpbrd", "Clipboard", []) != nil)
        #expect(s("spotfy", "Spotify", []) != nil)
        #expect(s("whatsap", "WhatsApp", []) != nil)
        #expect(s("calender", "Calendar", []) != nil)
        // Exact names and the starts of words still come first.
        #expect(s("time", "Timer", [])! > s("timre", "Timer", [])!)
        #expect(s("clipboard", "Clipboard", [])! > s("clipbaord", "Clipboard", [])!)
        #expect(s("timre", "Timer", [])! < TypedSearch.sure)
        // Short words stay exact, and nothing far off matches.
        // A long word against short names never trips over itself.
        #expect(s("photographers", "Go", ["a", "TV"]) == nil)
        #expect(s("abcdefghijk", "abc", []) == nil)
        #expect(s("timers", "Timer", [])! > s("timers", "Timer sound, alerts and haptics", [])!)
        #expect(s("tme", "Timer", [])! < TypedSearch.sure)
        #expect(s("review", "Preview", [])! < TypedSearch.sure)
        for (typed, name) in [("zzz", "WhatsApp"), ("cat", "Calendar"), ("music", "Messages"), ("mail", "Maps"),
                              ("call mum", "Calendar"), ("note", "Books"), ("tea", "Terminal"), ("plan", "Photos")] {
            #expect(s(typed, name, []) == nil, "\(typed) found \(name)")
        }
    }
    @Test func rememberedChoiceSurvivesMoreLetters() {
        var h = TypedHabits()
        h.chose("app:WhatsApp", for: "wh")
        #expect(h.choice(for: "WH") == "app:WhatsApp")
        #expect(h.choice(for: "whats") == "app:WhatsApp")
        #expect(h.choice(for: "w") == nil)
        h.chose("site:whatsapp", for: "whats")
        #expect(h.choice(for: "whatsa") == "site:whatsapp")
        h.chose("app:Notes", for: "no"); h.chose("app:WhatsApp", for: "wha")
        #expect(h.recent(2).map(\.id) == ["app:WhatsApp", "app:Notes"])
        #expect(h.recent(9).map(\.id) == ["app:WhatsApp", "app:Notes", "site:whatsapp"])
        for i in 0..<400 { h.chose("x", for: "k\(i)") }
        #expect(h.picks.count == TypedHabits.most)
    }
    @Test func sums() {
        #expect(Sum.answer("12*4.5") == 54)
        #expect(Sum.answer("20% of 80") == 16)
        #expect(Sum.answer("(3+4)/2 =") == 3.5)
        #expect(Sum.answer("-2^2") == -4)
        #expect(Sum.answer("3 x 4") == 12)
        for no in ["12", "25m tea", "1/0", "3 eggs", "(2+", "2+", "-", "call 5-6", "2026-12-19 x"] { #expect(Sum.answer(no) == nil, "\(no)") }
        #expect(Sum.answer(String(repeating: "(", count: 5000) + "1+1") == nil)
        #expect(Sum.text(0.1 + 0.2) == "0.3")
    }
}
