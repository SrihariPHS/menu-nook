import SwiftUI
import NookCore

/// Focus is a view onto Timer, so alerts, the island, Plan and the CLI share one clock.
struct NotchFocus: View {
    let tool: TimerTool
    let compact: Bool
    @AppStorage(Pref.notchTitles) private var titles = false
    @AppStorage("notch.focusMinutes") private var minutes = 25
    @State private var selected: UUID?
    @State private var task: UUID?
    @State private var resting = false
    @State private var confirmStop = false

    private var tasks: [PlanItem] {
        (AppModel.shared.tool("plan") as? PlanTool)?.todos.filter { !$0.isDone } ?? []
    }
    private var active: [NookTimer] { tool.timers.filter { $0.owner == nil && $0.state != .finished } }
    private var current: NookTimer? { active.first { $0.id == selected } ?? tool.soonest }
    private var tint: Color { resting && current == nil ? .mint : .orange }
    private var duration: Int { resting ? 5 : min(120, max(1, minutes)) }
    private var chosen: PlanItem? { resting ? nil : tasks.first { $0.id == task } }

    var body: some View {
        HStack(spacing: compact ? 10 : 18) {
            if let timer = current {
                CountdownLabel(timer: timer, compact: false, preview: false) { date, label in
                    dial(label, progress: 1 - timer.progress(at: date))
                }
                VStack(alignment: .leading, spacing: 7) {
                    if !compact || active.count > 1 {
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
                    controls(timer)
                }
            } else {
                dial("\(duration):00", progress: Double(duration) / 120)
                VStack(spacing: 7) {
                    HStack(spacing: 5) {
                        ForEach([15, 25, 50], id: \.self) { value in
                            key("\(value)m", on: duration == value) { resting = false; minutes = value }
                        }
                        key("Break", on: resting) { resting.toggle() }
                    }
                    HStack(spacing: 6) {
                        if !resting {
                            if !compact {
                                Stepper("Minutes", value: $minutes, in: 1...120).labelsHidden()
                                    .help("Adjust by one minute")
                            }
                            Menu {
                                Button("Unlinked session") { task = nil }
                                ForEach(tasks) { item in
                                    Button(item.title) { task = item.id }
                                }
                            } label: {
                                Text(chosen?.title ?? "Focus").truncationMode(.tail)
                            }
                            .menuStyle(.borderlessButton).frame(maxWidth: .infinity)
                            .accessibilityLabel("Link a task")
                        }
                        key(resting ? "Start break" : "Start", on: true) {
                            guard current == nil else { return }
                            selected = tool.add(seconds: Double(duration * 60),
                                name: chosen?.title ?? (resting ? "Break" : "Focus"), link: chosen?.id).id
                            resting = false
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.75)
        .animation(Motion.layout, value: current?.id)
        .animation(Motion.tick, value: duration)
        .onChange(of: current?.id) { confirmStop = false }
    }

    private func title(_ timer: NookTimer, _ index: Int) -> String {
        let fallback = "Timer \(index + 1) · \(Fmt.minutes(timer.duration))"
        return titles && !timer.name.isEmpty ? timer.name : fallback
    }

    private func dial(_ label: String, progress: Double) -> some View {
        ZStack {
            if !compact {
                Canvas { context, size in
                    context.translateBy(x: size.width / 2, y: size.height / 2)
                    for i in 0..<60 {
                        let tick = CGRect(x: -1, y: -size.width / 2, width: 2, height: i % 5 == 0 ? 9 : 5)
                        context.fill(Path(roundedRect: tick, cornerRadius: 1),
                                     with: .color(Double(i) < progress * 60 ? tint : .white.opacity(0.19)))
                        context.rotate(by: .degrees(6))
                    }
                }
                .shadow(color: tint.opacity(0.32), radius: 4)
            }
            Text(label).monospacedDigit().font(.system(size: compact ? 17 : 20, weight: .bold, design: .rounded))
                .contentTransition(Motion.moves ? .numericText() : .opacity)
                .frame(width: compact ? 66 : 72)
        }
        .frame(width: compact ? 66 : 98, height: compact ? 36 : 98)
        .accessibilityLabel(label)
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
            Text(label).frame(maxWidth: .infinity, minHeight: compact ? 21 : 30)
                .foregroundStyle(on ? .black : .white)
                .background(on ? tint : .white.opacity(0.105), in: .rect(cornerRadius: 9))
        }
        .buttonStyle(PressableStyle())
    }
}
