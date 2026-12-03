import Foundation
import Testing
@testable import NookCore

struct TimeInputTests {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    /// 2026-12-03 14:00:00 UTC
    static let now = Date(timeIntervalSince1970: 1_796_306_400)

    @Test(arguments: zip(
        ["90s", "25m", "1h", "1h30", "1h30m", "2h5m10s", "25", "1.5h", "in 10 min", " 45 MIN ", "1 hour 15 minutes", "every 2h"],
        [90.0, 1500, 3600, 5400, 5400, 7510, 1500, 5400, 600, 2700, 4500, 7200]
    ))
    func durations(input: String, seconds: Double) {
        #expect(TimeInput.parse(input) == .duration(seconds))
    }

    @Test(arguments: ["", "abc", "0", "-5", "25x", "1h30x", "99:99", "13pm", "5m1h", "8d", "24:00", "3:75"])
    func rejects(input: String) {
        #expect(TimeInput.parse(input) == nil)
    }

    @Test(arguments: zip(
        ["3pm", "3:30pm", "15:30", "12am", "12pm", "at 9", "3:30", "09:30", "0:15", "at 7:05 am"],
        [(15, 0, false), (15, 30, false), (15, 30, false), (0, 0, false), (12, 0, false),
         (9, 0, true), (3, 30, true), (9, 30, false), (0, 15, false), (7, 5, false)]
    ))
    func clocks(input: String, expected: (Int, Int, Bool)) {
        #expect(TimeInput.parse(input) == .clock(hour: expected.0, minute: expected.1, ambiguous: expected.2))
    }

    @Test func leadingTimeThenName() throws {
        let a = try #require(TimeInput.parseLeading("25m tea"))
        #expect(a.0 == .duration(1500) && a.name == "tea")
        let b = try #require(TimeInput.parseLeading("3:30 pm call mum"))
        #expect(b.0 == .clock(hour: 15, minute: 30, ambiguous: false) && b.name == "call mum")
        let c = try #require(TimeInput.parseLeading("1 hour 15 minutes"))
        #expect(c.0 == .duration(4500) && c.name.isEmpty)
        #expect(TimeInput.parseLeading("tea 25m") == nil)
    }

    @Test func durationEndDate() {
        let end = TimeInput.duration(1500).endDate(after: Self.now, calendar: Self.utc)
        #expect(end == Self.now.addingTimeInterval(1500))
    }

    @Test func ambiguousClockPicksSoonerHalfOfDay() throws {
        // 3:30 at 14:00 → 15:30 today, not 03:30 tomorrow.
        let end = try #require(TimeInput.parse("3:30")).endDate(after: Self.now, calendar: Self.utc)
        #expect(end == Self.now.addingTimeInterval(90 * 60))
    }

    @Test func pastClockRollsToTomorrow() throws {
        let end = try #require(TimeInput.parse("1pm")).endDate(after: Self.now, calendar: Self.utc)
        #expect(end == Self.now.addingTimeInterval(23 * 3600))
    }

    @Test func atBareHourIsAClockTime() throws {
        let end = try #require(TimeInput.parse("at 9")).endDate(after: Self.now, calendar: Self.utc)
        #expect(end == Self.now.addingTimeInterval(7 * 3600)) // 21:00 today
    }
}
