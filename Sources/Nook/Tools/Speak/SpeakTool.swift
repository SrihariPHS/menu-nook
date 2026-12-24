import AppKit
import NookCore
import SwiftUI

/// Speaking practice. Questions arrive on a schedule that is an ordinary repeating Timer (you
/// can see, pause or stop it on the Timer page), so there's no second scheduler: zero extra
/// wakeups. Answers are typed or dictated, then coached on-device.
@Observable
final class SpeakTool: NookTool {
    let id = "speak"
    let name = "Speak"
    let symbol = "text.bubble"
    var tint: Color { .purple }

    private(set) var state = SpeakState()
    /// A question that arrived and hasn't been answered: it waits as a dot by the camera for an hour.
    private(set) var waiting: (prompt: SpeakPrompt, until: Date)?
    func answerWaiting() { if let waiting { ask(waiting.prompt, focus: true) } }
    func skipWaiting(later: Bool = false) {
        if later { snooze() }
        withAnimation(Motion.page) { waiting = nil }
        if AppModel.shared.notch.state.page == "ask" { AppModel.shared.notch.hide() }
    }

    @ObservationIgnored private let store = JSONStore<SpeakState>.appSupport("speak")
    @ObservationIgnored let card = SpeakCardController()
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    var timer: TimerTool? { AppModel.shared.tool("timer") as? TimerTool }
    var scheduled: NookTimer? { timer?.owned(by: id) }

    static let timerName = "Speaking practice"

    func start() {
        if case .loaded(let saved) = store.load() { state = saved }
        syncSchedule()
    }

    func willTerminate() { saveNow() }

    // MARK: Schedule

    /// Make the repeating timer match the settings.
    func syncSchedule() {
        guard let timer else { return }
        let every = Double(max(5, UserDefaults.standard.integer(forKey: Pref.speakEvery))) * 60
        let current = timer.owned(by: id)
        if !Strip.isOn(id) || !Pref.bool(Pref.speakSchedule) {
            if let current { timer.stop(current.id, notifyOwner: false) }
            return
        }
        if current?.repeatEvery == every { return }
        if let current { timer.stop(current.id, notifyOwner: false) }
        timer.addOwned(by: id, every: every, name: Self.timerName)
    }

    func setSchedule(_ on: Bool) {
        if on { Strip.set(id, true) }
        UserDefaults.standard.set(on, forKey: Pref.speakSchedule)
        syncSchedule()
    }

    var topics: Set<SpeakTopic> {
        Set(Pref.string(Pref.speakTopics).split(separator: ",").compactMap { SpeakTopic(rawValue: String($0)) })
    }

    // MARK: Asking

    /// A question arrives. `focus`: open ready to type; otherwise a pill that waits for a click.
    func ask(focus: Bool) {
        guard !card.isShowing else { return }
        ask(question(), focus: focus)
    }

    /// The question asked longest ago, never the one already showing.
    func question(not current: SpeakPrompt? = nil) -> SpeakPrompt {
        var rng = SystemRandomNumberGenerator()
        var asked = state.asked
        if let current { asked[current.id] = .now; state.asked = asked; saveSoon() }
        return Speak.next(topics: topics, asked: asked, using: &rng)
    }

    func ask(_ prompt: SpeakPrompt, focus: Bool) {
        let notch = AppModel.shared.notch
        // Halfway through one already: that one comes back.
        guard !card.isShowing else { if focus { notch.select(id) }; return }
        state.asked[prompt.id] = .now
        saveSoon()
        waiting = nil
        if focus {
            // Asked for by name while it is off: it comes on, as the other tools do. Otherwise it has no page to open.
            Strip.set(id, true)
            card.begin(SpeakSession(prompt: prompt, phase: .asking), tool: self)
            notch.select(id)
        } else {
            waiting = (prompt, .now + 3600)
            notch.showWhisper("ask", stays: false)
        }
    }

    func review(_ a: SpeakAnswer) {
        Strip.set(id, true)
        card.begin(SpeakSession(review: a), tool: self)
        AppModel.shared.notch.select(id)
    }

    /// "Later": ask again in 10 minutes by restarting the schedule's countdown that short.
    func snooze() {
        guard let t = scheduled else { return }
        timer?.update(t.id) { $0.endDate = .now.addingTimeInterval(600) }
    }

    func record(_ a: SpeakAnswer) {
        state.record(a)
        saveNow()
    }

    func remove(_ id: UUID) {
        withAnimation(Motion.exit) { state.history.removeAll { $0.id == id } }
        saveNow()
    }

    private func saveSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        try? store.save(state)
    }

    // MARK: Tool surface

    func click(from origin: NSRect?) {
        AppModel.shared.notch.flip(id)
    }

    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem("Ask me a question now", symbol: "text.bubble") { self.ask(focus: true) },
            ClosureMenuItem("Questions through the day", checked: Pref.bool(Pref.speakSchedule)) {
                self.setSchedule(!Pref.bool(Pref.speakSchedule))
            },
        ])
    }

    func settings() -> AnyView { AnyView(SpeakSettingsPage(tool: self)) }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "fire":
            // The schedule's timer ended. Outside your hours, stay quiet.
            let from = UserDefaults.standard.integer(forKey: Pref.speakFrom), to = UserDefaults.standard.integer(forKey: Pref.speakTo)
            guard Speak.within(.now, from: from, to: to), timer?.focusing != true else { return }
            ask(focus: SpeakArrival.current(Pref.speakArrival) == .focus)
        case "", "now", "ask": ask(focus: true)
        case "open": Strip.set(id, true); AppModel.shared.notch.reveal(id)
        case "stopped": UserDefaults.standard.set(false, forKey: Pref.speakSchedule) // stopped from the Timer panel
        case "every":
            if let minutes = cmd.args.first.flatMap(Int.init), minutes > 0 {
                UserDefaults.standard.set(minutes, forKey: Pref.speakEvery)
                setSchedule(true)
            } else {
                setSchedule(false)
            }
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let saved = store.load().value ?? SpeakState()
        switch cmd.action.lowercased() {
        case "", "status":
            let on = Pref.bool(Pref.speakSchedule)
            let every = UserDefaults.standard.integer(forKey: Pref.speakEvery)
            let hours = "\(Self.clock(UserDefaults.standard.integer(forKey: Pref.speakFrom)))–\(Self.clock(UserDefaults.standard.integer(forKey: Pref.speakTo)))"
            if cmd.json {
                let obj: [String: Any] = ["schedule": on, "everyMinutes": every, "hours": hours, "answers": saved.history.count]
                return .output(String(decoding: try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
            }
            return .output((on ? "Questions every \(Fmt.short(Double(every) * 60)), \(hours)." : "Questions are off.")
                           + " \(saved.history.count) answer\(saved.history.count == 1 ? "" : "s") so far.")
        case "now", "ask": return .forward("Asking a question…")
        case "history":
            let rows = Array(saved.history.prefix(cmd.json ? 200 : 10))
            if cmd.json {
                let enc = JSONEncoder()
                enc.dateEncodingStrategy = .iso8601
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                return .output(String(decoding: (try? enc.encode(rows)) ?? Data(), as: UTF8.self))
            }
            guard !rows.isEmpty else { return .output("No answers yet. Try: nook speak now") }
            return .output(rows.map { a in
                "\(a.date.formatted(date: .abbreviated, time: .shortened))  \(a.question)\n  you: \(a.answer)" + (a.polished.map { "\n  polished: \($0)" } ?? "")
            }.joined(separator: "\n\n"))
        case "every":
            let arg = cmd.args.joined(separator: " ")
            if arg.lowercased() == "off" { return .forward("Questions off", NookCommand(tool: id, action: "every", args: ["0"])) }
            guard case .duration(let s)? = TimeInput.parse(arg), s >= 300 else {
                return .failure("Try: nook speak every 45m (5m or more), or nook speak every off")
            }
            return .forward("Questions every \(Fmt.short(s))", NookCommand(tool: id, action: "every", args: ["\(Int(s / 60))"]))
        default:
            return .failure("Unknown: nook speak \(cmd.action). See: nook help")
        }
    }

    var cliUsage: [String] {
        [
            "nook speak [status] [--json]              schedule and answer count",
            "nook speak now                            ask a speaking question now",
            "nook speak every <45m|off>                how often questions arrive",
            "nook speak history [--json]               your answers and their polished versions",
        ]
    }

    static func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }
}

// MARK: - Folder panel

// MARK: - Settings

struct SpeakSettingsPage: View {
    let tool: SpeakTool
    @AppStorage(Pref.speakSchedule) private var on = false
    @AppStorage(Pref.speakEvery) private var every = 60
    @AppStorage(Pref.speakFrom) private var from = 540
    @AppStorage(Pref.speakTo) private var to = 1260
    @AppStorage(Pref.speakTopics) private var topicsRaw = SpeakTopic.defaults.map(\.rawValue).joined(separator: ",")
    @AppStorage(Pref.speakCoach) private var coach = true
    @AppStorage(Pref.speakHints) private var hints = true
    @AppStorage(Pref.speakAskFirst) private var askFirst = false

    var body: some View {
        Form {
            Section {
                Toggle("Ask me questions through the day", isOn: Binding(get: { on }, set: { tool.setSchedule($0) }))
                Choose("Every", selection: Binding(get: { every }, set: { every = $0; tool.syncSchedule() }), menu: true, options: [30, 45, 60, 90, 120, 180].map { ($0, Fmt.short(Double($0) * 60)) })
                LabeledContent("Between") {
                    HStack {
                        DatePicker("", selection: minutes($from), displayedComponents: .hourAndMinute).labelsHidden()
                        Text("and")
                        DatePicker("", selection: minutes($to), displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
                ChoicePicker("When one arrives", key: Pref.speakArrival, SpeakArrival.self, segmented: false)
            } header: {
                Text("Questions")
            } footer: {
                Note("The schedule is a repeating timer called “\(SpeakTool.timerName)”: pause or stop it on the Timer page like any other. Outside these hours it stays quiet.")
            }
            Section("Topics") {
                ForEach(SpeakTopic.allCases, id: \.self) { t in
                    Toggle(isOn: topicBinding(t)) { Label(t.label, systemImage: t.symbol) }
                }
            }
            Section {
                Toggle("Coach my answers", isOn: $coach)
                ChoicePicker("Coach’s voice", key: Pref.speakTone, SpeakTone.self, segmented: false)
                ChoicePicker("Rewrite", key: Pref.speakRewrite, SpeakRewrite.self, segmented: false)
                Toggle("Ask what I meant before rewriting", isOn: $askFirst)
                Note(SpeakCoach.unavailableReason ?? "Uses Apple Intelligence on this Mac: private, free and offline. It runs only when you submit an answer.")
                Toggle("Show phrases that fit the question", isOn: $hints)
            } header: {
                Text("Coaching")
            }
        }
    }

    private func minutes(_ value: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(value.wrappedValue) * 60) },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    value.wrappedValue = c.hour! * 60 + c.minute!
                })
    }

    private func topicBinding(_ t: SpeakTopic) -> Binding<Bool> {
        Binding(get: { topicsRaw.split(separator: ",").contains(Substring(t.rawValue)) },
                set: { on in
                    var set = Set(topicsRaw.split(separator: ",").map(String.init))
                    if on { set.insert(t.rawValue) } else { set.remove(t.rawValue) }
                    topicsRaw = SpeakTopic.allCases.map(\.rawValue).filter(set.contains).joined(separator: ",")
                })
    }
}
