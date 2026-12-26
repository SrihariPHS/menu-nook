import Foundation
import Testing
@testable import NookCore

struct NookTimerTests {
    let t0 = Date(timeIntervalSince1970: 1_796_306_400)

    @Test func remainingAndProgress() {
        let t = NookTimer(duration: 1500, start: t0)
        #expect(t.state == .running)
        #expect(t.remaining(at: t0) == 1500)
        #expect(t.progress(at: t0) == 0)
        #expect(t.progress(at: t0 + 750) == 0.5)
        #expect(t.remaining(at: t0 + 9999) == 0)
    }

    @Test func pauseKeepsRemainingThenResumeShiftsEnd() {
        var t = NookTimer(duration: 1500, start: t0)
        t.pause(at: t0 + 10)
        #expect(t.state == .paused)
        #expect(t.remaining(at: t0 + 500) == 1490)
        t.resume(at: t0 + 100)
        #expect(t.state == .running)
        #expect(t.endDate == t0 + 1590)
    }

    @Test func extendAddsToRunningAndDuration() {
        var t = NookTimer(duration: 600, start: t0)
        t.extend(by: 60, now: t0)
        #expect(t.endDate == t0 + 660)
        #expect(t.duration == 660)
    }

    @Test func oneShotFinishes() {
        var t = NookTimer(duration: 60, start: t0)
        #expect(t.finish(at: t0 + 60) == false)
        #expect(t.state == .finished)
        #expect(t.finishedAt == t0 + 60)
    }

    @Test func repeatSkipsIntervalsMissedWhileAppWasDead() throws {
        var t = NookTimer(duration: 3600, start: t0, repeatEvery: 3600)
        let now = t0 + 3600 + 2.5 * 3600
        #expect(t.finish(at: now) == true)
        let next = try #require(t.endDate)
        #expect(next == t0 + 4 * 3600)
        #expect(next > now)
    }

    @Test func repeatOnTimeSchedulesExactlyOneIntervalLater() {
        var t = NookTimer(duration: 900, start: t0, repeatEvery: 900)
        _ = t.finish(at: t0 + 900)
        #expect(t.endDate == t0 + 1800)
    }

    @Test func dailyKeepsWallClockTimeAcrossDST() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-03-07 09:00 EST; DST starts 2026-03-08 02:00.
        let fired = try #require(cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        var t = NookTimer(endingAt: fired, now: fired - 60, daily: ClockTime(hour: 9, minute: 0))
        #expect(t.finish(at: fired, calendar: cal) == true)
        let next = try #require(t.endDate)
        #expect(cal.component(.hour, from: next) == 9)
        #expect(cal.component(.day, from: next) == 8)
        #expect(next.timeIntervalSince(fired) == 23 * 3600)
    }

    @Test(arguments: [0, 0.03, 0.05]) func dailyDealtWithEarlyRingsOnce(_ early: Double) throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let nine = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9)))
        var t = NookTimer(endingAt: nine, now: nine - 60, daily: ClockTime(hour: 9, minute: 0))
        let more = t.finish(at: nine - early, calendar: cal)
        #expect(more && t.endDate == nine + 86400)
    }
    @Test(arguments: [1e-12, 0, -5, 0.5]) func damagedRepeatRingsOnce(_ every: Double) {
        var t = NookTimer(name: "", duration: 60, start: t0, repeatEvery: every)
        let more = t.finish(at: t0 + 60)
        #expect(!more && t.state == .finished)
    }

    @Test func codableRoundTrip() throws {
        let t = NookTimer(name: "Tea", duration: 300, start: t0, repeatEvery: 300)
        let data = try JSONEncoder().encode(t)
        #expect(try JSONDecoder().decode(NookTimer.self, from: data) == t)
    }
}
