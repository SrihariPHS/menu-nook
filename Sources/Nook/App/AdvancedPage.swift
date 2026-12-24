#if !PORT
#if canImport(Darwin)
import Darwin
#endif
#endif
import NookCore
import SwiftUI

/// Settings › Advanced: everything that can cost battery, CPU or memory, in one place, each with
/// its switch, and a readout of what Nook is using. The readout is measured when the page opens
/// (or on Refresh); nothing here ticks.
struct AdvancedPage: View {
    @State private var usage = Usage.now()
    @AppStorage(Pref.speakSchedule) private var speak = true
    @AppStorage(Pref.wisdomSchedule) private var wisdom = true
    @AppStorage(Pref.wisdomBooks) private var books = true
    @AppStorage(Pref.planReminders) private var reminders = false
    @AppStorage(Pref.planCalendar) private var calendar = false
    @AppStorage(Pref.planAgenda) private var agenda = false
    @AppStorage(Pref.useAI) private var ai = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Memory", value: usage.memory)
                LabeledContent("CPU time since launch", value: usage.cpu)
                LabeledContent("Idle wakeups since launch", value: usage.wakeups)
                ForEach(usage.waiting, id: \.0) { LabeledContent($0.0, value: $0.1) }
                Button("Refresh") { usage = Usage.now() }
            } header: {
                Text("Right now")
            } footer: {
                Note("Measured when you open this page. Below are the things that can wake Nook while you're not using it.")
            }

            Section("Wakeups") {
                ChoicePicker("Timer ring", key: Pref.ringSteps, RingSteps.self)
                Note("While a timer runs, Smooth redraws the ring 100 times, In steps 12, Still never (the ring stays full).")
                ChoicePicker("Timer by the camera", key: Pref.timerMenuBar, MenuBarCountdown.self, segmented: false)
                Note("Seconds wakes Nook every second while a timer runs; minutes, once a minute.")
                ChoicePicker("Timing", key: Pref.precision, Precision.self)
                Note("Relaxed lets macOS wake Nook together with other apps. Timers and reminders may land up to 5 seconds late.")
            }

            Section {
                Toggle("Speaking questions", isOn: Binding(get: { speak }, set: { tool(SpeakTool.self, "speak")?.setSchedule($0) }))
                Toggle("Quotes", isOn: Binding(get: { wisdom }, set: { tool(WisdomTool.self, "wisdom")?.setSchedule($0) }))
                Toggle("Lines found in your books", isOn: $books)
#if !PORT
                Toggle("Apple Reminders", isOn: $reminders)
                Toggle("Apple Calendar", isOn: $calendar)
                Toggle("Today's agenda in Plan", isOn: $agenda)
#endif
                ChoicePicker("Updates", key: Pref.updates, UpdateMode.self, segmented: false)
            } header: {
                Text("Background work")
            } footer: {
                Note("Each of these wakes Nook now and then. Turned off, it costs nothing at all.")
            }

            Section("Memory") {
#if !PORT
                Toggle("Use Apple Intelligence", isOn: $ai)
                Note("Picks the lines worth keeping from your books and coaches your Speak answers, on this Mac. Off keeps the model out of memory; book lines are then chosen by pattern alone.")
#endif
                ChoicePicker("Free a closed book", key: Pref.readerMemory, ReaderMemory.self)
                Note("After 2 minutes, reopening is instant. Right away frees its pages sooner; reopening reads the file again.")
            }

            Section {
                Button("Use the thriftiest settings") { thriftiest() }
            } footer: {
                Note("A still ring with no countdown text, relaxed timing, books freed right away and Apple Intelligence off. Your schedules and connections stay as they are.")
            }
        }
        .onAppear { usage = Usage.now() }
    }

    private func tool<T>(_: T.Type, _ id: String) -> T? { AppModel.shared.tool(id) as? T }

    private func thriftiest() {
        let d = UserDefaults.standard
        d.set(RingSteps.still.rawValue, forKey: Pref.ringSteps)
        d.set(MenuBarCountdown.ring.rawValue, forKey: Pref.timerMenuBar)
        d.set(Precision.relaxed.rawValue, forKey: Pref.precision)
        d.set(ReaderMemory.free.rawValue, forKey: Pref.readerMemory)
        d.set(false, forKey: Pref.useAI)
        AppModel.shared.status.refresh()
        usage = Usage.now()
    }
}

/// A snapshot of what Nook is using and what is waiting to wake it.
private struct Usage {
    var memory = "–", cpu = "–", wakeups = "–"
    var waiting: [(String, String)] = []

    static func now() -> Usage {
        var u = Usage()
        #if PORT
        let v = Windows.values("self.usage")
        if let m = v.whole("memory") { u.memory = ByteCountFormatter.string(fromByteCount: Int64(m), countStyle: .memory) }
        if let s = v.number("cpu") { u.cpu = String(format: "%.1f s", s) }
        if let w = v.whole("wakeups") { u.wakeups = "\(w)" }
        #else
        var ri = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &ri) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        } == 0
        if ok {
            u.memory = ByteCountFormatter.string(fromByteCount: Int64(ri.ri_phys_footprint), countStyle: .memory)
            var tb = mach_timebase_info_data_t()
            mach_timebase_info(&tb)
            let hours = Double(mach_absolute_time() - ri.ri_proc_start_abstime) * Double(tb.numer) / Double(tb.denom) / 3.6e12
            let perHour = hours >= 1 ? " (\(Int(Double(ri.ri_pkg_idle_wkups) / hours)) an hour)" : ""
            u.wakeups = "\(ri.ri_pkg_idle_wkups)\(perHour)"
        }
        var r = rusage()
        if getrusage(RUSAGE_SELF, &r) == 0 {
            let s = Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
            u.cpu = String(format: "%.1f s", s)
        }
        #endif

        let now = Date()
        func next(_ d: Date?) -> String { d.map { $0 > now ? "in " + Fmt.short($0.timeIntervalSince(now)) : "now" } ?? "none" }
        let timers = (AppModel.shared.tool("timer") as? TimerTool)?.timers ?? []
        let mine = timers.filter { $0.owner == nil && $0.state == .running }
        u.waiting.append(("Your timers", mine.isEmpty ? "none" : "\(mine.count), next " + next(mine.compactMap(\.endDate).min())))
        u.waiting.append(("Speaking question", next(timers.first { $0.owner == "speak" }?.endDate)))
        u.waiting.append(("Next quote", next(timers.first { $0.owner == "wisdom" }?.endDate)))
        u.waiting.append(("Plan reminder", next((AppModel.shared.tool("plan") as? PlanTool).flatMap { Plan.nextFire($0.items) })))
        let last = UserDefaults.standard.double(forKey: "updates.lastCheck")
        u.waiting.append(("Update check", UpdateMode.current(Pref.updates) == .off ? "off"
            : next(Date(timeIntervalSince1970: max(last + 86_400, now.timeIntervalSince1970 + 60)))))
        return u
    }
}
