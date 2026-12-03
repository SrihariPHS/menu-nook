import Foundation
import Testing
@testable import NookCore

struct PlanTests {
    static let cal = TimeInputTests.utc
    /// Thursday 2026-12-03 14:00 UTC
    static let now = TimeInputTests.now

    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test(arguments: [
        ("call mum tomorrow 4pm", "call mum", at(4, 16)),
        ("fri 9am standup", "standup", at(4, 9)),
        ("pay rent on friday", "pay rent", at(4, 9)),
        ("dinner tonight", "dinner", at(3, 20)),
        ("email boss at 5", "email boss", at(3, 17)),
        ("buy milk today", "buy milk", at(3, 15)),          // 9:00 has passed: an hour from now
        ("sat 10am chores", "chores", at(5, 10)),
        ("thu 9am review", "review", at(10, 9)),            // today's 9:00 is gone: next week
        ("meeting at 16:30 tomorrow", "meeting", at(4, 16, 30)),
        ("stretch in 20m", "stretch", at(3, 14, 20)),
        ("call back in 2 hours", "call back", at(3, 16)),
        ("gym tomorrow at 7", "gym", at(4, 7)),
        ("dentist tmrw at 3", "dentist", at(4, 15)),
        ("Call mum, tomorrow, 4pm", "Call mum", at(4, 16)),
    ])
    func times(line: String, title: String, date: Date) {
        let r = PlanInput.parse(line, now: Self.now, calendar: Self.cal)
        #expect(r.title == title)
        #expect(r.remindAt == date)
    }

    @Test(arguments: ["read 20 pages", "put it in 2 boxes", "SAT prep", "sun cream", "chapter 3", "todays plan"])
    func noTime(line: String) {
        let r = PlanInput.parse(line, now: Self.now, calendar: Self.cal)
        #expect(r.title == line)
        #expect(r.remindAt == nil)
    }

    @Test func rememberRhythm() {
        var note = PlanItem(kind: .note, title: "Spanish verbs", now: Self.now)
        note.startRemembering(now: Self.now, calendar: Self.cal)
        #expect(note.remindAt == Self.at(4, 9))
        var day = Self.at(4, 10)
        var expected: [Date] = []
        for gap in Plan.rememberDays.dropFirst() {
            note.revised(now: day, calendar: Self.cal)
            expected.append(Plan.reviseDate(afterDays: gap, from: day, calendar: Self.cal))
            #expect(note.remindAt == expected.last)
            day = note.remindAt!
        }
        note.revised(now: day, calendar: Self.cal)
        #expect(note.remember == nil && note.remindAt == nil)
    }

    @Test func ordering() {
        let n = Self.now
        var a = PlanItem(kind: .todo, title: "later", remindAt: n + 7200, now: n - 300)
        let b = PlanItem(kind: .todo, title: "soon", remindAt: n + 600, now: n - 200)
        let c = PlanItem(kind: .todo, title: "untimed old", now: n - 100)
        let d = PlanItem(kind: .todo, title: "untimed new", now: n - 50)
        var e = PlanItem(kind: .todo, title: "done today", now: n - 900)
        e.toggleDone(now: n - 60)
        var f = PlanItem(kind: .todo, title: "done yesterday", now: n - 90_000)
        f.toggleDone(now: n - 86_400)
        let note = PlanItem(kind: .note, title: "a note", now: n)
        let items = [a, b, c, d, e, f, note]
        #expect(Plan.todos(items, now: n, keepDone: false, calendar: Self.cal).map(\.title)
                == ["soon", "later", "untimed new", "untimed old", "done today"])
        #expect(Plan.todos(items, now: n, keepDone: true, calendar: Self.cal).count == 6)
        #expect(Plan.stale(items, now: n, calendar: Self.cal) == [f.id])

        a.toggleDone(now: n)
        #expect(!a.reminderLive)
    }

    @Test func notesPinnedFirst() {
        let n = Self.now
        var old = PlanItem(kind: .note, title: "old pinned", now: n - 1000)
        old.pinned = true
        let fresh = PlanItem(kind: .note, title: "fresh", now: n)
        let mid = PlanItem(kind: .note, title: "mid", now: n - 500)
        #expect(Plan.notes([mid, fresh, old]).map(\.title) == ["old pinned", "fresh", "mid"])
    }

    @Test func badgeAndScheduling() {
        let n = Self.now
        var dueSoon = PlanItem(kind: .todo, title: "today", remindAt: n + 3600, now: n)
        let tomorrow = PlanItem(kind: .todo, title: "tomorrow", remindAt: n + 86_400, now: n)
        var note = PlanItem(kind: .note, title: "revise", now: n)
        note.remember = 0
        note.remindAt = n - 60
        let items = [dueSoon, tomorrow, note]
        #expect(Plan.badgeCount(items, now: n, calendar: Self.cal) == 2)
        #expect(Plan.nextFire(items) == n - 60)

        note.notified = note.remindAt
        #expect(Plan.nextFire([dueSoon, tomorrow, note]) == n + 3600)

        dueSoon.notified = dueSoon.remindAt
        dueSoon.snooze(600, now: n)
        #expect(dueSoon.pending && dueSoon.remindAt == n + 600)
    }

    @Test func find() {
        let n = Self.now
        let a = PlanItem(kind: .todo, title: "Call mum", now: n)
        let b = PlanItem(kind: .todo, title: "Call the bank", now: n)
        #expect(Plan.find("call mum", in: [a, b])?.id == a.id)
        #expect(Plan.find("call the", in: [a, b])?.id == b.id)
        #expect(Plan.find(String(b.id.uuidString.prefix(6)), in: [a, b])?.id == b.id)
        #expect(Plan.find("", in: [a, b]) == nil)
    }

    @Test func decodesSparseFile() throws {
        let json = #"{"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"hi"}]}"#
        let state = try JSONDecoder().decode(PlanState.self, from: Data(json.utf8))
        #expect(state.items.first?.kind == .todo)
        #expect(state.items.first?.steps == [])
    }
}
