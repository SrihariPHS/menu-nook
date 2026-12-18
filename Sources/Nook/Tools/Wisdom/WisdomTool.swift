import AppKit
import NookCore
import PDFKit
import SwiftUI

/// A line of wisdom now and then: classics, lines found in pages you've already read, and lines
/// you keep. Like Speak, the schedule is an ordinary repeating Timer, so it adds no wakeups.
/// Book pages are read only when a line is due, off the main thread.
@Observable
final class WisdomTool: NookTool {
    let id = "wisdom"
    let name = "Wisdom"
    let symbol = "quote.opening"
    var tint: Color { .orange }
    var hasPanel: Bool { true }

    private(set) var state = WisdomState()

    @ObservationIgnored private let store = JSONStore<WisdomState>.appSupport("wisdom")
    @ObservationIgnored let card = WisdomCardController()
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    var timer: TimerTool? { AppModel.shared.tool("timer") as? TimerTool }
    var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }
    var books: BookTool? { AppModel.shared.tool("book") as? BookTool }
    var scheduled: NookTimer? { timer?.owned(by: id) }

    static let timerName = "A line of wisdom"

    func start() {
        if case .loaded(let saved) = store.load() { state = saved }
        // The filter improves over time; lines found by an older one that no longer pass go.
        state.found.removeAll { !Wisdom.isAphorism($0.text) || !WisdomJudge.spelledRight($0.text) }
        syncSchedule()
    }

    func willTerminate() { saveNow() }

    // MARK: Schedule

    func syncSchedule() {
        guard let timer else { return }
        let every = Double(max(1, UserDefaults.standard.integer(forKey: Pref.wisdomEvery))) * 60
        let current = timer.owned(by: id)
        if !Pref.bool(Pref.wisdomSchedule) {
            if let current { timer.stop(current.id, notifyOwner: false) }
            return
        }
        if current?.repeatEvery == every { return }
        if let current { timer.stop(current.id, notifyOwner: false) }
        timer.addOwned(by: id, every: every, name: Self.timerName)
    }

    func setSchedule(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.wisdomSchedule)
        syncSchedule()
    }

    // MARK: Lines

    /// Everything that may be shown, by the sources you chose (classics if nothing else).
    var pool: [WisdomLine] {
        var lines: [WisdomLine] = []
        if Pref.bool(Pref.wisdomClassics) { lines += Wisdom.classics }
        if Pref.bool(Pref.wisdomBooks) { lines += state.found }
        if Pref.bool(Pref.wisdomSaved) { lines += state.saved }
        return lines.isEmpty ? Wisdom.classics : lines
    }

    var today: WisdomLine? { Wisdom.ofTheDay(pool, hidden: state.hidden, on: .now) }

    /// A different line every time: the one shown longest ago (never one on screen right now),
    /// remembered as shown so the next ask moves on again.
    func fresh(not current: WisdomLine? = nil) -> WisdomLine? {
        var rng = SystemRandomNumberGenerator()
        let candidates = pool.filter { $0.id != current?.id }
        guard let line = Wisdom.next(from: candidates.isEmpty ? pool : candidates, shown: state.shown, hidden: state.hidden, using: &rng)
        else { return nil }
        state.shown[line.id] = .now
        saveSoon()
        return line
    }

    /// Shows the next line on the card (replacing the one there, if any).
    func show() {
        harvest { [weak self] in
            guard let self else { return }
            guard let line = fresh(not: whisper ?? card.line) else { return }
            let notch = AppModel.shared.notch
            // From the notch when there is one; the card is for a menu bar without it.
            if Pref.string(Pref.notchOpen) != "off", !notch.isOpen || notch.state.page == "whisper" {
                withAnimation(Motion.page) { whisper = line }
                notch.showWhisper(stays: WisdomStay.current(Pref.wisdomStay) != .fade)
            } else {
                card.show(line, tool: self)
            }
        }
    }

    /// The line the notch is showing by itself.
    private(set) var whisper: WisdomLine?
    func nextWhisper() { whisper = fresh(not: whisper) }

    /// Reads one page you've already read (never ahead of your place) in a recent book and keeps
    /// its quotable lines. One page per line shown keeps it cheap; the cache fills over time.
    private func harvest(then done: @escaping () -> Void) {
        guard Pref.bool(Pref.wisdomBooks), let books,
              var record = books.state.recent.prefix(3).filter({ $0.pageIndex > 0 }).randomElement()
        else { return done() }
        books.whenReadable(record.path) { [weak self] readable in
            guard let self, readable, let url = books.resolve(&record) else { return done() }
            let page = Int.random(in: 0...record.pageIndex)
            let title = record.title
            Task {
                let found = await WisdomJudge.pick(Self.lines(in: url, page: page))
                self.state.addFound(found.map { WisdomLine(text: $0, source: title, page: page + 1, origin: .book) })
                done()
            }
        }
    }

    @concurrent
    private static func lines(in url: URL, page: Int) async -> [String] {
        guard let text = PDFDocument(url: url)?.page(at: page)?.string else { return [] }
        return Wisdom.aphorisms(in: text)
    }

    /// Keep: into your own lines, and into Plan as a note that comes back on spaced reminders.
    func keep(_ line: WisdomLine) {
        if !state.saved.contains(where: { Wisdom.key($0.text) == Wisdom.key(line.text) }) {
            var mine = line
            mine.origin = .saved
            state.saved.insert(mine, at: 0)
            saveNow()
        }
        guard let plan, !plan.items.contains(where: { $0.kind == .note && $0.title.hasPrefix(line.text) }),
              let note = plan.add("\(line.text) — \(line.attribution)", kind: .note, parse: false) else { return }
        plan.setRemembering(note.id, true)
    }

    func isKept(_ line: WisdomLine) -> Bool {
        state.saved.contains { Wisdom.key($0.text) == Wisdom.key(line.text) }
    }

    /// Your own line, or text selected in the reader.
    @discardableResult
    func add(_ text: String, source: String, page: Int? = nil) -> WisdomLine? {
        let text = Wisdom.clean(text)
        guard !text.isEmpty, !state.saved.contains(where: { Wisdom.key($0.text) == Wisdom.key(text) }) else { return nil }
        let line = WisdomLine(text: text, source: source.isEmpty ? "You" : source, page: page, origin: .saved)
        withAnimation(Motion.pop) { state.saved.insert(line, at: 0) }
        saveNow()
        return line
    }

    func hide(_ line: WisdomLine) {
        state.hidden.insert(line.id)
        withAnimation(Motion.exit) { state.saved.removeAll { $0.id == line.id } }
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

    /// Settings → Wisdom → "Clicking the tile": a new line on the card at the top, or the panel.
    func click(from origin: NSRect?) {
        let folder = AppModel.shared.folder
        if WisdomClick.current(Pref.wisdomClick) == .card {
            folder.close()
            show()
        } else if folder.isOpen {
            folder.toggleSelection(id)
        } else {
            folder.open(select: id)
        }
    }

    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem("Show a line now", symbol: "quote.opening") { self.show() },
            ClosureMenuItem("Open the Wisdom panel", symbol: "rectangle.bottomhalf.filled") { AppModel.shared.folder.open(select: self.id) },
            ClosureMenuItem("Lines through the day", checked: Pref.bool(Pref.wisdomSchedule)) {
                self.setSchedule(!Pref.bool(Pref.wisdomSchedule))
            },
        ])
    }

    func panel() -> AnyView { AnyView(WisdomPanel(tool: self)) }
    func settings() -> AnyView { AnyView(WisdomSettingsPage(tool: self)) }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "fire":
            let from = UserDefaults.standard.integer(forKey: Pref.wisdomFrom), to = UserDefaults.standard.integer(forKey: Pref.wisdomTo)
            guard Speak.within(.now, from: from, to: to), !card.isShowing, !AppModel.shared.notch.isOpen else { return }
            show()
        case "", "now", "show": show()
        case "close":
            card.dismiss()
            if AppModel.shared.notch.state.page == "whisper" { AppModel.shared.notch.hide() }
        case "open": AppModel.shared.folder.open(select: id)
        case "add": add(cmd.args.first ?? "", source: cmd.args.dropFirst().first ?? "")
        case "stopped": UserDefaults.standard.set(false, forKey: Pref.wisdomSchedule)
        case "every":
            if let minutes = cmd.args.first.flatMap(Int.init), minutes > 0 {
                UserDefaults.standard.set(minutes, forKey: Pref.wisdomEvery)
                setSchedule(true)
            } else {
                setSchedule(false)
            }
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let saved = store.load().value ?? WisdomState()
        switch cmd.action.lowercased() {
        case "", "status":
            let on = Pref.bool(Pref.wisdomSchedule)
            let every = UserDefaults.standard.integer(forKey: Pref.wisdomEvery)
            if cmd.json {
                let obj: [String: Any] = ["schedule": on, "everyMinutes": every, "saved": saved.saved.count, "fromBooks": saved.found.count]
                return .output(String(decoding: try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
            }
            return .output((on ? "A line every \(Fmt.short(Double(every) * 60))." : "Lines are off.")
                           + " \(saved.saved.count) kept, \(saved.found.count) found in your books.")
        case "now", "show": return .forward("Showing a line…")
        case "close": return .forward("Closed the card.")
        case "today":
            state = saved
            guard let line = today else { return .output("Nothing to show.") }
            return .output("\(line.text)\n  — \(line.attribution)")
        case "list":
            let rows = cmd.args.first == "books" ? saved.found : saved.saved
            if cmd.json {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                return .output(String(decoding: (try? enc.encode(rows)) ?? Data(), as: UTF8.self))
            }
            guard !rows.isEmpty else { return .output("No lines yet. Try: nook wisdom add \"Calm is a decision.\" -- You") }
            return .output(rows.map { "\($0.text)\n  — \($0.attribution)" }.joined(separator: "\n"))
        case "add":
            // nook wisdom add <text> [-- source]
            let parts = cmd.args.split(separator: "--", maxSplits: 1)
            let text = parts.first?.joined(separator: " ") ?? ""
            guard !text.isEmpty else { return .failure("Try: nook wisdom add \"Calm is a decision.\" -- You") }
            let source = parts.count > 1 ? parts[1].joined(separator: " ") : ""
            return .forward("Kept.", NookCommand(tool: id, action: "add", args: [text, source]))
        case "every":
            let arg = cmd.args.joined(separator: " ")
            if arg.lowercased() == "off" { return .forward("Lines off", NookCommand(tool: id, action: "every", args: ["0"])) }
            guard case .duration(let s)? = TimeInput.parse(arg), s >= 60 else {
                return .failure("Try: nook wisdom every 2h (1m or more), or nook wisdom every off")
            }
            return .forward("A line every \(Fmt.short(s))", NookCommand(tool: id, action: "every", args: ["\(Int(s / 60))"]))
        default:
            return .failure("Unknown: nook wisdom \(cmd.action). See: nook help")
        }
    }

    var cliUsage: [String] {
        [
            "nook wisdom [status] [--json]             schedule and line counts",
            "nook wisdom now                           show a line of wisdom now (again: another)",
            "nook wisdom close                         close the card",
            "nook wisdom today                         the line of the day",
            "nook wisdom add <text> [-- source]        keep a line of your own",
            "nook wisdom list [books] [--json]         lines you kept (or found in your books)",
            "nook wisdom every <2h|off>                how often lines appear",
        ]
    }
}

// MARK: - Folder panel

struct WisdomPanel: View {
    let tool: WisdomTool
    @AppStorage(Pref.wisdomSchedule) private var on = true
    @AppStorage(Pref.wisdomEvery) private var every = 120
    @State private var line: WisdomLine?
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let line {
                WisdomQuote(line: line, size: 18)
                    .id(line.id)
                    .transition(.blurFade)
                HStack(spacing: 8) {
                    WisdomButton(tool.isKept(line) ? "Kept in Plan" : "Keep", symbol: tool.isKept(line) ? "checkmark" : "bookmark") {
                        withAnimation(Motion.pop) { tool.keep(line) }
                    }
                    WisdomButton("Another", symbol: "arrow.clockwise") {
                        withAnimation(Motion.pop) { self.line = tool.fresh(not: line) }
                    }
                    Spacer()
                }
            }

            TextField("Keep a line of your own…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .serif))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 9, style: .continuous))
                .onSubmit {
                    if let added = tool.add(text, source: "You") { withAnimation(Motion.pop) { line = added } }
                    text = ""
                }

            Toggle(isOn: Binding(get: { on }, set: { tool.setSchedule($0) })) {
                if on, let t = tool.scheduled {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        Text("Next in \(Fmt.minutes(t.remaining(at: ctx.date))) · every \(Fmt.short(Double(every) * 60))")
                    }
                } else {
                    Text("Lines through the day")
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)

            Text("\(Wisdom.classics.count) classics · \(tool.state.found.count) from your books · \(tool.state.saved.count) kept")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .contentTransition(.numericText())
        }
        .padding(14)
        .panelFrame(.leading)
        // A new line every time the panel opens, never the same one twice in a row.
        .onAppear { if line == nil { line = tool.fresh() } }
    }
}

/// The quote itself, set like a book's epigraph.
struct WisdomQuote: View {
    let line: WisdomLine
    var size: CGFloat = 17

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(line.text)
                .font(.system(size: size, weight: .semibold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            Text("— \(line.attribution)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.79))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WisdomButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    init(_ title: String, symbol: String, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.action = action }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.5), in: .capsule)
        }
        .buttonStyle(PressableStyle(scale: 0.96))
    }
}

extension AnyTransition {
    /// One thing giving way to another in place. It used to blur, but that is drawn by the CPU on
    /// every frame; a fade with a breath of scale reads the same.
    static var blurFade: AnyTransition {
        Motion.moves ? .modifier(active: BlurFade(amount: 1), identity: BlurFade(amount: 0)) : .opacity
    }
}

private struct BlurFade: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View { content.opacity(1 - amount).scaleEffect(1 - 0.04 * amount) }
}

// MARK: - Settings

struct WisdomSettingsPage: View {
    let tool: WisdomTool
    @AppStorage(Pref.wisdomSchedule) private var on = true
    @AppStorage(Pref.wisdomEvery) private var every = 120
    @AppStorage(Pref.wisdomFrom) private var from = 540
    @AppStorage(Pref.wisdomTo) private var to = 1260
    @AppStorage(Pref.wisdomClassics) private var classics = true
    @AppStorage(Pref.wisdomBooks) private var books = true
    @AppStorage(Pref.wisdomSaved) private var saved = true
    @AppStorage(Pref.wisdomInPlan) private var inPlan = true

    var body: some View {
        Form {
            Section {
                Toggle("Show lines through the day", isOn: Binding(get: { on }, set: { tool.setSchedule($0) }))
                Picker("Every", selection: Binding(get: { every }, set: { every = $0; tool.syncSchedule() })) {
                    ForEach([1, 3, 5, 10, 15, 30, 45, 60, 90, 120, 180, 240, 360], id: \.self) { Text(Fmt.short(Double($0) * 60)).tag($0) }
                }
                ChoicePicker("Clicking the Wisdom tile", key: Pref.wisdomClick, WisdomClick.self, segmented: false)
                LabeledContent("Between") {
                    HStack {
                        DatePicker("", selection: minutes($from), displayedComponents: .hourAndMinute).labelsHidden()
                        Text("and")
                        DatePicker("", selection: minutes($to), displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
                ChoicePicker("The card", key: Pref.wisdomStay, WisdomStay.self, segmented: false)
            } header: {
                Text("Schedule")
            } footer: {
                Note("The schedule is a repeating timer called “\(WisdomTool.timerName)”: pause or stop it in the Timer panel like any other.")
            }
            Section {
                Toggle("Classics (Marcus Aurelius, Seneca, Lao Tzu…)", isOn: $classics)
                Toggle("Lines from the books I'm reading", isOn: $books)
                Toggle("Lines I've kept", isOn: $saved)
            } header: {
                Text("Where lines come from")
            } footer: {
                Note("Book lines come only from pages you've already read, picked on this Mac. Select text in the reader and press ⌘K to keep it.")
            }
            Section {
                Toggle("Show the line of the day at the top of Plan", isOn: $inPlan)
                Note("Keep puts a line in Plan as a note that comes back on spaced reminders, so it sticks.")
            } header: {
                Text("Plan")
            }
            Section("Shortcut") {
                LabeledContent("Show a line of wisdom") { ShortcutRecorder(key: Pref.shortcutWisdom) }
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
}
