import NookCore
import SwiftUI

/// The tools, engraved in one clear tray. Start typing and the tray becomes a
/// line that understands what you mean.
struct Dock: View {
    let state: NotchController.State

    private var typing: Bool { state.line != nil }

    var body: some View {
        ZStack {
            if typing {
                CommandLine(state: state).id(state.lineTurn).frame(width: 520).transition(.blurFade)
            } else {
                HStack(spacing: 3) {
                    let _ = state.arranged, places = NotchController.places
                    ForEach(Array(places.enumerated()), id: \.element.id) { i, place in
                        if i > 0, places[i - 1].group != place.group { divider }
                        DockTile(state: state, place: place, number: i + 1, side: Strip.side)
                            .transition(.blurFade)
                    }
                }
                .padding(.horizontal, 8)
                .transition(.blurFade)
            }
        }
        .frame(height: NotchController.dockHeight)
        .fixedSize()
        .background { DockGlass() }
        .animation(Motion.page, value: typing)
        .animation(Motion.layout, value: state.arranged)
    }

    private var divider: some View {
        Capsule().fill(.white.opacity(0.16)).frame(width: 1, height: 18).padding(.horizontal, 4).accessibilityHidden(true)
    }
}

private struct DockGlass: View {
    @AppStorage(Pref.notchGlass) private var clearness = 0.7
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let solid = opaque || contrast == .increased
        ZStack {
            if !solid { Color.clear.glassEffect(.clear, in: shape) }
            shape.fill(.black.opacity(solid ? 1 : HoodSurface.foot(clearness)))
            if contrast == .increased { shape.strokeBorder(.white.opacity(0.78), lineWidth: 1) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DockTile: View {
    let state: NotchController.State
    let place: NotchController.Place
    let number: Int
    let side: CGFloat
    @State private var over = false
    @State private var pressed = false

    var body: some View {
        let here = state.page == place.id
        let tool = AppModel.shared.tool(place.id)
        let shape = RoundedRectangle(cornerRadius: side * 0.30, style: .continuous)
        ZStack {
            shape.fill(.white.opacity(here ? 0.22 : over ? 0.14 : 0))
            Image(systemName: place.symbol).font(.system(size: side * 0.46, weight: .medium)).contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
            .foregroundStyle(.white.opacity(here || over ? 1 : 0.82))
        }
        .frame(width: side - 4, height: side - 4)
        .overlay(alignment: .topTrailing) {
            // Something is running or waiting there. Home and the tooltip say what.
            if place.id != "book", tool?.badge != nil {
                Circle().fill(.white).frame(width: 5, height: 5).offset(x: -3, y: 3).transition(.blurFade)
            }
        }
        // Grows where it is, so the target never slides out from under the pointer.
        .scaleEffect(Motion.moves ? (pressed ? 0.86 : over ? 1.13 : 1) : 1)
        .frame(width: side, height: side)
        .overlay(alignment: .bottom) {
            if over, !pressed {
                HStack(spacing: 5) {
                    Text(place.name)
                    if let badge = tool?.badge { Text(badge).monospacedDigit().foregroundStyle(.white.opacity(0.78)) }
                    if number < 10 { Text("⌘\(number)").foregroundStyle(.white.opacity(0.55)) }
                }
                .font(.system(size: 11, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 9).frame(height: 22)
                .background(.black.opacity(0.82), in: .capsule)
                .offset(y: side + 3)
                .transition(.blurFade)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            TileCatcher(id: place.id, onPress: { pressed = $0 }, onClick: { _ in AppModel.shared.notch.activate(place.id) },
                        menu: { ToolMenus.strip(place.id) }, drag: { rect in
                            if place.id == "timer", let timer = tool as? TimerTool { return AppModel.shared.notch.startTimerDrag(timer, from: rect) }
                            return tool?.makeDrag(from: rect)
                        }, acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                        dragEnded: { if place.id == "timer" { AppModel.shared.notch.endTimerDrag() } })
        }
        .notchHover { over = $0; AppModel.shared.notch.pointed(at: $0 ? place.id : nil) }
        .animation(pressed ? .spring(duration: 0.1, bounce: 0) : Motion.rebound, value: pressed)
        .animation(Motion.hover, value: over)
        .animation(Motion.page, value: here)
        .accessibilityElement()
        .accessibilityLabel(place.name)
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { AppModel.shared.notch.activate(place.id) }
        .zIndex(over ? 1 : 0)
    }
}

private struct CommandLine: View {
    let state: NotchController.State
    @FocusState private var focused: Bool

    private var text: String { state.line ?? "" }
    private var command: QuickCommand? { QuickCommand.parse(text, tools: NotchController.lineNames, people: Chats.shared.people, now: .now) }

    var body: some View {
        let meaning = state.lineFailed.map { (symbol: "exclamationmark.triangle.fill", text: $0) } ?? meaning
        HStack(spacing: 10) {
            Image(systemName: meaning?.symbol ?? "sparkle.magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                .frame(width: 22)
            TextField("25m tea, a link, a to-do, or a tool’s name", text: Binding(get: { text }, set: { new in
                // A field that has just been put away still reports its text once more.
                guard state.line != nil else { return }
                state.line = new
                state.lineFailed = nil
            }))
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .focused($focused)
                .accessibilityLabel("Type a timer, link, to-do or tool name")
            if let meaning {
                Text(meaning.text)
                    .font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(.white.opacity(0.14), in: .capsule)
                    .fixedSize()
                    .contentTransition(.opacity)
                Image(systemName: "return").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 15)
        .animation(Motion.hover, value: meaning?.text)
        .onAppear { focused = true }
        // Taking focus selects what's there; the first letter must survive the second.
        .onChange(of: focused) { _, on in
            guard on else { return }
            caretToEnd()
            DispatchQueue.main.async { caretToEnd() }
        }
    }

    private func caretToEnd() { NotchController.caretToEnd(of: text) }

    private var meaning: (symbol: String, text: String)? {
        switch command {
        case nil: nil
        case .timer(let input, let name):
            ("timer", {
                let what = switch input { case .duration(let s): Fmt.short(s); default: "until " + input.endDate(after: .now).formatted(date: .omitted, time: .shortened) }
                return name.isEmpty ? "Timer, \(what)" : "\(name), \(what)"
            }())
        case .link(let url): ("pip.enter", "Open \(url.host() ?? "link")")
        case .tool(let id) where NotchController.siteNamed(id) != nil: ("globe", "Open \(NotchController.siteNamed(id)!.name)")
        case .tool(NotchController.messages): ("message.fill", "Open Messages")
        case .tool("today"): ("sun.horizon.fill", "Open Today")
        case .about(let when): ("bell.fill", PlanInput.parse("x " + when, now: .now).remindAt.map { "Remind me " + PlanTool.when($0) } ?? "Choose when")
        case .study(let words): ("graduationcap.fill", { let s = StudyPlan.parse(words); return "Study, \(s.plan.rounds) × \(Fmt.short(s.plan.focus))" }())
        case .message(let id, _): ("paperplane.fill", "Write to \(Chats.shared.person(id)?.name ?? "them")")
        case .tool(let id): NotchController.place(id).map { ($0.symbol, "Open \($0.name)") }
        case .note: ("note.text", "Save as a note")
        case .remember: ("textformat.abc", "Remember it for me")
        case .todo(_, let at): ("checklist", at.map { "To-do, " + PlanTool.when($0) } ?? "Add to-do")
        }
    }
}

extension NotchController {
    /// Only undoes what focusing selected: all of it. A caret you have put somewhere stays there.
    static func caretToEnd(of text: String) {
        let all = NSRange(location: 0, length: text.utf16.count)
        guard all.length > 0 else { return }
        for editor in NSApp.windows.compactMap({ $0.firstResponder as? NSTextView }) where editor.string == text && editor.selectedRange() == all {
            editor.setSelectedRange(NSRange(location: all.length, length: 0))
        }
    }
}
