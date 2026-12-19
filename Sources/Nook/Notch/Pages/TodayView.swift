import AppKit
import NookCore
import SwiftUI

/// The day in one list: what is late, what is on the calendar, what is due, what is running, and who is waiting.
struct TodayView: View {
    let tool: PlanTool
    /// The row the arrow keys are on.
    let picked: UUID?
    @AppStorage(Pref.planAgenda) private var calendar = false
    private var timers: TimerTool? { AppModel.shared.tool("timer") as? TimerTool }

    enum Line: Identifiable {
        case todo(PlanItem), event(AgendaEvent)
        var id: String { switch self { case .todo(let i): i.id.uuidString; case .event(let e): "event" + e.id } }
        var at: Date { switch self { case .todo(let i): i.remindAt ?? .distantFuture; case .event(let e): e.start } }
    }

    var body: some View {
        let now = Date.now
        let due = Plan.today(tool.items, now: now) + tool.items.filter { tool.settling.contains($0.id) && $0.isDone }
        let lines = (due.map(Line.todo) + tool.links.agenda.filter { Calendar.current.isDateInToday($0.start) || $0.start < now }.map(Line.event)).sorted { $0.at < $1.at }
        let studied = timers?.studyLog.total(on: now) ?? 0, running = timers?.timers.first { $0.study != nil && $0.state != .finished }
        let next = tool.items.filter { $0.kind == .todo && !$0.isDone && $0.remindAt != nil }.min { $0.remindAt! < $1.remindAt! }
        let waiting = Badges.shared.chats + (Badges.shared.apps["com.apple.mail"] ?? 0)
        ScrollView {
            VStack(spacing: 8) {
                if lines.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nothing planned today").titled(18)
                        Text(next.map { "Next: \($0.title), \(PlanTool.when($0.remindAt!))" } ?? "Type something above with a time, like “call mum 4pm”.").lineLimit(1).privacySensitive().font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).well(radius: 18)
                }
                ForEach(lines) { line in
                    switch line {
                    case .todo(let item): PlanRow(tool: tool, item: item)
                            .background(.white.opacity(picked == item.id ? 0.12 : 0), in: .rect(cornerRadius: 18, style: .continuous)).transition(.blurFade)
                    case .event(let event): EventRow(event: event).transition(.blurFade)
                    }
                }
                HStack(spacing: 8) {
                    if let running {
                        Extra(symbol: "graduationcap.fill", title: running.name.isEmpty ? "Studying" : running.name, detail: running.study!.label) { AppModel.shared.notch.select("timer") }
                    } else {
                        Extra(symbol: "graduationcap.fill", title: studied >= 60 ? "\(Fmt.short(studied)) studied" : "Study", detail: studied >= 60 ? timers?.studyLog.day(now).prefix(2).map(\.subject).filter { !$0.isEmpty }.joined(separator: ", ") ?? "" : "Focus, then a break") { timers?.inputMode = .study; AppModel.shared.notch.select("timer", focusInput: true) }
                    }
                    if waiting > 0 { Extra(symbol: "tray.full.fill", title: "\(waiting) unread", detail: "Chats and mail") { AppModel.shared.notch.select("inbox") } }
                    if !calendar { Extra(symbol: "calendar", title: "Show my calendar", detail: "macOS asks first") { calendar = true } }
                }
            }
            .animation(Motion.layout, value: lines.map(\.id))
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
        .onAppear { Badges.shared.look() }
    }
}

private struct EventRow: View {
    let event: AgendaEvent
    var body: some View {
        HStack(spacing: 8) {
        Button { PlanLinks.openInCalendar(event) } label: {
            HStack(spacing: 12) {
                Capsule().fill(event.color).frame(width: 4, height: 22).frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(event.start <= .now ? "Now" : Fmt.time(event.start)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 14).padding(.vertical, 11).contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98)).privacySensitive()
        .contextMenu {
            Button("Open in Calendar") { PlanLinks.openInCalendar(event) }
            if let join = event.join { Button("Join the call") { PlanLinks.join(join) } }
        }
        if let join = event.join { HoodButton(title: "Join", symbol: "video.fill", filled: event.joinsNow != nil, label: true) { PlanLinks.join(join) } }
        }
        .padding(.trailing, 10).well(radius: 18)
    }
}

private struct Extra: View {
    let symbol: String, title: String, detail: String
    let action: () -> Void
    var body: some View { BigTile(title: title, detail: detail, action: action) { Image(systemName: symbol).font(.system(size: 17, weight: .semibold)) } }
}
