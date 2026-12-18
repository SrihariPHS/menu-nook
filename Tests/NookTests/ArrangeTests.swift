import CoreGraphics
import Foundation
import Testing
@testable import NookCore

struct ArrangeTests {
    let all = ["timer", "book", "plan", "stats"]

    @Test func keepsYourOrderAndFitsNewThingsIn() {
        #expect(Arrange.order("", all: all) == all)
        #expect(Arrange.order("stats,timer,gone,timer", all: all) == ["stats", "timer", "book", "plan"])
        #expect(Arrange.order("plan,stats,book", all: all) == ["timer", "plan", "stats", "book"])
        #expect(Arrange.put("stats", at: 0, in: all) == ["stats", "timer", "book", "plan"])
        #expect(Arrange.put("timer", at: 99, in: all).last == "timer" && Arrange.put("new", at: -3, in: all).first == "new")
    }

    @Test func findsTheSlotUnderThePointer() {
        let row = (0..<4).map { CGRect(x: $0 * 40, y: 0, width: 36, height: 36) } + [CGRect(x: 0, y: 40, width: 36, height: 36)]
        #expect(Arrange.slot(CGPoint(x: -5, y: 10), in: row) == 0)
        #expect(Arrange.slot(CGPoint(x: 70, y: 10), in: row) == 2)
        #expect(Arrange.slot(CGPoint(x: 30, y: 50), in: row) == 5)
    }

    @Test func sizesSurviveBadText() {
        #expect(Arrange.sizes("sky:200,timer:,x,book:nan,next:210.4") == ["sky": 200, "next": 210.4])
        #expect(Arrange.text(["timer": 310.2, "sky": 200]) == "sky:200,timer:310")
    }

    @Test func knowsItsSites() {
        #expect(FeedSite.match(URL(string: "https://web.whatsapp.com/")!) == .whatsapp)
        #expect(FeedSite.match(URL(string: "https://youtu.be/abc")!) == .youtube)
        #expect(FeedSite.match(URL(string: "https://notinstagram.com/")!) == nil)
        for site in FeedSite.allCases { #expect(URL(string: site.home).flatMap(FeedSite.match) == site) }
        #expect(FeedSite.whatsapp.desktop && !FeedSite.instagram.desktop && FeedSite.whatsapp.name == "WhatsApp")
    }
}

struct LiveRowTests {
    @Test func pillsBecomeDotsBeforeAnythingIsLeftOut() {
        #expect(LiveRow.fit([80, 120], dot: 24, gap: 6, room: 300) == [80, 120])
        #expect(LiveRow.fit([80, 120], dot: 24, gap: 6, room: 130) == [80, 24])
        #expect(LiveRow.fit([80, 120, 60], dot: 24, gap: 6, room: 62) == [24, 24])
        #expect(LiveRow.fit([80], dot: 24, gap: 6, room: 0) == [24])
        #expect(LiveRow.fit([], dot: 24, gap: 6, room: 100).isEmpty)
        #expect(LiveRow.starts([24, 80], gap: 6) == [6, 36])
    }

    @Test func rememberMakesANoteThatComesBack() {
        func parse(_ s: String) -> QuickCommand? { .parse(s, tools: [], now: .now) }
        #expect(parse("remember ephemeral: lasting a short time") == .remember("ephemeral: lasting a short time"))
        #expect(parse("Remember to call mum") == .todo(title: "Remember to call mum", at: nil))
    }
}
