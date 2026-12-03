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
