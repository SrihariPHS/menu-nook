import NookCore
import SwiftUI

/// The skyline, the ruler and the task picker lead to one real Timer.
struct NotchFocus: View {
    let tool: TimerTool
    let compact: Bool
    let sky: Sky
    @AppStorage(Pref.notchTitles) private var titles = false
    @AppStorage("notch.focusMinutes") private var saved = 25
    @State private var selected: UUID?
    @State private var task: UUID?
    @State private var resting = false
    @State private var confirmStop = false
    @State private var editing: Int?
    @State private var dragOrigin: Int?
    private var notch: NotchController { AppModel.shared.notch }
    private var tasks: [PlanItem] {
        (AppModel.shared.tool("plan") as? PlanTool)?.todos.filter { !$0.isDone } ?? []
    }
    private var active: [NookTimer] { tool.timers.filter { $0.owner == nil && $0.state != .finished } }
    private var current: NookTimer? { active.first { $0.id == selected } ?? tool.soonest }
    private var tint: Color { resting && current == nil ? .mint : sky.light }
    private var duration: Int { resting ? 5 : min(120, max(1, editing ?? notch.state.focusDraft ?? saved)) }
    private var chosen: PlanItem? { resting ? nil : tasks.first { $0.id == task } }

    var body: some View {
        VStack(spacing: compact ? 5 : 9) {
            if let timer = current {
                CountdownLabel(timer: timer, compact: false, preview: false) { date, label in
                    VStack(spacing: 6) {
                        HStack {
                            digits(label)
                            Spacer(minLength: 4)
                            Menu {
                                ForEach(Array(active.enumerated()), id: \.element.id) { index, item in
                                    Button(title(item, index)) { selected = item.id }
                                }
                            } label: {
                                Text(title(timer, active.firstIndex { $0.id == timer.id } ?? 0))
                            }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("Choose timer")
                        }
                        let progress = timer.progress(at: date)
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.14))
                                Capsule().fill(tint).frame(width: proxy.size.width * progress)
                                Circle().fill(.white).frame(width: 9, height: 9)
                                    .shadow(color: tint, radius: 5).offset(x: (proxy.size.width - 9) * progress)
                            }
                        }.frame(height: 4).padding(.vertical, 7)
                    }
                }
                controls(timer)
            } else {
                HStack {
                    digits("\(duration):00")
                    Spacer(minLength: 4)
                    if !resting {
                        Menu {
                            Button("Unlinked session") { task = nil }
                            ForEach(tasks) { item in Button(item.title) { task = item.id } }
                        } label: {
                            Label(chosen?.title ?? "Link a task", systemImage: "link")
                        }
                        .menuStyle(.borderlessButton).accessibilityLabel("Link a task")
                    } else {
                        Label("Short break", systemImage: "cup.and.saucer.fill").foregroundStyle(tint)
                    }
                }
                ruler
                HStack(spacing: 5) {
                    ForEach([15, 25, 50], id: \.self) { value in
                        key("\(value)m", on: !resting && duration == value) { resting = false; editing = value }
                    }
                    key("Break", on: resting) { resting.toggle() }
                    Button {
                        guard current == nil else { return }
                        if !resting { saved = duration }
                        selected = tool.add(seconds: Double(duration * 60),
                            name: chosen?.title ?? (resting ? "Break" : "Focus"), link: chosen?.id).id
                        resting = false
                        editing = nil
                        notch.state.focusDraft = nil
                    } label: {
                        Label(resting ? "Start break" : "Start", systemImage: "play.fill")
                            .frame(width: compact ? 85 : 107, height: 32)
                            .background(tint, in: .capsule).foregroundStyle(.black)
                    }
                    .buttonStyle(SoftPress(radius: 16))
                }
            }
        }
        .foregroundStyle(.white)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.72)
        .animation(Motion.layout, value: current?.id)
        .animation(Motion.press, value: confirmStop)
        .animation(Motion.tick, value: duration)
        .onChange(of: current?.id) { confirmStop = false }
    }

    private func digits(_ label: String) -> some View {
        Text(label).font(.system(size: compact ? 34 : 42, weight: .medium, design: .rounded))
            .tracking(-1.4).monospacedDigit().contentTransition(Motion.moves ? .numericText() : .opacity)
            .layoutPriority(1)
    }

    private var ruler: some View {
        GeometryReader { proxy in
            let step = proxy.size.width / 52
            ZStack {
                HStack(spacing: 0) {
                    ForEach(-26...26, id: \.self) { offset in
                        let minute = duration + offset
                        Capsule().fill(offset == 0 ? tint : .white.opacity(minute % 5 == 0 ? 0.69 : 0.27))
                            .frame(width: offset == 0 ? 3 : 1.4, height: offset == 0 ? 25 : minute % 5 == 0 ? 16 : 8)
                            .frame(width: step)
                            .opacity((1...120).contains(minute) ? 1 : 0)
                            .id(minute)
                    }
                }
                .mask(LinearGradient(colors: [.clear, .white, .white, .white, .clear], startPoint: .leading, endPoint: .trailing))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background { GlassWell(radius: 14) }
            .overlay { GlassLens(tint: tint, lit: true, radius: 6).frame(width: 13, height: compact ? 28 : 35) }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                if dragOrigin == nil { dragOrigin = duration }
                let next = Horizon.scrub(from: dragOrigin ?? duration, translation: value.translation.width, width: proxy.size.width)
                if next != duration && next % 5 == 0 {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                resting = false
                editing = next
            }.onEnded { _ in dragOrigin = nil })
        }
        .frame(height: compact ? 28 : 39)
        .accessibilityElement().accessibilityLabel("Focus minutes").accessibilityValue("\(duration)")
        .accessibilityAdjustableAction { direction in
            let value = duration + (direction == .increment ? 1 : -1)
            resting = false
            editing = min(120, max(1, value))
        }
        .help("Drag left to add minutes or right to subtract")
    }

    private func title(_ timer: NookTimer, _ index: Int) -> String {
        let fallback = "Timer \(index + 1) · \(Fmt.minutes(timer.duration))"
        return titles && !timer.name.isEmpty ? timer.name : fallback
    }

    private func controls(_ timer: NookTimer) -> some View {
        HStack(spacing: 5) {
            if confirmStop {
                key("Cancel") { confirmStop = false }
                key("End timer", on: true) { tool.stop(timer.id); confirmStop = false }
            } else {
                let paused = timer.state == .paused
                key(paused ? "Resume" : "Pause", on: true) {
                    if paused { tool.resume(timer.id) } else { tool.pause(timer.id) }
                }
                key("+5 min") { tool.extend(timer.id, by: 300) }
                key("End") { confirmStop = true }
            }
        }
    }

    private func key(_ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).frame(maxWidth: .infinity, minHeight: 32)
                .foregroundStyle(on ? tint : .white)
                .background { GlassLens(tint: on ? tint : .white.opacity(0.25), lit: on) }
        }.buttonStyle(SoftPress(radius: 16))
    }
}
