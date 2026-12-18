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
        // A tall tile, then two small ones stacked.
        let columns = [(rect: CGRect(x: 0, y: 0, width: 100, height: 100), small: false),
                       (rect: CGRect(x: 110, y: 0, width: 100, height: 45), small: true), (rect: CGRect(x: 110, y: 55, width: 100, height: 45), small: true)]
        #expect(Arrange.slot(CGPoint(x: 120, y: 50), inColumns: columns, stacks: true) == 2)
        #expect(Arrange.slot(CGPoint(x: 120, y: 95), inColumns: columns, stacks: true) == 3)
        #expect(Arrange.slot(CGPoint(x: 120, y: 95), inColumns: columns, stacks: false) == 1)
        #expect(Arrange.slot(CGPoint(x: 20, y: 95), inColumns: columns, stacks: true) == 0)
    }

    @Test func sizesSurviveBadText() {
        #expect(Arrange.sizes("sky:200,timer:,x,book:nan,next:210.4") == ["sky": 200, "next": 210.4])
        #expect(Arrange.text(["timer": 310.2, "sky": 200]) == "sky:200,timer:310")
    }

    @Test func smallTilesShareAColumnUntilItIsFull() {
        func small(_ id: String, _ least: Double) -> HomeGrid.Item { .init(id, tall: false, least: least) }
        let sky = HomeGrid.Item("sky", tall: true), next = small("next", 82), clips = small("clips", 84), music = small("music", 52)
        #expect(HomeGrid.columns([sky, next, clips], height: 184).map { $0.map(\.id) } == [["sky"], ["next", "clips"]])
        #expect(HomeGrid.columns([next, clips, music], height: 184).map(\.count) == [2, 1])
        #expect(HomeGrid.columns([next, clips, music], height: 250).map(\.count) == [3])
        #expect(HomeGrid.columns([next, sky, clips], height: 184).map(\.count) == [1, 1, 1])
        #expect(HomeGrid.columns([], height: 184).isEmpty)
        let h = HomeGrid.heights([next, clips], height: 184)
        #expect(abs(h.reduce(10, +) - 184) < 0.01 && h[0] >= 82 && h[1] >= 84)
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
