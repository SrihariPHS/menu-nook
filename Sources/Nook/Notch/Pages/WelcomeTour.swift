import NookCore
import SwiftUI

// The welcome's tour of each tool: every step shows the thing happening, says what you are seeing in plain words,
// and can be watched again. Drawn from shapes and text only (no pictures to load), and each moves only while its
// step is on screen.

/// Plays a demo's beats in turn while it is on screen. `again` starts it over.
private struct Beats<Beat: Hashable>: ViewModifier {
    let beats: [(Beat, Double)]
    let first: Beat
    @Binding var beat: Beat
    let again: Int

    func body(content: Content) -> some View {
        content.task(id: again) {
            beat = first
            for (next, wait) in beats {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                withAnimation(Motion.moves ? .spring(duration: 0.7, bounce: 0.12) : .easeOut(duration: 0.2)) { beat = next }
            }
        }
    }
}

/// What the demo is doing now, big, with the other steps listed under it, and a way to watch it again.
private struct Telling: View {
    let lines: [String]
    let at: Int
    let done: Bool
    let again: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Glyph(i < at ? "checkmark.circle.fill" : i == at ? "circle.inset.filled" : "circle")
                        .font(.system(size: 12, weight: .semibold)).opacity(i <= at ? 1 : 0.4)
                    Text(line).font(.system(size: i == at ? 15 : 13, weight: i == at ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(i == at ? 1 : i < at ? 0.78 : 0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HoodButton(title: "Watch again", symbol: "arrow.counterclockwise", label: true, action: again)
                .opacity(done ? 1 : 0).disabled(!done).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.page, value: at)
    }
}

/// The top of a screen with the camera in it, and whatever is showing beside it.
private struct MiniTop<Wings: View>: View {
    var open = false
    @ViewBuilder let wings: () -> Wings

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.07))
            UnevenRoundedRectangle(bottomLeadingRadius: open ? 18 : 10, bottomTrailingRadius: open ? 18 : 10).fill(.black)
                .frame(width: open ? 230 : 96, height: open ? 120 : 24)
            wings().frame(height: 24)
        }
        .frame(width: 270, height: 200)
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Getting around

struct AroundDemo: View {
    private enum Beat: Int { case pages, right, left, gear, pin }
    @State private var beat = Beat.pages
    @State private var again = 0
    private static let pages = ["house.fill", "timer", "checklist", "doc.on.clipboard", "book.closed.fill"]
    private var at: Int { beat == .right ? 2 : 1 }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 14) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black).frame(width: 250, height: 120)
                    HStack(spacing: 10) {
                        Glyph("gearshape.fill").scaleEffect(beat == .gear ? 1.35 : 1).opacity(beat == .gear ? 1 : 0.55)
                        Glyph(beat == .pin ? "pin.fill" : "pin").scaleEffect(beat == .pin ? 1.35 : 1).opacity(beat == .pin ? 1 : 0.55)
                    }
                    .font(.system(size: 12, weight: .semibold)).padding(12)
                    Text(["Timer", "Timer", "Plan", "Timer", "Timer"][beat.rawValue]).font(.system(size: 17, weight: .semibold)).contentTransition(.opacity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).frame(width: 250, height: 120)
                }
                HStack(spacing: 6) {
                    ForEach(Array(Self.pages.enumerated()), id: \.offset) { i, symbol in
                        Glyph(symbol).font(.system(size: 13, weight: .medium)).frame(width: 34, height: 30)
                            .background(.white.opacity(i == at ? 0.22 : 0.06), in: .capsule)
                    }
                }
                HStack(spacing: 8) {
                    key("←", down: beat == .left)
                    key("→", down: beat == .right)
                }
            }
            .frame(width: 270)
            Telling(lines: ["The row under Nook is its pages", "← and → move between them", "The gear has the settings for the page you’re on", "The pin keeps Nook open while you use other apps"],
                    at: [0, 1, 1, 2, 3][beat.rawValue], done: beat == .pin) { again += 1 }
        }
        .modifier(Beats(beats: [(.right, 1.6), (.left, 1.3), (.gear, 1.6), (.pin, 2.2)], first: .pages, beat: $beat, again: again))
    }

    private func key(_ k: String, down: Bool) -> some View {
        Text(k).font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 30)
            .background(.white.opacity(down ? 0.4 : 0.12), in: .rect(cornerRadius: 8, style: .continuous))
            .scaleEffect(down ? 0.92 : 1)
    }
}

// MARK: - Timers

struct TimerDemo: View {
    private enum Beat: Int { case typing, running, every, study }
    @State private var beat = Beat.typing
    @State private var typed = ""
    @State private var left = 1500
    @State private var again = 0

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 12) {
                MiniTop {
                    if beat != .typing {
                        HStack(spacing: 0) {
                            Circle().trim(from: 0, to: Double(left) / 1500).stroke(.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 13, height: 13)
                            Spacer().frame(width: 104)
                            Text(String(format: "%d:%02d", left / 60, left % 60)).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.orange).contentTransition(.numericText(countsDown: true))
                        }
                        .transition(.opacity)
                    }
                }
                .frame(height: 88, alignment: .top).clipShape(.rect(cornerRadius: 16, style: .continuous))
                Group {
                    switch beat {
                    case .typing, .running:
                        HStack(spacing: 8) { Glyph("magnifyingglass").opacity(0.6); Text(typed.isEmpty ? " " : typed).monospacedDigit(); Spacer() }
                            .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).frame(width: 250, height: 36).background(.white.opacity(0.1), in: .capsule)
                    case .every:
                        row("Every 45 min", "Stretch", symbol: "repeat")
                    case .study:
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Chemistry · 25 min, 5 min break, 4 rounds").font(.system(size: 12, weight: .semibold))
                            HStack(spacing: 4) {
                                ForEach(0..<7, id: \.self) { i in
                                    Capsule().fill(i % 2 == 0 ? Color.orange.opacity(i == 0 ? 1 : 0.45) : .white.opacity(0.25)).frame(width: i % 2 == 0 ? 44 : 12, height: 8)
                                }
                            }
                        }
                        .padding(12).frame(width: 250, alignment: .leading).background(.white.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
                    }
                }
                .transition(.blurFade)
            }
            .frame(width: 270)
            Telling(lines: ["Type a time and a name: “25m tea”", "It counts down beside the camera, and rings when it’s done", "Choose Every on the Timer page for one that repeats", "Choose Study for focus and breaks in rounds"],
                    at: beat.rawValue == 0 && typed.count == 7 ? 0 : beat.rawValue, done: beat == .study) { again += 1 }
        }
        .task(id: again) {
            (beat, typed, left) = (.typing, "", 1500)
            for ch in "25m tea" {
                try? await Task.sleep(for: .milliseconds(140)); if Task.isCancelled { return }
                typed.append(ch)
            }
            try? await Task.sleep(for: .seconds(0.7)); if Task.isCancelled { return }
            withAnimation(Motion.page) { beat = .running; typed = "" }
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }
                withAnimation(Motion.tick) { left -= 1 }
            }
            withAnimation(Motion.page) { beat = .every }
            try? await Task.sleep(for: .seconds(2.2)); if Task.isCancelled { return }
            withAnimation(Motion.page) { beat = .study }
        }
    }

    private func row(_ title: String, _ name: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Glyph(symbol).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) { Text(name).font(.system(size: 13, weight: .semibold)); Text(title).font(.system(size: 11.5, weight: .medium)).opacity(0.75) }
            Spacer()
        }
        .padding(12).frame(width: 250).background(.white.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - To-dos

struct TodoDemo: View {
    private enum Beat: Int { case typing, added, done, gone, back }
    @State private var beat = Beat.typing
    @State private var typed = ""
    @State private var again = 0
    private static let words = "call mum tomorrow 4pm"

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { Glyph("plus").opacity(0.6); Text(typed.isEmpty ? "Add a to-do" : typed).opacity(typed.isEmpty ? 0.5 : 1); Spacer() }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 36).background(.white.opacity(0.1), in: .capsule)
                VStack(spacing: 2) {
                    if beat != .typing && beat != .gone {
                        todo("Call mum", when: "tomorrow 4:00 pm", done: beat == .done).transition(.blurFade)
                    }
                    todo("Return library books", when: "Fri", done: false)
                    todo("Buy milk", when: nil, done: false)
                }
                .padding(6).background(.white.opacity(0.05), in: .rect(cornerRadius: 16, style: .continuous))
                if beat == .gone {
                    HStack(spacing: 8) { Text("Deleted").font(.system(size: 12.5, weight: .semibold)); Text("Undo  ⌘Z").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).frame(height: 24).background(.white.opacity(0.18), in: .capsule) }
                        .padding(.horizontal, 12).frame(height: 34).background(.white.opacity(0.1), in: .capsule).transition(.blurFade)
                }
            }
            .frame(width: 270)
            Telling(lines: ["Type a to-do. Words like “tomorrow 4pm” become a reminder", "Tick it off when it’s done", "Took something away by mistake?", "Undo or ⌘Z brings it back. Clips, timers and books too"],
                    at: [0, 0, 1, 2, 3][beat.rawValue], done: beat == .back) { again += 1 }
        }
        .task(id: again) {
            (beat, typed) = (.typing, "")
            for ch in Self.words {
                try? await Task.sleep(for: .milliseconds(70)); if Task.isCancelled { return }
                typed.append(ch)
            }
            for (next, wait) in [(Beat.added, 0.6), (.done, 1.8), (.gone, 1.4), (.back, 1.8)] {
                try? await Task.sleep(for: .seconds(wait)); if Task.isCancelled { return }
                withAnimation(Motion.page) { beat = next; if next == .added { typed = "" } }
            }
        }
    }

    private func todo(_ title: String, when: String?, done: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().strokeBorder(.white.opacity(done ? 0 : 0.5), lineWidth: 1.5)
                Circle().fill(.green).scaleEffect(done ? 1 : 0.4).opacity(done ? 1 : 0)
                Glyph("checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black).opacity(done ? 1 : 0)
            }
            .frame(width: 18, height: 18)
            Text(title).font(.system(size: 13, weight: .semibold)).strikethrough(done).opacity(done ? 0.55 : 1)
            Spacer()
            if let when { Label(when, systemImage: "bell.fill").labelStyle(TightLabel()).font(.system(size: 11, weight: .semibold)).opacity(0.75) }
        }
        .padding(.horizontal, 10).frame(height: 34)
    }
}

// MARK: - Remembering

struct RememberDemo: View {
    @State private var at = -1
    @State private var again = 0
    private static let days = Plan.rememberDays
    private static let names = ["Tomorrow", "3 days", "7 days", "14 days", "30 days"]

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Glyph("brain.head.profile").font(.system(size: 13, weight: .semibold))
                        Text("Glib").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text(at >= 0 && at < Self.days.count ? "Revised" : at >= Self.days.count ? "Learned" : "Help me remember")
                            .font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 10).frame(height: 24)
                            .background(.white.opacity(at >= 0 ? 0.22 : 0.12), in: .capsule).contentTransition(.opacity)
                    }
                    Text("Fluent and easy, but shallow: “a glib answer”").font(.system(size: 12, weight: .medium)).opacity(0.78)
                }
                .padding(14).background(.white.opacity(0.08), in: .rect(cornerRadius: 16, style: .continuous))
                HStack(spacing: 0) {
                    ForEach(Array(Self.names.enumerated()), id: \.offset) { i, name in
                        VStack(spacing: 6) {
                            Circle().fill(.white.opacity(i < at ? 0.9 : i == at ? 1 : 0.18)).frame(width: i == at ? 14 : 10, height: i == at ? 14 : 10)
                                .overlay { if i < at { Glyph("checkmark").font(.system(size: 6, weight: .heavy)).foregroundStyle(.black) } }
                            Text(name).font(.system(size: 10.5, weight: i == at ? .semibold : .medium)).opacity(i <= at ? 1 : 0.55).lineLimit(1).fixedSize()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(width: 270)
            Telling(lines: ["Write a note, open it, press Help me remember", "It comes back tomorrow, beside the camera and in Plan", "Read it and press Revised", "Then again after 3, 7, 14 and 30 days, until you know it"],
                    at: at < 0 ? 0 : at == 0 ? 1 : at == 1 ? 2 : 3, done: at >= Self.days.count) { again += 1 }
        }
        .task(id: again) {
            at = -1
            for step in 0...Self.days.count {
                try? await Task.sleep(for: .seconds(step == 0 ? 1.4 : step == 1 ? 1.8 : 1.1)); if Task.isCancelled { return }
                Haptic.tick(major: false)
                withAnimation(Motion.pop) { at = step }
            }
        }
    }
}

// MARK: - Clipboard

struct ClipsDemo: View {
    private enum Beat: Int { case copying, search, copied }
    @State private var beat = Beat.copying
    @State private var shown = 0
    @State private var typed = ""
    @State private var again = 0
    private static let clips: [(String, String)] = [("Invoice 2041, total $318", "doc.text"), ("Meet at 4 in room 2", "text.alignleft"),
                                                    ("example.com/menu", "link"), ("#3A7BD5", "paintpalette")]

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { Glyph("magnifyingglass").opacity(0.6); Text(typed.isEmpty ? "Search what you copied" : typed).opacity(typed.isEmpty ? 0.5 : 1); Spacer() }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34).background(.white.opacity(0.1), in: .capsule)
                VStack(spacing: 2) {
                    ForEach(Array(Self.clips.suffix(shown).reversed().enumerated()), id: \.element.0) { _, clip in
                        if typed.isEmpty || clip.0.lowercased().contains(typed) {
                            HStack(spacing: 10) {
                                Glyph(clip.1).font(.system(size: 12, weight: .semibold)).frame(width: 16).opacity(0.75)
                                if clip.0.hasPrefix("#") { Circle().fill(Color(red: 0.23, green: 0.48, blue: 0.84)).frame(width: 12, height: 12) }
                                Text(clip.0).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                Spacer()
                                if beat == .copied { Glyph("checkmark").font(.system(size: 11, weight: .bold)).transition(.blurFade) }
                            }
                            .padding(.horizontal, 10).frame(height: 32)
                            .background(.white.opacity(beat == .copied ? 0.16 : 0), in: .rect(cornerRadius: 10, style: .continuous))
                            .transition(.blurFade)
                        }
                    }
                }
                .padding(6).frame(maxWidth: .infinity).frame(height: 150, alignment: .top).background(.white.opacity(0.05), in: .rect(cornerRadius: 16, style: .continuous))
            }
            .frame(width: 270)
            Telling(lines: ["Everything you copy is kept, newest first", "Type a few letters to find something from days ago", "Press it to copy it again, ready to paste"],
                    at: beat.rawValue, done: beat == .copied) { again += 1 }
        }
        .task(id: again) {
            (beat, shown, typed) = (.copying, 0, "")
            for _ in Self.clips {
                try? await Task.sleep(for: .seconds(0.7)); if Task.isCancelled { return }
                withAnimation(Motion.page) { shown += 1 }
            }
            try? await Task.sleep(for: .seconds(0.9)); if Task.isCancelled { return }
            withAnimation(Motion.page) { beat = .search }
            for ch in "inv" {
                try? await Task.sleep(for: .milliseconds(220)); if Task.isCancelled { return }
                withAnimation(Motion.page) { typed.append(ch) }
            }
            try? await Task.sleep(for: .seconds(1.2)); if Task.isCancelled { return }
            withAnimation(Motion.pop) { beat = .copied }
        }
    }
}

// MARK: - Beside the camera

struct BesideDemo: View {
    @State private var at = 0
    @State private var open = false
    @State private var again = 0
    private static let things: [(String, String, String, Color)] = [("timer", "12:04", "A timer", .orange), ("music.note", "Now playing", "Music", .white),
                                                                   ("calendar", "Standup 5m", "Your next meeting", .white), ("tray.full.fill", "3 files", "Files you’re holding", .white)]

    var body: some View {
        let thing = Self.things[at]
        HStack(alignment: .top, spacing: 28) {
            MiniTop(open: open) {
                HStack(spacing: 0) {
                    Glyph(thing.0).font(.system(size: 11, weight: .semibold)).foregroundStyle(thing.3).frame(width: 60, alignment: .trailing)
                    Spacer().frame(width: 104)
                    Text(thing.1).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(thing.3).lineLimit(1).fixedSize().frame(width: 60, alignment: .leading)
                }
                .id(at).transition(.blurFade).opacity(open ? 0 : 1)
            }
            Telling(lines: ["While Nook is closed, what’s going on shows beside the camera", "A timer, music, your next meeting, files you’re holding…", "Point at it and that opens", "Choose what shows there in Settings"],
                    at: open ? 2 : at == 0 ? 0 : at < 3 ? 1 : 1, done: open) { again += 1 }
        }
        .task(id: again) {
            (at, open) = (0, false)
            for i in 1..<Self.things.count {
                try? await Task.sleep(for: .seconds(1.5)); if Task.isCancelled { return }
                withAnimation(Motion.page) { at = i }
            }
            try? await Task.sleep(for: .seconds(1.5)); if Task.isCancelled { return }
            withAnimation(Motion.pop) { open = true }
        }
    }
}

// MARK: - Dropping

struct DropDemo: View {
    private enum Beat: Int { case carry, held, out, pdf }
    @State private var beat = Beat.carry
    @State private var again = 0

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            ZStack(alignment: .top) {
                MiniTop(open: beat == .held || beat == .pdf) { EmptyView() }
                if beat == .held || beat == .out {
                    HStack(spacing: 8) { ForEach(["photo", "doc.text", "doc.richtext"], id: \.self) { tile($0) } }
                        .padding(.top, 34).transition(.blurFade)
                }
                if beat == .pdf {
                    VStack(spacing: 6) { Glyph("book.closed.fill").font(.system(size: 22, weight: .medium)); Text("Added to Book").font(.system(size: 12, weight: .semibold)) }
                        .padding(.top, 40).transition(.blurFade)
                }
                tile(beat == .pdf ? "doc.richtext" : "doc.on.doc")
                    .offset(x: beat == .carry ? -80 : beat == .out ? 90 : 0, y: beat == .carry ? 140 : beat == .out ? 150 : 8)
                    .opacity(beat == .held ? 0 : 1)
                    .opacity(beat == .pdf ? 0 : 1)
            }
            .frame(width: 270, height: 200)
            Telling(lines: ["Drag files onto the camera", "Nook holds them while you find where they go", "Drag them out there, or AirDrop them", "A PDF goes to Book. A video plays in a small window"],
                    at: beat.rawValue, done: beat == .pdf) { again += 1 }
        }
        .modifier(Beats(beats: [(.held, 1.6), (.out, 2), (.pdf, 2)], first: .carry, beat: $beat, again: again))
    }

    private func tile(_ symbol: String) -> some View {
        Glyph(symbol).font(.system(size: 17, weight: .medium)).frame(width: 46, height: 46).background(.white.opacity(0.16), in: .rect(cornerRadius: 11, style: .continuous))
    }
}

// MARK: - Everything else

struct MoreTools: View {
    private static let every: [(id: String, title: String, detail: String)] = [
        ("media", "Music", "Play, skip and volume"), ("inbox", "Messages and mail", "Write, see what’s unread"),
        ("awake", "Stay awake", "Keep the Mac on for a while"), ("stats", "This Mac", "CPU, memory, battery, heat"),
        ("mirror", "Mirror", "Check yourself before a call"), ("clean", "Clean", "Lock the keys to wipe them"),
        ("menubar", "Menu bar icons", "Hide the ones you don’t use"),
    ]
    private static var all: [(id: String, title: String, detail: String)] { every.filter { Strip.all.contains($0.id) } }

    var body: some View {
        let _ = AppModel.shared.notch.state.arranged
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Self.all, id: \.id) { tool in
                let on = Strip.isOn(tool.id)
                Press {
                    Haptic.tick(major: false)
                    withAnimation(Motion.layout) { Strip.set(tool.id, !on) }
                } label: {
                    HStack(spacing: 10) {
                        Glyph(ToolCard.symbol(tool.id)).font(.system(size: 16, weight: .medium)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                            Text(tool.detail).font(.system(size: 10.5, weight: .medium)).opacity(0.75).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Glyph(on ? "checkmark.circle.fill" : "circle").font(.system(size: 14, weight: .medium)).opacity(on ? 1 : 0.35)
                    }
                    .foregroundStyle(on ? .black : .white)
                    .padding(.horizontal, 11).frame(height: 62)
                    .background(.white.opacity(on ? 0.92 : 0.10), in: .rect(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(SoftPress(scale: 0.95))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}
