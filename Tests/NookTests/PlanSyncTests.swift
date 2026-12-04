import Foundation
import Testing
@testable import NookCore

@Suite struct PlanSyncTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func todo(_ title: String, link: String? = nil, at: Date? = nil, edited: Date? = nil) -> PlanItem {
        var i = PlanItem(kind: .todo, title: title, remindAt: at, now: edited ?? t0)
        i.reminderID = link
        return i
    }

    @Test func newTodosArePushed() {
        let a = todo("call mum")
        let r = PlanSync.reminders([a], remote: [])
        #expect(r.push == [a.id])
        #expect(!r.changed)
    }

    @Test func notesNeverSync() {
        let n = PlanItem(kind: .note, title: "verbs", now: t0)
        let r = PlanSync.reminders([n], remote: [])
        #expect(r.push.isEmpty && r.items == [n])
    }

    @Test func deletedInRemindersIsDeletedHere() {
        let r = PlanSync.reminders([todo("gone", link: "R1")], remote: [])
        #expect(r.items.isEmpty && r.changed)
    }

    @Test func newerReminderWins() {
        let a = todo("call mum", link: "R1")
        let remote = LinkedReminder(id: "R1", title: "call dad", done: t0.addingTimeInterval(50), modified: t0.addingTimeInterval(60))
        let r = PlanSync.reminders([a], remote: [remote])
        #expect(r.items[0].title == "call dad")
        #expect(r.items[0].isDone)
        #expect(r.push.isEmpty && r.changed)
    }

    @Test func newerTodoIsPushed() {
        let a = todo("call dad", link: "R1", edited: t0.addingTimeInterval(120))
        let remote = LinkedReminder(id: "R1", title: "call mum", modified: t0)
        let r = PlanSync.reminders([a], remote: [remote])
        #expect(r.push == [a.id] && r.items[0].title == "call dad" && !r.changed)
    }

    @Test func agreeingSidesDoNothing() {
        // Writing a reminder bumps its modified date: the echo must not loop.
        let a = todo("tea", link: "R1", at: t0)
        let remote = LinkedReminder(id: "R1", title: "tea", due: t0.addingTimeInterval(20), modified: t0.addingTimeInterval(500))
        let r = PlanSync.reminders([a], remote: [remote])
        #expect(r.push.isEmpty && !r.changed && r.items == [a])
    }

    @Test func openRemindersArriveAsTodos() {
        let remote = [LinkedReminder(id: "R9", title: "buy milk", due: t0, notes: "oat"),
                      LinkedReminder(id: "R8", title: "old", done: t0)]
        let r = PlanSync.reminders([], remote: remote)
        #expect(r.items.count == 1)
        #expect(r.items[0].title == "buy milk" && r.items[0].body == "oat" && r.items[0].reminderID == "R9" && r.items[0].remindAt == t0)
    }

    @Test func calendarSteps() {
        var timed = todo("dentist", at: t0)
        #expect(PlanSync.event(for: timed, remote: nil) == .write)
        timed.eventID = "E1"
        #expect(PlanSync.event(for: timed, remote: LinkedEvent(start: t0)) == .none)
        #expect(PlanSync.event(for: timed, remote: nil) == .dropTime)
        let moved = t0.addingTimeInterval(3600)
        #expect(PlanSync.event(for: timed, remote: LinkedEvent(start: moved, modified: t0.addingTimeInterval(10))) == .takeTime(moved))
        #expect(PlanSync.event(for: timed, remote: LinkedEvent(start: moved, modified: t0.addingTimeInterval(-10))) == .write)
        timed.remindAt = nil
        #expect(PlanSync.event(for: timed, remote: LinkedEvent(start: t0)) == .remove)
        #expect(PlanSync.event(for: todo("untimed"), remote: nil) == .none)
    }
}
