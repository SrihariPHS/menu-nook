import NookCore
import SwiftUI

/// Type anything: an app, a tool, a timer, a to-do, a sum or a setting. The best answer is first and
/// Return takes it, so the same letters always do the same thing. With nothing typed it is every
/// tool there is, by what it is for.
struct AllToolsPage: View {
    @Bindable var state: NotchController.State
    @State private var picked: String?
    @FocusState private var focused: Bool
    private static let wide: CGFloat = 640, rows = 5, row: CGFloat = 46
    private static let examples = ["WhatsApp", "25m tea", "call mum tomorrow 4pm", "20% of 85", "study maths 25/5x4"]
    private static let groups: [(String, [String])] = [
        ("Every day", ["timer", "plan", "clipboard", "book", "media", "tray"]),
        ("Web and people", ["feeds", "inbox", "float"]),
        ("This Mac", ["awake", "stats", "mirror", "clean", "menubar"]),
        ("For you", ["speak", "wisdom"]),
        ("Other apps", ["flick", "minicast"]),
    ]

    private var tools: [String] { Self.groups.flatMap(\.1).filter(Strip.isOn) }

    @State private var again: [Finding] = []

    var body: some View {
        let _ = state.arranged, _ = AppList.shared.apps
        let typed = !state.query.trimmingCharacters(in: .whitespaces).isEmpty, found = typed ? Finding.find(state.query) : []
        VStack(alignment: .leading, spacing: 14) {
            WellField(prompt: "Type an app, a timer, a to-do, a question…", symbol: "magnifyingglass", text: $state.query, focus: $focused)
            ZStack(alignment: .topLeading) {
                if typed { results(found).transition(.blurFade) } else { browse.transition(.blurFade) }
            }
            // One height, so nothing moves while you type.
            .frame(height: CGFloat(Self.rows) * (Self.row + 4) + 16, alignment: .topLeading)
        }
        .frame(width: Self.wide)
        .animation(Motion.page, value: typed)
        .onChange(of: state.query) { picked = nil; state.failed = nil }
        .modifier(Types(focus: $focused, draft: { state.query }))
        .pageKeys("all", move: move, enter: enter)
    }

    // MARK: Looking around

    private var browse: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.groups, id: \.0) { name, ids in
                let visible = ids.filter { !["speak", "wisdom"].contains($0) || Strip.isOn($0) }
                if !visible.isEmpty { line(name) { ForEach(visible, id: \.self) { ToolChip(id: $0, lit: picked == $0) } } }
            }
            Spacer(minLength: 0)
            // What you opened this way last is one click away; before that, what to try.
            if again.count > 1 {
                line("Recents") { ForEach(again) { f in Press { f.act() } label: { RecentChip(finding: f) }.buttonStyle(SoftPress(scale: 0.95)) } }
            } else {
            line("Try typing") {
                ForEach(Self.examples.prefix(4), id: \.self) { text in
                    Press { AppModel.shared.notch.beginLine(text) } label: {
                        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 11).frame(height: 28).background(.white.opacity(0.07), in: .capsule)
                    }
                    .buttonStyle(SoftPress(scale: 0.95))
                }
            }
            }
        }
        .animation(Motion.hover, value: picked)
        .onChange(of: AppList.shared.apps.count, initial: true) { again = Finding.recent(4) }
    }

    private func line(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.72)).frame(width: 96, alignment: .leading).accessibilityAddTraits(.isHeader)
            Wrap { content() }
        }
        .padding(.leading, 4)
    }

    // MARK: What was found

    private func results(_ found: [Finding]) -> some View {
        let first = picked ?? found.first?.id
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(found.prefix(Self.rows)) { f in FoundRow(finding: f, lit: f.id == first, height: Self.row, over: { picked = f.id }, act: { take(f) }) }
            Spacer(minLength: 0)
            if let failed = state.failed { Label(failed, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange).padding(.leading, 14) }
        }
        .frame(maxWidth: .infinity)
    }

    private func take(_ f: Finding) {
        if f.learns { Finding.chose(f, for: state.query) }
        if state.touring { state.tried.insert("type") }
        f.act()
    }

    // MARK: Keys

    private func move(_ by: Int) {
        let ids = state.query.isEmpty ? tools : Finding.find(state.query).prefix(Self.rows).map(\.id)
        guard !ids.isEmpty else { return }
        // The first result is already the one Return takes.
        let at = picked.flatMap(ids.firstIndex) ?? (state.query.isEmpty ? -1 : 0)
        picked = ids[min(ids.count - 1, max(0, at + by))]
    }
    private func enter() -> Bool {
        if state.query.isEmpty {
            guard let picked else { return false }
            AppModel.shared.notch.activate(picked, keyboard: true)
            return true
        }
        let found = Finding.find(state.query)
        if let chosen = found.first(where: { $0.id == picked }) ?? found.first { take(chosen) }
        return true
    }
}

private struct ToolChip: View {
    let id: String, lit: Bool
    @State private var over = false
    var body: some View {
        let notch = AppModel.shared.notch, on = Strip.isOn(id), badge = id == "book" || !on ? nil : AppModel.shared.tool(id)?.badge
        Press {
            if on { notch.activate(id) } else { withAnimation(Motion.layout) { Strip.set(id, true) }; notch.select(id) }
        } label: {
            HStack(spacing: 7) {
                Glyph(ToolCard.symbol(id)).font(.system(size: 13, weight: .medium)).frame(width: 18)
                Text(ToolCard.name(id)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                if badge != nil { Circle().fill(.white).frame(width: 5, height: 5) }
            }
            .foregroundStyle(.white.opacity(on ? 1 : 0.5))
            .padding(.horizontal, 10).frame(height: 34)
            .background(.white.opacity(over || lit ? 0.24 : on ? 0.12 : 0.05), in: .rect(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(SoftPress(scale: 0.95))
        .notchHover { over = $0; if on { notch.pointed(at: $0 ? id : nil) } }
        .animation(Motion.hover, value: over)
        .contextMenu { MenuLines(menu: ToolMenus.strip(id)) }
        .help(on ? [Strip.blurb(id), Shortcut(stored: Pref.string(Strip.shortcut(id)))?.label ?? ""].filter { !$0.isEmpty }.joined(separator: "  ") : "Off. Click to turn it on. " + Strip.blurb(id))
        .accessibilityLabel(ToolCard.name(id)).accessibilityValue(on ? "" : "Off")
    }
}

private struct RecentChip: View {
    let finding: Finding
    var body: some View {
        HStack(spacing: 7) {
            if let art = finding.art { ArtIcon(image: art, size: 18) } else if let site = finding.site { SiteMark(site: site, size: 13) } else { Glyph(finding.symbol).font(.system(size: 12, weight: .medium)) }
            Text(finding.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 10).frame(height: 28).frame(maxWidth: 124).fixedSize(horizontal: true, vertical: false)
        .background(.white.opacity(0.12), in: .capsule)
    }
}

private struct FoundRow: View {
    let finding: Finding, lit: Bool, height: CGFloat
    let over: () -> Void, act: () -> Void
    var body: some View {
        Press(action: act) {
            HStack(spacing: 12) {
                Group {
                    if let art = finding.art { ArtIcon(image: art, size: 26) } else if let site = finding.site { SiteMark(site: site, size: 18) }
                    else { Glyph(finding.symbol).font(.system(size: 15, weight: .medium)) }
                }
                .frame(width: 28)
                Text(finding.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).layoutPriority(1)
                Text(finding.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                Spacer(minLength: 8)
                if lit { Text("Return").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 8).frame(height: 20).background(.white.opacity(0.14), in: .capsule) }
            }
            .padding(.horizontal, 12).frame(height: height).frame(maxWidth: .infinity)
            .background(.white.opacity(lit ? 0.16 : 0), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.985))
        .notchHover { if $0 { over() } }
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

// MARK: - Finding

/// One thing that can be opened, done or set.
struct Finding: Identifiable {
    /// In the order that breaks a tie.
    enum Kind: Int { case line, sum, tool, app, site, action, setting, todo, web }
    let kind: Kind, title: String, detail: String, symbol: String
    /// Other names for it.
    var also: [String] = []
    var art: NSImage?
    var site: FeedSite?
    let act: @MainActor () -> Void
    var id: String { "\(kind.rawValue)" + title + (kind == .setting ? detail : "") }
    /// What you pick for some letters is first the next time you type them.
    var learns: Bool { [.tool, .app, .site, .action, .setting].contains(kind) }

    private static let store = JSONStore<TypedHabits>.appSupport("typed")
    private static var habits = store.load().value ?? TypedHabits()
    static func chose(_ f: Finding, for typed: String) {
        guard habits.choice(for: typed) != f.id else { return }
        habits.chose(f.id, for: typed)
        try? store.save(habits)
    }
    static func recent(_ most: Int) -> [Finding] { habits.recent(most).compactMap { pick in find(pick.typed).first { $0.id == pick.id } } }
    static func forget() { habits = TypedHabits(); try? store.save(habits) }

    /// What can be done without opening its tool first.
    static var actions: [Finding] {
        let model = AppModel.shared, notch = model.notch
        func make(_ title: String, _ detail: String, _ symbol: String, _ also: [String], needs tool: String? = nil, _ act: @escaping @MainActor () -> Void) -> Finding? {
            if let tool, !Strip.isOn(tool) { return nil }
            return Finding(kind: .action, title: title, detail: detail, symbol: symbol, also: also, act: act)
        }
        let awake = model.tool("awake") as? AwakeTool
        return [
            make("New to-do", "⌘T", "plus.circle", ["task", "add", "reminder"], needs: "plan") { notch.activate("task") },
            make("New note", "⌘N", "note.text.badge.plus", ["write"], needs: "plan") { notch.activate("note") },
            make("Today", "What’s late or due today", "sun.horizon.fill", ["agenda", "due", "calendar"], needs: "plan") { notch.activate("today") },
            (model.tool("plan") as? PlanTool)?.links.agenda.first { $0.join != nil }.flatMap { event in
                make("Join " + event.title, event.start <= .now ? "Now" : Fmt.time(event.start), "video.fill", ["meeting", "call", "zoom", "teams", "meet"], needs: "plan") { event.join.map(PlanLinks.join) }
            },
            make("Remind me about this", "The page, file or words in front of you", "bell.badge", ["later", "reminder"], needs: "plan") { Remind.about(Remind.inFront()) },
            make("Copy words from the screen", "Drag around them", "text.viewfinder", ["ocr", "text", "picture", "screenshot"], needs: "clipboard") { ScreenPick.text() },
            make("Copy a colour from the screen", "Click anywhere", "eyedropper.halffull", ["color", "picker", "hex"], needs: "clipboard") { ScreenPick.colour() },
            make("Study", "Focus and breaks in rounds", "graduationcap.fill", ["pomodoro", "focus", "session"], needs: "timer") { (model.tool("timer") as? TimerTool)?.inputMode = .study; notch.reveal("timer", typing: true) },
            awake?.state.manual == nil
                ? make("Stay awake for an hour", "Keeps this Mac from sleeping", "cup.and.heat.waves", ["caffeine", "sleep"], needs: "awake") { awake?.begin(for: 3600); notch.endLine(); notch.confirm("Awake for an hour", symbol: "cup.and.heat.waves.fill") }
                : make("Let this Mac sleep", "Ends the session you started", "moon.zzz", ["awake", "caffeine"], needs: "awake") { awake?.end(); notch.endLine(); notch.confirm("It can sleep again", symbol: "moon.zzz.fill") },
            make("Play a copied link", "In a floating window", "pip.enter", ["float", "video"], needs: "float") {
                guard let float = model.tool("float") as? FloatTool else { return }
                if let url = FloatTool.clipboardLink(), float.open(url, from: notch.anchor) { notch.hide() } else { notch.confirm("Copy a link first", symbol: "link") }
            },
            make("Show hidden menu bar icons", "Until you’ve used them", "menubar.arrow.down.rectangle", ["bartender"], needs: "menubar") { notch.hide(); model.tool("menubar")?.perform(NookCommand(tool: "menubar", action: "show", args: ["all"])) },
            make("Lock the keyboard to clean it", "For a minute", "keyboard", ["wipe"], needs: "clean") { model.tool("clean")?.perform(NookCommand(tool: "clean", action: "")) },
            make("Settings", "Everything, in its own window", "gearshape", ["preferences", "options"]) { model.settings.show() },
        ].compactMap { $0 }
    }

    /// The best answer first. A timer, a link or a sum already says what it is, names go by how well
    /// they match, and keeping it as a to-do or looking it up are always there at the end.
    static func find(_ text: String) -> [Finding] {
        let model = AppModel.shared, notch = model.notch, typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        var first: [Finding] = [], last: [Finding] = []

        if let answer = Sum.answer(typed) {
            let words = Sum.text(answer)
            first.append(Finding(kind: .sum, title: words, detail: "Return copies it", symbol: "equal.circle") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(words, forType: .string)
                notch.endLine(); notch.confirm("Copied \(words)")
            })
        }
        if let command = QuickCommand.parse(text, tools: NotchController.lineNames, people: Chats.shared.people, now: .now), let meaning = LineMeaning.of(command) {
            let run = { @MainActor in notch.commitLine() }
            switch command {
            // Found by name below, with everything else that has one.
            case .tool: break
            case .todo: if Strip.isOn("plan") { last.append(Finding(kind: .todo, title: meaning.text, detail: typed, symbol: meaning.symbol, act: run)) }
            default: first.append(Finding(kind: .line, title: meaning.text, detail: "", symbol: meaning.symbol, act: run))
            }
        }
        last.append(Finding(kind: .web, title: "Search the web", detail: typed, symbol: "globe", art: AppArt.browserIcon) {
            var search = URLComponents(string: "https://www.google.com/search")!
            search.queryItems = [URLQueryItem(name: "q", value: typed)]
            guard let url = search.url else { return }
            notch.hide(); NSWorkspace.shared.open(url)
        })

        let chosen = habits.choice(for: typed)
        var named: [(finding: Finding, score: Int)] = []
        func offer(_ f: Finding) {
            guard let score = TypedSearch.score(typed, name: f.title, also: f.also) else { return }
            // A setting by the same name comes after the tool or app you named: "cpu" opens Stats, not its CPU switch.
            named.append((f, f.id == chosen ? 1000 : f.kind == .setting ? min(score, TypedSearch.sure + 20) : score))
        }
        if Strip.isOn("media"), MusicApp.used.contains(.spotify), TypedSearch.score(typed, name: "Spotify") != nil {
            offer(Finding(kind: .tool, title: "Spotify", detail: "Now playing in Nook", symbol: "music.note", art: MusicApp.spotify.icon) {
                UserDefaults.standard.set(MusicApp.spotify.rawValue, forKey: Pref.mediaApp)
                notch.activate("media", keyboard: true)
            })
        }
        for p in NotchController.findable { offer(Finding(kind: .tool, title: p.name, detail: p.id == "sky" ? "The week ahead" : Strip.blurb(p.id), symbol: p.symbol, also: p.words) { notch.activate(p.id, keyboard: true) }) }
        for app in AppList.shared.apps where TypedSearch.score(typed, name: app.name) != nil { offer(Finding(kind: .app, title: app.name, detail: "App", symbol: "app", art: AppList.shared.icon(app)) { AppList.shared.open(app) }) }
        if Strip.isOn("feeds") {
            for site in FeedSite.allCases {
                offer(Finding(kind: .site, title: site.name, detail: "In a quick window", symbol: "globe", also: site == .x ? ["twitter"] : [], site: site) { let from = notch.anchor; notch.hide(); (model.tool("float") as? FloatTool)?.showFeed(site, from: from) })
            }
        }
        // One or two letters would match half of these, and nobody types one to find a setting.
        if typed.count > 2 {
            actions.forEach(offer)
            for id in Output.all where id != Output.device {
                let (name, symbol) = Sound.describe(id)
                offer(Finding(kind: .action, title: "Play sound on \(name)", detail: "", symbol: symbol, also: [name, "sound", "speakers", "headphones", "output"]) { Output.use(id); notch.endLine(); notch.confirm("Sound plays on \(name)", symbol: symbol) })
            }
            for s in SettingsIndex.find(text).filter({ !$0.isTool }).prefix(3) {
                let f = Finding(kind: .setting, title: s.title, detail: "Settings, " + s.place, symbol: "gearshape") { model.settings.show(s.section) }
                // By what it is called. One that only mentions the word is for when nothing else fits.
                if TypedSearch.score(typed, name: s.title) != nil { offer(f) } else if named.isEmpty { named.append((f, 10)) }
            }
        }
        let best = named.enumerated().sorted { a, b in
            (b.element.score, a.element.finding.kind.rawValue, a.offset) < (a.element.score, b.element.finding.kind.rawValue, b.offset)
        }.map(\.element)
        // A guess (a slip of a key, letters in order) may come first for one word, which is usually a name. After
        // a sentence it comes after the to-do, so Return still writes it down.
        let oneWord = typed.split(whereSeparator: \.isWhitespace).count == 1
        let lead = best.filter { oneWord || $0.score >= TypedSearch.sure }.map(\.finding), after = best.filter { !oneWord && $0.score < TypedSearch.sure }.map(\.finding)
        let room = max(0, 5 - first.count - last.count), shown = Array(lead.prefix(room))
        return first + shown + last + after.prefix(max(0, room - shown.count))
    }
}

/// What a typed line will do, in words.
enum LineMeaning {
    static func of(_ command: QuickCommand) -> (symbol: String, text: String)? {
        switch command {
        case .timer(let input, let name):
            let what = switch input { case .duration(let s): Fmt.short(s); default: "until " + input.endDate(after: .now).formatted(date: .omitted, time: .shortened) }
            return ("timer", "Start a timer, \(what)" + (name.isEmpty ? "" : ", \(name)"))
        case .link(let url): return ("pip.enter", "Open \(url.host() ?? "link")")
        case .about(let when): return ("bell.fill", PlanInput.parse("x " + when, now: .now).remindAt.map { "Remind me about this " + PlanTool.when($0) } ?? "Remind me about this")
        case .study(let words): let s = StudyPlan.parse(words); return ("graduationcap.fill", "Study, \(s.plan.rounds) × \(Fmt.short(s.plan.focus))")
        case .message(let id, _): return ("paperplane.fill", "Write to \(Chats.shared.person(id)?.name ?? "them")")
        case .note: return ("note.text", "Save as a note")
        case .remember: return ("textformat.abc", "Remember it for me")
        case .todo(_, let at): return ("checklist", at.map { "Remind me " + PlanTool.when($0) } ?? "Add a to-do")
        case .tool: return nil
        }
    }
}

extension NotchController {
    /// Tools that are on, by every name people use for them.
    static var findable: [(id: String, name: String, symbol: String, words: [String])] {
        let names = lineNames
        return (Strip.all.filter(Strip.isOn).compactMap(made) + [place("sky")].compactMap { $0 }).map { p in (p.id, p.name, p.symbol, names.filter { $0.id == p.id }.map(\.name)) }
    }

    /// Only undoes what focusing selected: all of it. A caret you have put somewhere stays there.
    static func caretToEnd(of text: String) {
        let all = NSRange(location: 0, length: text.utf16.count)
        guard all.length > 0 else { return }
        for editor in NSApp.windows.compactMap({ $0.firstResponder as? NSTextView }) where editor.string == text && editor.selectedRange() == all {
            editor.setSelectedRange(NSRange(location: all.length, length: 0))
        }
    }
}
