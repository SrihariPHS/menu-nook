import AppKit
import NookCore
import SwiftUI

nonisolated extension EnvironmentValues {
    /// Tool panels fill this: the old folder's card, or a wider page in the notch.
    @Entry var panelWidth: CGFloat = 372
}

/// A tool's own colour in the old folder; plain white in the notch, where the glass carries none.
nonisolated struct ToolInk: ShapeStyle {
    let tint: Color
    var notch: Color = .white
    init(_ tint: Color, notch: Color = .white) { self.tint = tint; self.notch = notch }
    func resolve(in environment: EnvironmentValues) -> Color { environment.panelWidth > 400 ? notch : tint }
}

extension View {
    func panelFrame(_ alignment: Alignment = .center) -> some View { modifier(PanelFrame(alignment: alignment)) }
}

private struct PanelFrame: ViewModifier {
    let alignment: Alignment
    @Environment(\.panelWidth) private var width
    func body(content: Content) -> some View { content.frame(width: width, alignment: alignment) }
}

extension NookTool {
    /// What the notch shows for a tool. Most reuse their panel at a roomier width.
    func notchPage() -> AnyView {
        switch id {
        case "timer": AnyView(TimerPage(tool: self as! TimerTool))
        case "plan": AnyView(PlanPage(tool: self as! PlanTool))
        case "speak": AnyView(SpeakPage(tool: self as! SpeakTool))
        case "awake": AnyView(AwakePage(tool: self as! AwakeTool))
        case "wisdom": AnyView(WisdomPage(tool: self as! WisdomTool))
        case "clipboard": AnyView(ClipboardPage(tool: self as! ClipboardTool))
        case "float", "feeds": (AppModel.shared.tool("float") as? FloatTool).map { AnyView(FloatPage(tool: $0, feeds: id == "feeds")) } ?? AnyView(EmptyView())
        case "inbox": AnyView(InboxPage())
        case "book": AnyView(BookPage(tool: self as! BookTool))
        case "minicast": AnyView(TandemPage())
        default:
            AnyView(panel().padding(-14).environment(\.panelWidth, id == "stats" ? 560 : id == "mirror" ? 480 : 540).padding(id == "stats" ? 0 : 14))
        }
    }
}

/// A rounded text field set into the glass.
struct WellField: View {
    let prompt: String
    let symbol: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var submit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).focused(focus).onSubmit(submit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.5)) }
                    .buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Clear").transition(.opacity)
            }
        }
        .padding(.horizontal, 13).frame(height: 36)
        .well(radius: 18, lit: focus.wrappedValue)
        .animation(Motion.hover, value: text.isEmpty)
    }
}

/// Choices in one recess with a lens that slides to the one you pick.
struct LensPicker<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value?
    @Namespace private var lens

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = selection == option.value
                Button { withAnimation(Motion.spring(0.36, bounce: 0.18)) { selection = option.value } } label: {
                    Text(option.label).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(on ? .black : .white.opacity(0.78))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background {
                            if on {
                                Capsule().fill(.white.opacity(0.92))
                                    .matchedGeometryEffect(id: "lens", in: lens)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(SoftPress(scale: 0.94))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .well(radius: 18)
    }
}

/// An on/off setting as a small glass tile.
struct SwitchTile: View {
    let title: String, symbol: String
    @Binding var on: Bool
    @State private var over = false

    var body: some View {
        Button { withAnimation(Motion.hover) { on.toggle() } } label: {
            VStack(alignment: .leading, spacing: 7) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(height: 18)
                    .foregroundStyle(.white.opacity(on ? 1 : 0.6))
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    .foregroundStyle(.white.opacity(on ? 1 : 0.7))
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .well(radius: 15, lit: on || over)
        }
        .buttonStyle(SoftPress(scale: 0.95))
        .notchHover { over = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: Awake

/// One question: how long should the Mac stay up? Everything that can answer it by itself is a
/// tile underneath.
struct AwakePage: View {
    let tool: AwakeTool
    @AppStorage(Pref.awakeScreen) private var screen = true
    @AppStorage(Pref.awakeLid) private var lid = false
    @AppStorage(Pref.awakeWhileCharging) private var charging = false
    @AppStorage(Pref.awakeWhileDisplay) private var display = false
    @AppStorage(Pref.awakeWhileDownloading) private var downloading = false

    private static let lengths: [(value: Int, label: String)] = [(15, "15m"), (30, "30m"), (60, "1h"), (120, "2h"), (240, "4h"), (480, "8h"), (0, "∞")]

    var body: some View {
        let awake = tool.reason != nil
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Image(systemName: awake ? "cup.and.heat.waves.fill" : "moon.zzz.fill")
                        .font(.system(size: 34, weight: .medium))
                        .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                }
                .frame(width: 70, height: 62)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 22, weight: .semibold)).contentTransition(.opacity)
                    Text(detail).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(2)
                }
                Spacer(minLength: 0)
                if let session = tool.state.manual {
                    if let until = session.until {
                        // Counts in minutes, and only while this page is on screen.
                        TimelineView(.periodic(from: session.started, by: 60)) { context in
                            Text(Fmt.minutes(max(0, until.timeIntervalSince(context.date))))
                                .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                        }
                    }
                    HoodButton(title: "Let it sleep", symbol: "moon.fill", filled: true, label: true) { withAnimation(Motion.page) { tool.end() } }
                }
            }
            LensPicker(options: Self.lengths, selection: chosen)
                .disabled(tool.blockedBatteryPercent != nil)
                .opacity(tool.blockedBatteryPercent == nil ? 1 : 0.45)
            HStack(spacing: 8) {
                SwitchTile(title: "Screen stays on", symbol: "display", on: $screen)
                SwitchTile(title: "Lid closed", symbol: "laptopcomputer", on: Binding(get: { lid && tool.lidHelperInstalled }, set: { on in
                    // Needs a one-time administrator approval, which Settings explains first.
                    if tool.lidHelperInstalled { lid = on } else { AppModel.shared.notch.activate("settings") }
                }))
                SwitchTile(title: "While charging", symbol: "bolt.fill", on: $charging)
                SwitchTile(title: "With a display", symbol: "display.2", on: $display)
                SwitchTile(title: "Downloading", symbol: "arrow.down.circle.fill", on: $downloading)
            }
        }
        .frame(width: 590)
        .animation(Motion.page, value: awake)
    }

    private var chosen: Binding<Int?> {
        Binding(get: {
            guard let m = tool.state.manual else { return nil }
            guard let until = m.until else { return 0 }
            let minutes = Int((until.timeIntervalSince(m.started) / 60).rounded())
            return Self.lengths.contains { $0.value == minutes } ? minutes : nil
        }, set: { minutes in
            Haptic.tick(major: true)
            tool.begin(for: (minutes ?? 0) == 0 ? nil : TimeInterval(minutes! * 60))
        })
    }

    private var title: String {
        if tool.blockedBatteryPercent != nil { return "Resting, battery’s low" }
        if tool.assertionFailed { return "macOS said no" }
        return tool.reason == nil ? "Free to sleep" : "Wide awake"
    }

    private var detail: String {
        if let percent = tool.blockedBatteryPercent { return "At \(percent)%. Plug in, or lower the limit in Settings." }
        switch tool.reason {
        case nil: return tool.manualStoppedForBattery ? "Low battery ended the last session." : "Pick how long to keep it up."
        case .manual(let until): return until.map { "Until " + $0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened) } ?? "Until you say otherwise."
        case .app(let name): return "Because \(name) is open."
        case .schedule: return "On your schedule."
        case .charging: return "Because it’s plugged in."
        case .display: return "Because a display is connected."
        case .download: return "Until the download finishes."
        }
    }
}

// MARK: Wisdom

struct WisdomPage: View {
    let tool: WisdomTool
    @State private var line: WisdomLine?
    @State private var writing = false
    @State private var text = ""
    @FocusState private var focused: Bool
    @AppStorage(Pref.wisdomSchedule) private var on = true
    @AppStorage(Pref.wisdomEvery) private var every = 120

    var body: some View {
        VStack(spacing: 18) {
            if let line {
                QuoteView(line: line).id(line.id).transition(.blurFade)
            }
            HStack(spacing: 8) {
                if writing {
                    WellField(prompt: "A line of your own", symbol: "pencil", text: $text, focus: $focused) {
                        if let added = tool.add(text, source: "You") { withAnimation(Motion.page) { line = added } }
                        text = ""
                        withAnimation(Motion.page) { writing = false }
                    }
                    .onAppear { focused = true }
                    .transition(.blurFade)
                } else if let line {
                    HoodButton(title: "Another", symbol: "arrow.trianglehead.clockwise", filled: true, label: true) {
                        withAnimation(Motion.page) { self.line = tool.fresh(not: line) }
                    }
                    HoodButton(title: tool.isKept(line) ? "Kept" : "Keep", symbol: tool.isKept(line) ? "bookmark.fill" : "bookmark", label: true) {
                        withAnimation(Motion.page) { tool.keep(line) }
                    }
                    HoodButton(title: "Copy", symbol: "document.on.document") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(line.text)\n— \(line.attribution)", forType: .string)
                        AppModel.shared.notch.confirm("Copied")
                    }
                    HoodButton(title: "Never show this one", symbol: "hand.thumbsdown") {
                        tool.hide(line)
                        withAnimation(Motion.page) { self.line = tool.fresh(not: line) }
                    }
                    Spacer()
                    HoodButton(title: "Write your own", symbol: "pencil") { withAnimation(Motion.page) { writing = true } }
                    HoodButton(title: on ? "Every \(Fmt.short(Double(every) * 60))" : "Off through the day", symbol: on ? "bell.fill" : "bell.slash", label: true) { tool.setSchedule(!on) }
                }
            }
            .frame(height: 36)
        }
        .frame(width: 560)
        .onAppear { if line == nil { line = tool.fresh() } }
    }
}

struct QuoteView: View {
    let line: WisdomLine
    var size: CGFloat = 25
    var body: some View {
        VStack(spacing: 11) {
            Text(line.text)
                .font(.system(size: line.text.count > 130 ? size * 0.76 : size, weight: .medium, design: .serif))
                .multilineTextAlignment(.center).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Text(line.attribution).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A scheduled line, spoken quietly from the notch. It leaves by itself unless you reach for it.
struct WhisperPage: View {
    let state: NotchController.State
    private var tool: WisdomTool? { AppModel.shared.tool("wisdom") as? WisdomTool }
    var body: some View {
        if let tool, let line = tool.whisper {
            VStack(spacing: 14) {
                QuoteView(line: line, size: 20).id(line.id).transition(.blurFade)
                HStack(spacing: 8) {
                    HoodButton(title: tool.isKept(line) ? "Kept" : "Keep", symbol: tool.isKept(line) ? "bookmark.fill" : "bookmark", label: true) { tool.keep(line) }
                    HoodButton(title: "Another", symbol: "arrow.trianglehead.clockwise") { withAnimation(Motion.page) { tool.nextWhisper() } }
                }
            }
            .frame(width: 440)
        }
    }
}

// MARK: Tandem

struct TandemPage: View {
    @State private var url = Companion.tandem.url
    @State private var running = Companion.tandem.running != nil
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "macbook.and.iphone").font(.system(size: 30, weight: .medium)).frame(width: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url == nil ? "Tandem isn’t on this Mac" : running ? "Tandem is running" : "Tandem is ready").font(.system(size: 20, weight: .semibold))
                    Text(problem ?? "Your phone and this Mac, side by side.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(problem == nil ? 0.68 : 1))
                }
                Spacer()
                if let url {
                    HoodButton(title: running ? "Show" : "Open", symbol: "arrow.up.right", filled: true, label: true) {
                        Task {
                            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()); AppModel.shared.notch.hide() }
                            catch { problem = error.localizedDescription }
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                tile("All devices", "Phones and Macs, paired", "rectangle.connected.to.line.below", url != nil) {
                    if NSWorkspace.shared.open(Companion.tandemHome) { AppModel.shared.notch.hide() } else { problem = "Your browser couldn’t open Tandem." }
                }
                tile("Settings", "Setup, and MiniCast", "slider.horizontal.3", true) { AppModel.shared.notch.activate("settings") }
            }
        }
        .frame(width: 520)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    private func refresh() { url = Companion.tandem.url; running = Companion.tandem.running != nil }

    private func tile(_ title: String, _ detail: String, _ symbol: String, _ enabled: Bool, action: @escaping () -> Void) -> some View {
        BigTile(title: title, detail: detail, action: action) { Image(systemName: symbol).font(.system(size: 19, weight: .semibold)) }
            .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

struct BigTile<Icon: View>: View {
    let title: String, detail: String
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon().foregroundStyle(.white.opacity(0.9)).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 60).frame(maxWidth: .infinity)
            .well(radius: 18, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.96))
        .notchHover { over = $0 }
    }
}
