import NookCore
import SwiftUI

struct PlanSettingsPage: View {
    @AppStorage(Pref.planStartMinutes) private var start = 25
    @AppStorage(Pref.planSnooze) private var snooze = 10
    @AppStorage(Pref.planCard) private var card = true
    @AppStorage(Pref.planSound) private var sound = true
    @AppStorage(Pref.planGlow) private var glow = false
    @AppStorage(Pref.planBanner) private var banner = true
    @AppStorage(Pref.planUpNext) private var upNext = true
    @AppStorage(Pref.planReminders) private var reminders = false
    @AppStorage(Pref.planRemindersAlarm) private var remindersAlarm = false
    @AppStorage(Pref.planCalendar) private var calendar = false
    @AppStorage(Pref.planAgenda) private var agenda = false
    private var links: PlanLinks? { (AppModel.shared.tool("plan") as? PlanTool)?.links }

    var body: some View {
        Form {
            Section("To-dos") {
                ChoicePicker("Finished to-dos", key: Pref.planFinished, FinishedTodos.self)
                Stepper("Start runs a \(start)-minute timer", value: $start, in: 5...120, step: 5)
                Stepper("Snooze for \(snooze) minute\(snooze == 1 ? "" : "s")", value: $snooze, in: 1...60)
                Toggle("Show “Up next” in the Timer panel", isOn: $upNext)
                Note("The next to-do due today, with a Start button that runs a timer named after it.")
            }
            Section {
                Toggle("Card on screen", isOn: $card)
                Toggle("Sound", isOn: $sound)
                Toggle("Screen-edge glow", isOn: $glow)
                Toggle("Notification banner", isOn: $banner)
            } header: {
                Text("Reminders")
            } footer: {
                Note("The card offers Done, Snooze and Start (or Revised for notes), and also appears when a to-do's timer ends. Banners arrive even when Nook isn't running.")
            }
            Section {
                Toggle("Sync to-dos with Reminders", isOn: $reminders)
                if reminders {
                    Toggle("Reminders alerts too, for your iPhone and other devices", isOn: $remindersAlarm)
                }
                Toggle("Put timed to-dos on the calendar", isOn: $calendar)
                Toggle("Show what's left of today's calendar in Plan", isOn: $agenda)
                if let problem = links?.problem { Note(problem).foregroundStyle(.orange) }
            } header: {
                Text("Connections")
            } footer: {
                Note("All off until you turn them on. To-dos live in a “Nook” list in Reminders and change on both sides; timed ones go on a “Nook” calendar for as long as Start runs a timer. Clicking one in Reminders or Calendar opens it in Nook. Nook only wakes when something actually changes, so this costs no battery while idle.")
            }
            Section("Typing times") {
                Note("Words in the add line become a reminder and leave the title: “today”, “tonight”, “tomorrow”, a weekday (“fri”, “on friday”), a time (“4pm”, “16:30”, “at 5”) or “in 20m”. A bare number like “read 20 pages” is never a time.")
                Note("Help me remember (notes) brings a note back after 1, 3, 7, 14 and 30 days, at 9:00. Tap Revised to move on.")
            }
            Section("Shortcut") {
                LabeledContent("Add to Plan") { ShortcutRecorder(key: Pref.shortcutPlan) }
            }
        }
    }
}
