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
    /// Second and third lines in panels both places share: grey on the folder's card, and bright
    /// enough to read over clear glass.
    static let quiet = ToolInk(Color(nsColor: .secondaryLabelColor), notch: .white.opacity(0.8))
    static let faint = ToolInk(Color(nsColor: .tertiaryLabelColor), notch: .white.opacity(0.66))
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
        case "float": AnyView(FloatPage(tool: self as! FloatTool))
        case "feeds": (AppModel.shared.tool("float") as? FloatTool).map { AnyView(SitesPage(tool: $0)) } ?? AnyView(EmptyView())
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

/// An on/off setting in the notch's own white.
struct HoodSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(Motion.spring(0.3, bounce: 0.2)) { configuration.isOn.toggle() }; Haptic.tick(major: false) } label: {
            HStack(spacing: 10) {
                Capsule().fill(.white.opacity(configuration.isOn ? 0.92 : 0.2)).frame(width: 38, height: 23)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? .black : .white).padding(3.5)
                    }
                configuration.label.font(.system(size: 13, weight: .semibold))
            }
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: Awake

/// Two things: how long to keep the Mac awake, and whether the screen stays on too. The rules that
/// keep it awake by themselves live in Settings.
struct AwakePage: View {
    let tool: AwakeTool
    @AppStorage(Pref.awakeScreen) private var screen = true

    private static let lengths: [(value: Int, label: String)] = [(15, "15 min"), (30, "30 min"), (60, "1 hour"), (120, "2 hours"), (240, "4 hours"), (480, "8 hours"), (0, "Always")]

    var body: some View {
        let awake = tool.reason != nil, low = tool.blockedBatteryPercent != nil
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: awake ? "cup.and.heat.waves.fill" : "moon.zzz.fill")
                    .font(.system(size: 30, weight: .medium))
                    .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                    .frame(width: 56, height: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 20, weight: .semibold)).contentTransition(.opacity)
                    Text(detail).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(2).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                if tool.state.manual != nil {
                    HoodButton(title: "Turn off", symbol: "xmark", filled: true, label: true) { withAnimation(Motion.page) { tool.end() } }
                }
            }
            LensPicker(options: Self.lengths, selection: chosen)
                .disabled(low).opacity(low ? 0.45 : 1)
            HStack(spacing: 8) {
                Toggle("Keep the screen on too", isOn: $screen).toggleStyle(HoodSwitch())
                Spacer(minLength: 0)
                HoodButton(title: "Automatic rules…", symbol: "gearshape.fill", label: true) { AppModel.shared.notch.hide(); AppModel.shared.settings.show("awake") }
            }
            .padding(.leading, 4)
        }
        .frame(width: 570)
        .animation(Motion.page, value: awake)
        .pageKeys("awake", move: step)
    }

    /// Up is longer, down is shorter, and past the shortest is off.
    private func step(_ by: Int) {
        guard tool.blockedBatteryPercent == nil else { return }
        let now = chosen.wrappedValue.flatMap { v in Self.lengths.firstIndex { $0.value == v } }
        let next = (now ?? -1) - by
        if next < 0 { if tool.state.manual != nil { withAnimation(Motion.page) { tool.end() } } }
        else if next < Self.lengths.count { withAnimation(Motion.page) { chosen.wrappedValue = Self.lengths[next].value } }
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
        if tool.blockedBatteryPercent != nil { return "Off, battery is low" }
        if tool.assertionFailed { return "Couldn’t keep the Mac awake" }
        return tool.reason == nil ? "Keep this Mac awake" : "Staying awake"
    }

    private var detail: String {
        if let percent = tool.blockedBatteryPercent { return "Battery is at \(percent)%. Plug in, or change the limit in Settings." }
        switch tool.reason {
        case nil: return tool.manualStoppedForBattery ? "It turned off because the battery got low." : "Choose for how long. It’s off now, so the Mac sleeps as usual."
        case .manual(let until): return until.map { "Until " + $0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened) } ?? "Until you turn it off"
        case .app(let name): return "While \(name) is open (automatic rule)"
        case .schedule: return "On your schedule (automatic rule)"
        case .charging: return "While it’s plugged in (automatic rule)"
        case .display: return "While a display is connected (automatic rule)"
        case .download: return "While a file downloads (automatic rule)"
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
                    WellField(prompt: "Write your own quote", symbol: "pencil", text: $text, focus: $focused) {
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
                    HoodButton(title: "Never show this again", symbol: "hand.thumbsdown") {
                        tool.hide(line)
                        withAnimation(Motion.page) { self.line = tool.fresh(not: line) }
                    }
                    Spacer()
                    HoodButton(title: "Write your own", symbol: "pencil") { withAnimation(Motion.page) { writing = true } }
                    HoodButton(title: on ? "Shows every \(Fmt.short(Double(every) * 60))" : "Reminders off", symbol: on ? "bell.fill" : "bell.slash", label: true) { tool.setSchedule(!on) }
                }
            }
            .frame(height: 36)
        }
        .frame(width: 560)
        .onAppear { if line == nil { line = tool.fresh() } }
        .pageKeys("wisdom", move: { _ in if let line { withAnimation(Motion.page) { self.line = tool.fresh(not: line) } } })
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
    /// What it said last time shows at once, so the page doesn’t grow under the pointer.
    @State private var devices = Self.last
    private static var last: [TandemDevice]?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                if let icon = AppArt.icon(Companion.tandem.identifier) { ArtIcon(image: icon, size: 48).frame(width: 60) }
                else { Image(systemName: "macbook.and.iphone").font(.system(size: 30, weight: .medium)).frame(width: 60) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(url == nil ? "Tandem isn’t on this Mac" : running ? "Tandem is running" : "Tandem is ready").font(.system(size: 20, weight: .semibold))
                    Text(problem ?? "See and control your phone or another Mac from here.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(problem == nil ? 0.68 : 1))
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
            if let devices, !devices.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(devices.prefix(6)) { d in
                        BigTile(title: d.name, detail: d.detail) { open(d) } icon: { Image(systemName: d.symbol).font(.system(size: 19, weight: .medium)) }
                            .help(d.status ?? "Open \(d.name) in Tandem")
                    }
                }
                .privacySensitive().transition(.blurFade)
            }
            HStack(spacing: 10) {
                BigTile(title: "All devices", detail: "Opens in \(AppArt.browserName)") { home() } icon: { if let icon = AppArt.browserIcon { ArtIcon(image: icon, size: 30) } }
                    .disabled(url == nil).opacity(url == nil ? 0.45 : 1)
                BigTile(title: "Settings", detail: "Set up Tandem and MiniCast") { AppModel.shared.notch.hide(); AppModel.shared.settings.show("minicast") } icon: { Image(systemName: "gearshape.fill").font(.system(size: 19, weight: .medium)) }
            }
        }
        .frame(width: 520)
        .animation(Motion.page, value: devices)
        .task(id: running) { devices = url == nil ? nil : await TandemDevice.all(); Self.last = devices }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    private func refresh() { url = Companion.tandem.url; running = Companion.tandem.running != nil }

    private func home() { if NSWorkspace.shared.open(Companion.tandemHome) { AppModel.shared.notch.hide() } else { problem = "Your browser couldn’t open Tandem." } }
    /// Straight to the device once Tandem has links for that; its list of devices until then.
    private func open(_ d: TandemDevice) {
        if let link = d.link, NSWorkspace.shared.urlForApplication(toOpen: link) != nil, NSWorkspace.shared.open(link) { AppModel.shared.notch.hide() } else { home() }
    }
}

/// What Tandem says it knows about. Asked once each time the page opens, with Tandem's own command.
nonisolated struct TandemDevice: Decodable, Identifiable, Equatable {
    let id: String, kind: String, name: String
    var os: String?, via: String?, status: String?
    /// It's this Mac.
    var here: Bool?
    private enum CodingKeys: String, CodingKey { case id, kind, name, os, via, status, here = "self" }

    var symbol: String { kind == "phone" ? "smartphone" : name.localizedCaseInsensitiveContains("mini") ? "macmini" : name.localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer" }
    var detail: String {
        if status?.isEmpty == false { return "Needs setting up in Tandem" }
        if kind == "phone" { return via.map { "Phone, through \($0)" } ?? "Phone" }
        return ["mac": "Mac", "linux": "Linux computer", "windows": "Windows computer"][os ?? ""] ?? "Computer"
    }
    var link: URL? { URL(string: "tandem://device/" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) }

    @concurrent static func all() async -> [TandemDevice]? {
        guard let app = await Companion.tandem.url else { return nil }
        let process = Process(), out = Pipe()
        process.executableURL = app.appending(path: "Contents/MacOS/tandem-node")
        process.arguments = ["devices"]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let stop = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        return (try? JSONDecoder().decode([TandemDevice].self, from: data))?.filter { $0.here != true }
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
