import AppKit
import NookCore
import SwiftUI

/// A to-do or note in its own resizable glass window, for longer writing.
final class PlanWindows {
    private var open: [UUID: (panel: FloatingPanel, model: NoteModel)] = [:]

    func open(_ id: UUID, tool: PlanTool) {
        if let w = open[id] {
            w.panel.orderFrontRegardless()
            w.panel.makeKey()
            return
        }
        AppModel.shared.notch.putAway()
        let panel = FloatingPanel(resizable: true)
        panel.level = .floating
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 320, height: 280)
        let model = NoteModel()
        panel.onEscape = { [weak self] in self?.close(id) }
        panel.contentView = NSHostingView(rootView: NoteWindowView(tool: tool, id: id, model: model) { [weak self] in self?.close(id) })
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let size = NSSize(width: 460, height: 540)
        let nudge = CGFloat(open.count) * 24
        panel.setFrame(NSRect(x: screen.midX - size.width / 2 + nudge, y: screen.midY - size.height / 2 - nudge,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        open[id] = (panel, model)
        DispatchQueue.main.async { withAnimation(Motion.pop) { model.visible = true } }
    }

    /// Fades away; reopening at once makes a fresh window, so spamming can't strand one.
    func close(_ id: UUID) {
        guard let w = open.removeValue(forKey: id) else { return }
        (AppModel.shared.tool("plan") as? PlanTool)?.saveNow()
        withAnimation(Motion.exit) { w.model.visible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { w.panel.orderOut(nil) }
    }
}

@Observable private final class NoteModel { var visible = false }

private struct NoteWindowView: View {
    let tool: PlanTool
    let id: UUID
    let model: NoteModel
    let close: () -> Void

    var body: some View {
        Group {
            if let item = tool.item(id) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Button(action: close) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .frame(width: 26, height: 26)
                                .background(.quaternary.opacity(0.6), in: .circle)
                        }
                        .buttonStyle(PressableStyle(scale: 0.88))
                        .help("Close (Esc)")
                        Spacer()
                        Label(item.kind == .todo ? "To-do" : "Note", systemImage: item.kind == .todo ? "checklist" : "note.text")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if item.kind == .todo {
                            CheckCircle(done: item.isDone) { tool.toggleDone(item.id) }
                        }
                    }
                    .contentShape(.rect)
                    .gesture(WindowDragGesture())
                    PlanDetail(tool: tool, item: item, roomy: true)
                }
                .padding(18)
            } else {
                Color.clear.onAppear(perform: close)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nookSurface(radius: 22)
        .scaleEffect(model.visible || !Motion.moves ? 1 : 0.95)
        .opacity(model.visible ? 1 : 0)
    }
}
