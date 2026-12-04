import Foundation
import Testing
@testable import NookCore

struct WisdomTests {
    @Test func picksQuotableLinesFromAPage() {
        // Laid out like a PDF page: a running head, a page number, a word split across lines.
        let page = """
        ON PATIENCE · 41
        Patience is a quiet form of strength.
        I remember the day my first company failed.
        And that changed everything for me.
        Small habits, kept for years, outgrow great talent. [12]
        What would you do with more time?
        Good decisions come from clear thinking, and clear thinking comes from cal-
        mer days.
        In 1999 the market fell by half.
        42
        """
        #expect(Wisdom.aphorisms(in: page) == [
            "Patience is a quiet form of strength.",
            "Small habits, kept for years, outgrow great talent.",
            "Good decisions come from clear thinking, and clear thinking comes from calmer days.",
        ])
    }

    @Test func leavesOutAnecdotesAndFragments() {
        #expect(!Wisdom.isAphorism("Steve Jobs and Tim Cook met Bill Gates in Seattle once."))
        #expect(!Wisdom.isAphorism("Too short."))
        #expect(!Wisdom.isAphorism("This is why it works so well every time."))
        #expect(!Wisdom.isAphorism("The freedom taught them to be self-reliant."))
        #expect(!Wisdom.isAphorism("The young engineer went home and rebuilt the engine."))
        #expect(!Wisdom.isAphorism("Elon developed a reputation for being the most fearless."))
        #expect(Wisdom.isAphorism("Trust is lost in seconds and earned back in years."))
        #expect(Wisdom.isAphorism("“Calm is a decision you make before the storm.”"))
    }

    @Test func rotatesAndSkipsHidden() {
        var rng = SystemRandomNumberGenerator()
        let pool = Array(Wisdom.classics.prefix(3))
        var shown: [String: Date] = [:]
        var seen: Set<String> = []
        for i in 0..<3 {
            let line = Wisdom.next(from: pool, shown: shown, hidden: [pool[2].id], using: &rng)!
            #expect(line.id != pool[2].id)
            seen.insert(line.id)
            shown[line.id] = Date(timeIntervalSince1970: Double(i))
        }
        #expect(seen.count == 2)
        #expect(Wisdom.next(from: [pool[2]], shown: [:], hidden: [pool[2].id], using: &rng) == nil)
    }

    @Test func lineOfTheDayIsStableForADay() {
        let cal = TimeInputTests.utc
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 8))!
        let night = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 8))!
        let a = Wisdom.ofTheDay(Wisdom.classics, on: morning, calendar: cal)
        #expect(a == Wisdom.ofTheDay(Wisdom.classics, on: night, calendar: cal))
        #expect(a != Wisdom.ofTheDay(Wisdom.classics, on: tomorrow, calendar: cal))
    }

    @Test func foundLinesDedupeAndCap() {
        var s = WisdomState()
        let a = WisdomLine(text: "Patience is strength.", source: "Book", origin: .book)
        let b = WisdomLine(text: "patience is  strength", source: "Book", origin: .book)
        #expect(s.addFound([a, b]).count == 1)
        #expect(s.addFound([a]).isEmpty)
        s.addFound((0..<(WisdomState.foundLimit + 10)).map { WisdomLine(text: "Line \($0) word", source: "B", origin: .book) })
        #expect(s.found.count == WisdomState.foundLimit)
    }
}

extension WisdomTests {
    @Test func leavesOutNarration() {
        #expect(!Wisdom.isAphorism("Physics could teach everything, and he was sure of it."))
        #expect(!Wisdom.isAphorism("The young engineer had read every book in the library."))
        #expect(!Wisdom.isAphorism("First, a free version of this book is being offered to the world."))
        #expect(Wisdom.isAphorism("Reading is the quiet habit that compounds over a lifetime."))
    }

    @Test func classicsAreManyUniqueAndKeepTheirIds() {
        #expect(Wisdom.classics.count >= 300)
        #expect(Set(Wisdom.classics.map { Wisdom.key($0.text) }).count == Wisdom.classics.count)
        // Seen and hidden lines are stored by id, so the first lines must never move.
        #expect(Wisdom.classics[0].text.hasPrefix("Very little is needed"))
        #expect(Wisdom.classics[26].source == "Friedrich Nietzsche")
    }
}
