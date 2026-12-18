import NookCore
import SwiftUI

/// The timer panel inside the folder. Exists only while the folder is open, so its 1 Hz
/// countdown never runs in the background.
struct TimersView: View {
    @Bindable var tool: TimerTool
    let folder: FolderModel

    @State private var text = ""
    @State private var hint: String?
    @State private var shakes: CGFloat = 0
    @FocusState private var inputFocused: Bool

    private var recent: [Double] { (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double]) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            input
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
            if !recent.isEmpty, tool.inputMode == .once {
                HStack(spacing: 6) {
                    ForEach(recent.prefix(5), id: \.self) { s in
                        Button(Fmt.short(s)) { tool.add(seconds: s) }
                            .buttonStyle(ChipStyle())
                    }
                }
            }
            if tool.timers.isEmpty {
                empty
            } else {
                VStack(spacing: 6) {
                    ForEach(tool.timers) { t in
                        TimerRow(tool: tool, timer: t)
                            .transition(Motion.moves
                                        ? .asymmetric(insertion: .scale(scale: 0.92, anchor: .top).combined(with: .opacity),
                                                      removal: .opacity.combined(with: .scale(scale: 0.96)))
                                        : .opacity)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 10) { upNext }
        .padding(14)
        .panelFrame()
        .animation(Motion.layout, value: hint)
        .onChange(of: folder.focusRequest, initial: true) { inputFocused = folder.focusRequest > 0 }
    }

    private var input: some View {
        HStack(spacing: 8) {
            Picker("Mode", selection: $tool.inputMode) {
                ForEach(TimerTool.InputMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            TextField(tool.inputMode.placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .focused($inputFocused)
                .onSubmit(submit)
                .onChange(of: text) { if hint != nil { hint = nil } }

            Button(action: submit) {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 26)
                    .foregroundStyle(ToolInk(.white, notch: text.isEmpty ? .white.opacity(0.5) : .black))
                    .background(ToolInk(Accent.current.opacity(text.isEmpty ? 0.25 : 1), notch: .white.opacity(text.isEmpty ? 0.12 : 0.92)), in: .circle)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .help("Start (Return)")
            .accessibilityLabel("Start timer")
        }
        .padding(.leading, 4)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(.primary.opacity(0.102), in: .capsule)
        .modifier(Shake(amount: shakes))
    }

    /// Plan's next to-do due today, ready to start (a Plan setting).
    @ViewBuilder private var upNext: some View {
        if Pref.bool(Pref.planUpNext), let plan = AppModel.shared.tool("plan") as? PlanTool, let next = plan.upNext {
            HStack(spacing: 10) {
                Image(systemName: "checklist")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ToolInk(.green))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up next · \(PlanTool.when(next.remindAt!))").font(.caption).foregroundStyle(.secondary)
                    Text(next.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { plan.startTimer(next.id) } label: {
                    Label("Start", systemImage: "play.fill").labelStyle(TightLabel())
                }
                .buttonStyle(ChipStyle())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.051), in: .rect(cornerRadius: 12, style: .continuous))
            .transition(.opacity)
        }
    }

    private var empty: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.draw")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Drag down from the Timer tile").font(.callout.weight(.medium))
                Text("The further you drag, the longer it runs. Right-click it to repeat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let error = tool.submit(text, mode: tool.inputMode) {
            hint = error
            withAnimation(.linear(duration: 0.32)) { shakes += 1 }
        } else {
            text = ""
            hint = nil
            tool.inputMode = .once
        }
    }
}

private struct TimerRow: View {
    let tool: TimerTool
    let timer: NookTimer
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            HStack(spacing: 12) {
                ring(now)
                VStack(alignment: .leading, spacing: 1) {
                    Text(timer.state == .finished ? "Done" : Fmt.clock(timer.remaining(at: now)))
                        .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                        .animation(Motion.tick, value: Int(timer.remaining(at: now)))
                    TextField(tool.justAdded == timer.id ? "Name it…" : "Add a name", text: $name)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .focused($nameFocused)
                        .onSubmit { commitName() }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                controls
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.059), in: .rect(cornerRadius: 14, style: .continuous))
        }
        .onAppear {
            name = timer.name
            // Offer to name a fresh timer, unless it already got one (typed "45m stretch").
            if tool.justAdded == timer.id, timer.name.isEmpty {
                nameFocused = true
                // Untouched name field steps back after 3 s.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if name.isEmpty, tool.justAdded == timer.id { nameFocused = false; tool.justAdded = nil }
                }
            }
        }
        .onChange(of: nameFocused) { if !nameFocused { commitName() } }
    }

    private func commitName() {
        if name != timer.name { tool.rename(timer.id, name) }
        if tool.justAdded == timer.id { tool.justAdded = nil }
    }

    private var subtitle: String {
        var parts: [String] = []
        switch timer.state {
        case .running: parts.append("ends \(Fmt.time(timer.endDate!))")
        case .paused: parts.append("paused")
        case .finished: if let f = timer.finishedAt { parts.append("finished \(Fmt.time(f))") }
        }
        if let s = timer.repeatEvery { parts.append("↻ every \(Fmt.short(s))") }
        if let d = timer.daily { parts.append("↻ daily \(String(format: "%d:%02d", d.hour, d.minute))") }
        return parts.joined(separator: " · ")
    }

    private func ring(_ now: Date) -> some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.14), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: 1 - timer.progress(at: now))
                .stroke(timer.state == .paused ? Color.secondary : tool.tint,
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Interpolate between 1 s ticks so the ring sweeps instead of stepping.
                .animation(timer.state == .running ? .linear(duration: 1) : Motion.exit, value: timer.progress(at: now))
            if timer.state == .finished {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(tool.tint)
            }
        }
        .frame(width: 30, height: 30)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            switch timer.state {
            case .running:
                icon("pause.fill", "Pause") { tool.pause(timer.id) }
                icon("plus", "Add a minute") { tool.extend(timer.id, by: 60) }
            case .paused:
                icon("play.fill", "Resume") { tool.resume(timer.id) }
                icon("plus", "Add a minute") { tool.extend(timer.id, by: 60) }
            case .finished:
                icon("arrow.counterclockwise", "Restart") { tool.restart(timer.id) }
            }
            icon("xmark", timer.state == .finished ? "Dismiss" : "Stop") { tool.stop(timer.id) }
        }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.119), in: .circle)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle(scale: 0.88))
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ChipStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? AnyShapeStyle(ToolInk(.white, notch: .black)) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(ToolInk(Accent.current, notch: .white.opacity(0.92))) : AnyShapeStyle(.primary.opacity((configuration.isPressed ? 1 : 0.6) * 0.17)), in: .capsule)
            .scaleEffect(configuration.isPressed && Motion.moves ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Horizontal shake for rejected input.
struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: Motion.moves ? 6 * sin(amount * .pi * 4) : 0, y: 0))
    }
}
