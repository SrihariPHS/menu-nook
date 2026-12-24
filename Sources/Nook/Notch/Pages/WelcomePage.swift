import NookCore
import SwiftUI

/// First run. Each step shows one thing by doing it, then you can. `nook tour` shows it again.
enum Welcome {
    static func startIfFirstRun() {
        guard !Pref.bool(Pref.onboarded) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { start() }
    }
    static func start() {
        let notch = AppModel.shared.notch
        AppModel.shared.settings.close()
        (notch.state.step, notch.state.touring, notch.state.tried) = (0, true, [])
        notch.select("welcome")
    }
    /// Over, or skipped. `to` is the page you chose to start with.
    static func finish(to page: String? = nil) {
        let first = !Pref.bool(Pref.onboarded)
        UserDefaults.standard.set(true, forKey: Pref.onboarded)
        UserDefaults.standard.removeObject(forKey: Pref.movedHere)
        ConnectPrompt.settled()
        AppModel.shared.notch.state.touring = false
        if let page { AppModel.shared.notch.select(page) } else { AppModel.shared.notch.back() }
        if first { Tips.shared.begin() }
    }
}

struct WelcomePage: View {
    @Bindable var state: NotchController.State
    static let steps = 21
    /// The first ones show what Nook does, a tool at a time; from here on you set it up.
    static let setup = 13
    private static let home = setup + 2
    private static let wide: CGFloat = 640, tall: CGFloat = 346

    private var camera: Bool { AppModel.shared.notch.screen?.nookConnection != nil }
    private var place: String { camera ? "camera" : "island" }
    /// Arranging Home by hand needs more room than choosing one.
    @State private var arranging = false
    private var last: Bool { state.step == Self.steps - 1 }

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                switch state.step {
                case 0: step(camera ? "Nook lives behind your camera" : "Nook lives at the top of your screen", Pref.bool(Pref.movedHere) ? "It has moved here from the menu bar, and the folder is gone. This is all there is to learn:" : "It stays out of the way until you want it. There is nothing to learn but this:") { OpeningDemo() }
                case 1: step("Type anything", "As soon as Nook opens you can type. It shows what it will do before you press Return.") { TypingDemo(state: state) }
                case 2: step("Getting around", "Nook is a few pages side by side. You never have to hunt for anything.") { AroundDemo() }
                case 3: step("Timers you can see", "For tea, the oven, a break or a study session. They keep going when Nook is closed.") { TimerDemo() }
                case 4: step("To-dos that remind you", "Write it the way you’d say it. Nook works out when to remind you.") { TodoDemo() }
                case 5: step("Notes that help you remember", "For words, facts or anything you’re learning. Nook brings the note back just before you’d forget it.") { RememberDemo() }
                case 6: step("Everything you copy, kept", "Copied something an hour ago and copied over it since? It’s still here.") { ClipsDemo() }
                case 7: step("Websites in small windows", "A chat, a feed or a video beside your work. One shortcut brings it, the same one puts it away.") { SitesDemo() }
                case 8: step("Books that keep your place", "Drop a PDF on the \(place) to add it. The shortcut opens it from any app, at the page you left.") { BookDemo() }
                case 9: step("Beside the \(place)", "You can see what’s going on without opening anything.") { BesideDemo() }
                case 10: step("Drop things on it", "The \(place) is somewhere to put files for a moment.") { DropDemo() }
                case 11: step("And the rest", "Press one to turn it on. You can turn any of them on or off later in Settings, or type its name to open it.") { MoreTools() }
                case 12: step("Light on your Mac", "These are real figures from this Mac, measured as you look.") { LightDemo() }
                case 13: step("Choose how Nook looks", "Option-drag the closed island to move it. You can change its shape and position in Settings → Opening.") { IslandChoices().padding(.top, 24) }
                case 14: step("What will you use most?", "Your picks sit in the strip under Nook. Everything else is still there when you type its name.") { Uses() }
                case 15: step("Choose your Home", arranging ? "Everything here moves. Add what you want from the row at the bottom." : "Home is what you see first. Start from one of these, then arrange it how you like.") {
                    if arranging { ArrangeHome(state: state).transition(.blurFade) } else { HomeChoices().transition(.blurFade) }
                }
                .overlay(alignment: .topTrailing) {
                    HoodButton(title: arranging ? "Done" : "Arrange it yourself", symbol: arranging ? "checkmark" : "hand.draw.fill", filled: true, label: true) { withAnimation(Motion.page) { arranging.toggle() } }
                }
                case 16: step("Make it yours", "It changes as you choose. All of this and more is in Settings.") { MakeItYours() }
                case 17: step("Open things without the pointer", "These work in any app. Click one to press keys of your own.") { ShortcutChoices() }
                case 18: step("Worth a minute now", "These need your OK or a choice from you first. Skip any you don’t want.") { WorthSettingUp() }
                case 19: step("Apps that work with Nook", "Each one is its own app. Connect it and you can use it from the \(place) too. All of them are optional.") { OtherApps() }
                default: step("You’re ready", "Start with one of these, or just close it and get on with your day.") { FirstThings() }
                }
            }
            .frame(width: Self.wide, height: arranging && state.step == Self.home ? 436 : Self.tall, alignment: .topLeading)
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(0..<Self.steps, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == state.step ? 0.95 : i < state.step ? 0.55 : 0.25)).frame(width: i == state.step ? 16 : 5, height: 5)
                            .padding(.leading, i == Self.setup ? 7 : 0)
                    }
                }
                .accessibilityElement().accessibilityLabel("Step \(state.step + 1) of \(Self.steps)")
                Text(state.step < Self.setup ? "What it does" : last ? "" : "Setting it up").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).padding(.leading, 8).contentTransition(.opacity)
                Spacer()
                if state.step < Self.setup { HoodButton(title: "Skip to setup", symbol: "forward.end.fill", label: true) { withAnimation(Motion.page) { state.step = Self.setup } } }
                else if !last { HoodButton(title: "Skip", symbol: "forward.end.fill", label: true) { Welcome.finish() } }
                if state.step > 0 { HoodButton(title: "Back", symbol: "chevron.left", label: true) { turn(-1) } }
                HoodButton(title: last ? "Start using Nook" : "Next", symbol: last ? "checkmark" : "chevron.right", filled: true, label: true) { last ? Welcome.finish() : turn(1) }
            }
        }
        .frame(width: Self.wide)
        .animation(Motion.page, value: state.step)
        .pageKeys("welcome", move: { by in turn(by) }, enter: { last ? Welcome.finish() : turn(1); return true })
    }

    private func turn(_ by: Int) { withAnimation(Motion.page) { arranging = false; state.step = min(Self.steps - 1, max(0, state.step + by)) } }

    private func step(_ title: String, _ detail: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).titled(26).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 16)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .transition(.blurFade)
    }
}

// MARK: - Opening

/// A screen with a pointer that goes to the camera: it opens, it shuts when the pointer leaves, and
/// a pull sets a timer. The words beside it say each as it happens.
private struct OpeningDemo: View {
    private enum Beat: Int, CaseIterable { case away, over, left, pulled }
    private static let says: [(String, String, String)] = [("cursorarrow.rays", "Point at it to open", "Move up to the camera from any app. Move away and it closes."),
                                                           ("pin.fill", "Pin it to keep it open", "The pin is at the top right. Esc closes Nook any time."),
                                                           ("arrow.down.to.line", "Pull down for a timer", "Press on the camera and drag down to a time.")]
    @State private var beat = Beat.away
    private var now: Int { beat == .pulled ? 2 : 0 }

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            screen.frame(width: 292, height: 232)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Self.says.enumerated()), id: \.offset) { i, line in
                    HStack(alignment: .top, spacing: 13) {
                        Glyph(line.0).font(.system(size: 17, weight: .medium)).frame(width: 24, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.1).font(.system(size: 14.5, weight: .semibold))
                            Text(line.2).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 11)
                    .background(.white.opacity(beat != .away && beat != .left && now == i ? 0.14 : 0), in: .rect(cornerRadius: 18, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .animation(Motion.page, value: now)
        .task {
            while !Task.isCancelled {
                for (next, wait) in [(Beat.over, 1.0), (.left, 2.4), (.pulled, 1.3), (.away, 2.6)] {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                    withAnimation(Motion.moves ? .spring(duration: 0.6, bounce: 0.12) : .easeOut(duration: 0.2)) { beat = next }
                }
            }
        }
    }

    private var screen: some View {
        let open = beat == .over, pulled = beat == .pulled
        return RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.1))
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.07)).frame(height: 17) }
            .overlay(alignment: .top) {
                // The camera, and what comes out of it.
                UnevenRoundedRectangle(bottomLeadingRadius: open ? 20 : 8, bottomTrailingRadius: open ? 20 : 8, style: .continuous).fill(.black)
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 7) { ForEach(0..<3, id: \.self) { i in RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.2)).frame(width: i == 1 ? 76 : 48, height: 52) } }.padding(.bottom, 12).opacity(open ? 1 : 0)
                    }
                    .frame(width: open ? 212 : 62, height: open ? 94 : 18)
            }
            .overlay(alignment: .top) {
                Capsule().fill(.orange).frame(width: 3, height: pulled ? 92 : 0).offset(y: 18).opacity(pulled ? 1 : 0)
            }
            .overlay(alignment: .top) {
                Text("25 min").font(.system(size: 17, weight: .semibold)).monospacedDigit().padding(.horizontal, 12).frame(height: 34).background(.black, in: .capsule).offset(y: 124).opacity(pulled ? 1 : 0)
            }
            .overlay(alignment: .top) {
                Image(systemName: "cursorarrow").font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
                    .offset(x: beat == .away || beat == .left ? 78 : 12, y: beat == .away || beat == .left ? 150 : pulled ? 102 : 10)
            }
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Typing

/// Types a few things by itself, with the answers Nook really gives on this Mac. Any key you press
/// takes over, because it is the same box.
private struct TypingDemo: View {
    let state: NotchController.State
    private static let lines = [("whatsapp", "A name opens an app, a website or one of Nook’s tools."), ("25m tea", "A time starts a timer. So do 1h30 and 3:30pm."),
                                ("call mum tomorrow 4pm", "Anything with a day or a time becomes a reminder."), ("20% of 85", "A sum gives you the answer, ready to paste.")]
    @State private var text = ""
    @State private var found: [Finding] = []
    @State private var meaning = lines[0].1

    var body: some View {
        let done = state.tried.contains("type")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                HStack(spacing: 2) {
                    Text(text).font(.system(size: 18, weight: .medium))
                    Capsule().fill(.white).frame(width: 2, height: 22)
                }
                Spacer()
            }
            .padding(.horizontal, 16).frame(height: 48).well(radius: 18, lit: true)
            ForEach(found) { f in
                HStack(spacing: 12) {
                    Group {
                        if let art = f.art { ArtIcon(image: art, size: 28) } else if let site = f.site { SiteMark(site: site, size: 19) } else { Glyph(f.symbol).font(.system(size: 16, weight: .medium)) }
                    }
                    .frame(width: 30)
                    Text(f.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                    Text(f.detail).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    Spacer(minLength: 0)
                    if f.id == found.first?.id { Text("Return").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).frame(height: 21).background(.white.opacity(0.16), in: .capsule) }
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(.white.opacity(f.id == found.first?.id ? 0.14 : 0), in: .rect(cornerRadius: 15, style: .continuous))
            }
            Spacer(minLength: 0)
            ZStack(alignment: .leading) { Text(meaning).font(.system(size: 15, weight: .semibold)).id(meaning).transition(.blurFade) }.animation(Motion.page, value: meaning)
            Label(done ? "You’ve got it" : "Your turn. Start typing now, and press Esc to come back here", systemImage: done ? "checkmark.circle.fill" : "keyboard")
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.82))
        }
        .accessibilityElement(children: .combine)
        .task {
            while !Task.isCancelled {
                for (line, says) in Self.lines {
                    meaning = says
                    for i in line.indices {
                        text = String(line[...i])
                        found = Array(Finding.find(text).filter { $0.kind != .web }.prefix(2))
                        try? await Task.sleep(for: .milliseconds(line[i] == " " ? 120 : 75))
                        if Task.isCancelled { return }
                    }
                    try? await Task.sleep(for: .seconds(2.6))
                    if Task.isCancelled { return }
                }
            }
        }
    }
}

// MARK: - Websites

/// Your shortcut, pressed: the window comes, and goes when it is pressed again. Click a site and the real thing opens.
private struct SitesDemo: View {
    @AppStorage(Pref.shortcutX) private var stored = ""
    private static let usual: [FeedSite] = [.instagram, .x, .pinterest, .youtube, .whatsapp, .reddit]
    /// The one the shortcut opens comes first, if it is one of these.
    private static let sites: [FeedSite] = { let first = FeedsTool.primary; return usual.contains(first) ? [first] + usual.filter { $0 != first } : usual }()
    @State private var at = 0
    @State private var shown = false
    @State private var held = false
    @State private var down = false

    var body: some View {
        let site = Self.sites[at], keys = Shortcut(stored: stored) ?? KeyRecorder(key: Pref.shortcutX).suggested!
        HStack(alignment: .top, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(88), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Array(Self.sites.enumerated()), id: \.element) { i, s in
                        Press {
                            let from = AppModel.shared.notch.anchor
                            AppModel.shared.notch.state.tried.insert("site")
                            (AppModel.shared.tool("float") as? FloatTool)?.showFeed(s, from: from)
                        } label: {
                            VStack(spacing: 8) {
                                SiteMark(site: s, size: 26)
                                Text(s.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                            }
                            .frame(width: 88, height: 88).well(radius: 22, lit: shown && at == i)
                        }
                        .buttonStyle(SoftPress(scale: 0.94))
                        .notchHover { over in held = over; if over { show(i) } }
                        .accessibilityLabel("Open \(s.name) in a small window")
                    }
                }
                HStack(spacing: 13) {
                    KeyCaps(shortcut: keys, down: down)
                    Text(shown ? "Press it again and it’s gone" : "Press it in any app").font(.system(size: 13.5, weight: .semibold)).contentTransition(.opacity)
                }
                .animation(Motion.page, value: shown)
            }
            .frame(width: 284, alignment: .leading)
            MiniSite(site: site)
                .frame(width: 288, height: 232)
                .scaleEffect(shown || !Motion.moves ? 1 : 0.5, anchor: .leading).opacity(shown ? 1 : 0)
                .id(site).transition(.blurFade)
                .accessibilityHidden(true)
        }
        .task {
            while !Task.isCancelled {
                for (next, wait) in [(true, 0.9), (false, 2.6)] {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                    guard !held else { continue }
                    if at != 0 { withAnimation(Motion.page) { at = 0 } }
                    down = true
                    try? await Task.sleep(for: .milliseconds(170))
                    down = false
                    withAnimation(Motion.spring(0.46, bounce: 0.2)) { shown = next }
                }
            }
        }
    }

    private func show(_ i: Int) {
        withAnimation(Motion.page) { at = i; shown = true }
    }
}

/// What each site looks like from across the room: its shapes, with nothing made up in them.
private struct MiniSite: View {
    let site: FeedSite
    private static let photos: [[Color]] = [[Color(red: 0.98, green: 0.65, blue: 0.4), Color(red: 0.83, green: 0.3, blue: 0.45)], [Color(red: 0.4, green: 0.7, blue: 0.85), Color(red: 0.16, green: 0.36, blue: 0.6)],
                                            [Color(red: 0.6, green: 0.78, blue: 0.5), Color(red: 0.2, green: 0.45, blue: 0.36)], [Color(red: 0.95, green: 0.83, blue: 0.6), Color(red: 0.76, green: 0.52, blue: 0.3)]]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SiteMark(site: site, size: 12)
                Text(site.name).font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Image(systemName: "pin.fill").font(.system(size: 9)).opacity(0.7)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.7)
            }
            .padding(.horizontal, 13).frame(height: 32)
            Color(white: 0.96).overlay(alignment: .top) { feed.padding(10) }.clipped()
        }
        .background(Color(white: 0.16))
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private var feed: some View {
        switch site {
        case .instagram:
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) { ForEach(0..<6, id: \.self) { i in dot(30, i).padding(2.5).overlay { Circle().strokeBorder(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .bottomLeading, endPoint: .topTrailing), lineWidth: 1.5) } } }
                HStack(spacing: 7) { dot(20, 1); bar(70) }
                photo(0).frame(height: 118)
            }
        case .pinterest:
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 8) { photo(1).frame(height: 74); photo(3).frame(height: 110) }
                VStack(spacing: 8) { photo(2).frame(height: 112); photo(0).frame(height: 72) }
                VStack(spacing: 8) { photo(3).frame(height: 56); photo(1).frame(height: 128) }
            }
        case .youtube:
            VStack(alignment: .leading, spacing: 8) {
                photo(1).frame(height: 124).overlay { Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(.white).frame(width: 46, height: 46).background(.black.opacity(0.5), in: .circle) }
                HStack(spacing: 8) { dot(24, 2); VStack(alignment: .leading, spacing: 5) { bar(150); bar(90) } }
            }
        case .whatsapp:
            VStack(spacing: 8) {
                bubble(120, mine: false); bubble(150, mine: true); bubble(90, mine: false); bubble(128, mine: true)
            }
        default:
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<3, id: \.self) { i in
                    HStack(alignment: .top, spacing: 9) {
                        dot(26, i)
                        VStack(alignment: .leading, spacing: 6) { bar(80, dark: true); bar(180); bar(i == 1 ? 110 : 150); if i == 0 { photo(2).frame(height: 54) } }
                    }
                }
            }
        }
    }
    private func dot(_ size: CGFloat, _ i: Int) -> some View { Circle().fill(LinearGradient(colors: Self.photos[i % 4], startPoint: .top, endPoint: .bottom)).frame(width: size, height: size) }
    private func photo(_ i: Int) -> some View { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinearGradient(colors: Self.photos[i], startPoint: .topLeading, endPoint: .bottomTrailing)) }
    private func bar(_ wide: CGFloat, dark: Bool = false) -> some View { Capsule().fill(.black.opacity(dark ? 0.55 : 0.16)).frame(width: wide, height: 7) }
    private func bubble(_ wide: CGFloat, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 5) { bar(wide - 24); bar(wide - 60) }.padding(11).background(mine ? Color(red: 0.84, green: 0.96, blue: 0.8) : .white, in: .rect(cornerRadius: 12, style: .continuous))
            if !mine { Spacer(minLength: 0) }
        }
    }
}

// MARK: - Book

/// A book opens, a page turns, it closes, and it opens again where it was. It waits on each so
/// there is time to see it.
private struct BookDemo: View {
    private static let size = CGSize(width: 150, height: 204)
    private static let text = ["Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do: once or twice she had peeped into the book her sister was reading, but it had no pictures in it.",
                               "“without pictures or conversations?” So she was considering in her own mind (as well as she could, for the hot day made her feel very sleepy and stupid), whether to make a daisy-chain,",
                               "when suddenly a White Rabbit with pink eyes ran close by her. There was nothing so very remarkable in that; nor did Alice think it so very much out of the way to hear the Rabbit say to itself, “Oh dear! Oh dear! I shall be late!”",
                               "but when the Rabbit actually took a watch out of its waistcoat-pocket, and looked at it, and then hurried on, Alice started to her feet, for she had never before seen a rabbit with a watch."]
    private enum Beat: Int { case shut, open, turned, shutAgain, back }
    @State private var beat = Beat.shut
    @State private var again = 0
    @State private var down = false
    @AppStorage(Pref.shortcutBook) private var stored = ""

    private var isOpen: Bool { [.open, .turned, .back].contains(beat) }
    private var turned: Bool { beat.rawValue >= Beat.turned.rawValue }
    private var words: String {
        switch beat {
        case .shut: "Open a book"
        case .open: "Page 12. Read for a while"
        case .turned: "Turn to page 14"
        case .shutAgain: "Close it and get on with your day"
        case .back: "Open it again: still page 14"
        }
    }

    var body: some View {
        HStack(spacing: 34) {
            ZStack {
                // Two pages side by side, hinged in the middle. The cover folds over the left one.
                page(turned ? 3 : 1, number: turned ? 15 : 13).scaleEffect(isOpen ? 1 : 0.985, anchor: .leading).offset(x: Self.size.width / 2)
                if isOpen { page(turned ? 2 : 0, number: turned ? 14 : 12).offset(x: -Self.size.width / 2).transition(.opacity) }
                leaf.offset(x: Self.size.width / 2)
                cover.offset(x: Self.size.width / 2)
            }
            .offset(x: isOpen ? 0 : -Self.size.width / 2)
            .frame(width: Self.size.width * 2 + 8, height: Self.size.height + 14)
            VStack(alignment: .leading, spacing: 14) {
                Text(words).font(.system(size: 19, weight: .semibold)).contentTransition(.opacity).fixedSize(horizontal: false, vertical: true).id(words).transition(.blurFade)
                HStack(spacing: 13) {
                    KeyCaps(shortcut: Shortcut(stored: stored) ?? KeyRecorder(key: Pref.shortcutBook).suggested!, down: down)
                    Text("Opens and closes it").font(.system(size: 13.5, weight: .semibold))
                }
                Text("Found a line you like? Select it and press ⌘K, and Nook keeps it for you.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                HoodButton(title: "Watch again", symbol: "arrow.counterclockwise", label: true) { again += 1 }.opacity(beat == .back ? 1 : 0).disabled(beat != .back)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(Motion.page, value: words)
        .accessibilityElement(children: .combine)
        .task(id: again) {
            beat = .shut
            for (next, wait) in [(Beat.open, 0.8), (.turned, 2.2), (.shutAgain, 2.2), (.back, 1.5)] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                // A page turns by itself; opening and closing is the shortcut.
                if next != .turned {
                    down = true
                    try? await Task.sleep(for: .milliseconds(170))
                    down = false
                }
                withAnimation(Motion.moves ? .spring(duration: 0.95, bounce: 0.06) : .easeOut(duration: 0.2)) { beat = next }
            }
        }
    }

    /// The page in the air while it turns. Flat on either side it looks like the ones beneath.
    @ViewBuilder private var leaf: some View {
        if isOpen, Motion.moves {
            page(1, number: 13).modifier(Turning(angle: turned ? -180 : 0) { page(2, number: 14) })
        }
    }
    private var cover: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(red: 0.16, green: 0.25, blue: 0.33))
            .overlay(alignment: .topLeading) { VStack(alignment: .leading, spacing: 4) { Text("Alice’s Adventures\nin Wonderland").font(.system(size: 15, weight: .semibold, design: .serif)); Text("Lewis Carroll").font(.system(size: 11, weight: .medium, design: .serif)).opacity(0.8) }.padding(16) }
            .foregroundStyle(Color(red: 0.95, green: 0.9, blue: 0.78))
            .frame(width: Self.size.width, height: Self.size.height)
            .modifier(Turning(angle: isOpen ? -180 : 0) { Color.clear })
            .opacity(isOpen && !Motion.moves ? 0 : 1)
    }
    private func page(_ i: Int, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.text[i]).font(.system(size: 10.5, design: .serif)).lineSpacing(2.6)
            Spacer(minLength: 0)
            Text("\(number)").font(.system(size: 9, weight: .medium, design: .serif)).opacity(0.55).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color(white: 0.14))
        .padding(.horizontal, 14).padding(.top, 15).padding(.bottom, 9)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(red: 0.97, green: 0.95, blue: 0.91), in: .rect(cornerRadius: 5, style: .continuous))
    }
}

/// Turns about its left edge, showing something else once it is past upright.
private struct Turning<Back: View>: ViewModifier, Animatable {
    var angle: Double
    @ViewBuilder var back: () -> Back
    nonisolated var animatableData: Double { get { angle } set { angle = newValue } }
    func body(content: Content) -> some View {
        let over = angle < -90
        ZStack {
            content.opacity(over ? 0 : 1)
            back().scaleEffect(x: -1).opacity(over ? 1 : 0)
        }
        .overlay(Color.black.opacity(0.22 * sin(abs(angle) * .pi / 180)).allowsHitTesting(false).clipShape(.rect(cornerRadius: 5)))
        .rotation3DEffect(.degrees(angle), axis: (0, 1, 0), anchor: .leading, perspective: 0.35)
    }
}

// MARK: - Light

/// What Nook and the whole Mac are using, read once a second while this is on screen.
struct Footprint: Equatable {
    /// Shares of everything this Mac's processor can do, 0 to 1.
    var nook = 0.0, mac = 0.0
    var memory = 0.0
    static let room = Double(ProcessInfo.processInfo.physicalMemory)

    struct Reading { var mine = 0.0, at = 0.0, busy = 0.0, all = 0.0 }
    #if PORT
    private static var held = 0.0
    static func read() -> Reading {
        let v = Windows.values("self.usage")
        held = v.number("memory") ?? 0
        return Reading(mine: v.number("cpu") ?? 0, at: ProcessInfo.processInfo.systemUptime, busy: v.number("busy") ?? 0, all: v.number("all") ?? 0)
    }
    #else
    static func read() -> Reading {
        var r = Reading(), u = rusage(), load = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        if getrusage(RUSAGE_SELF, &u) == 0 { r.mine = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        r.at = ProcessInfo.processInfo.systemUptime
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        if ok == KERN_SUCCESS {
            let t = load.cpu_ticks, idle = Double(t.2)
            r.busy = Double(t.0) + Double(t.1) + Double(t.3)
            r.all = r.busy + idle
        }
        return r
    }
    #endif
    static func between(_ a: Reading, _ b: Reading) -> Footprint {
        var f = Footprint()
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        f.nook = b.at > a.at ? max(0, (b.mine - a.mine) / (b.at - a.at) / cores) : 0
        f.mac = b.all > a.all ? max(f.nook, (b.busy - a.busy) / (b.all - a.all)) : 0
        #if PORT
        f.memory = held
        #else
        var ri = rusage_info_v4()
        if withUnsafeMutablePointer(to: &ri, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }) == 0 { f.memory = Double(ri.ri_phys_footprint) }
        #endif
        return f
    }
}

private struct LightDemo: View {
    @State private var now = Footprint()
    @State private var read = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                tile("Processor", read ? percent(now.nook) : "…", "Everything on this Mac is using \(percent(now.mac))", now.nook, beside: now.mac)
                tile("Memory", read ? "\(Int((now.memory / 1_048_576).rounded())) MB" : "…", "Of the \(Int((Footprint.room / 1_073_741_824).rounded())) GB in this Mac", now.memory / Footprint.room)
            }
            VStack(spacing: 0) {
                line("moon.zzz.fill", "Closed, it’s all but asleep.", "On a MacBook Air that was a second of work in two hours.")
                line("battery.100percent", "It spares your battery.", "It works while you use it, and checks less when you’re away.")
                line("gearshape.fill", "See it any time.", "Settings, Energy has these figures and what is waiting.")
            }
            .padding(.vertical, 5).well(radius: 20)
        }
        .task {
            var last = Footprint.read()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                let next = Footprint.read()
                withAnimation(Motion.moves ? .spring(duration: 0.6, bounce: 0) : nil) { now = .between(last, next); read = true }
                last = next
            }
        }
    }

    private func percent(_ v: Double) -> String { v < 0.0995 ? String(format: "%.1f%%", v * 100) : "\(Int((v * 100).rounded()))%" }

    private func tile(_ name: String, _ value: String, _ note: String, _ share: Double, beside: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(value).lettered(34).monospacedDigit().contentTransition(.numericText())
            Spacer(minLength: 0)
            GeometryReader { room in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    if let beside { Capsule().fill(.white.opacity(0.3)).frame(width: max(6, room.size.width * min(1, beside))) }
                    Capsule().fill(.white).frame(width: max(6, room.size.width * min(1, share)))
                }
            }
            .frame(height: 6)
            Text(note).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).monospacedDigit().contentTransition(.numericText())
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).frame(height: 132).well(radius: 20)
        .accessibilityElement(children: .combine)
    }
    private func line(_ symbol: String, _ lead: String, _ rest: String) -> some View {
        HStack(spacing: 12) {
            Glyph(symbol).font(.system(size: 14, weight: .medium)).frame(width: 22)
            Text("\(Text(lead).fontWeight(.semibold)) \(Text(rest).foregroundStyle(.white.opacity(0.82)))").font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15).frame(height: 37).accessibilityElement(children: .combine)
    }
}

// MARK: - Choosing

/// What people want it for, not the names of tools.
private struct Uses: View {
    private static let all: [(title: String, detail: String, symbol: String, tools: [String])] = [
        ("Timers and focus", "Tea, study, the oven", "timer", ["timer"]),
        ("To-dos and notes", "With reminders", "checklist", ["plan"]),
        ("Everything I copy", "To paste again later", "doc.on.clipboard", ["clipboard"]),
        ("Reading", "PDFs, on the same page", "book.closed.fill", ["book"]),
        ("Music", "Play, skip and volume", "music.note", ["media"]),
        ("Websites", "In small windows", "macwindow.on.rectangle", ["feeds"]),
        ("Messages and mail", "Write and see what’s new", "envelope.fill", ["inbox"]),
        ("Files on the move", "Hold them, then AirDrop", "tray.full.fill", ["tray"]),
    ]
    var body: some View {
        let _ = AppModel.shared.notch.state.arranged, shown = Strip.shown
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(Self.all, id: \.title) { use in
                let on = use.tools.allSatisfy(shown.contains)
                Press {
                    Haptic.tick(major: false)
                    withAnimation(Motion.layout) { for id in use.tools { if on { Strip.drop(id) } else { Strip.set(id, true); Strip.add(id) } } }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Glyph(use.symbol).font(.system(size: 19, weight: .medium)); Spacer(); Glyph(on ? "checkmark.circle.fill" : "circle").font(.system(size: 17, weight: .medium)).opacity(on ? 1 : 0.35) }
                        Spacer(minLength: 0)
                        Text(use.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                        Text(use.detail).font(.system(size: 11, weight: .medium)).opacity(0.75).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(on ? .black : .white)
                    .padding(13).frame(height: 102)
                    .background(.white.opacity(on ? 0.92 : 0.10), in: .rect(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(SoftPress(scale: 0.95))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}
