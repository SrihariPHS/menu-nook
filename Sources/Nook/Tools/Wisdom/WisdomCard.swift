import AppKit
import NookCore
import SwiftUI

@Observable
final class WisdomCardModel {
    var line: WisdomLine
    var visible = false
    var kept = false
    init(line: WisdomLine) { self.line = line }
}

/// A quiet card under the menu bar icon. It never takes the keyboard, and the window exists
/// only while the card is up. "Fades after a while" waits while the pointer is over it.
final class WisdomCardController {
    private var panel: FloatingPanel?
    private var model: WisdomCardModel?
    private weak var tool: WisdomTool?
    private var fadeWork: DispatchWorkItem?

    var isShowing: Bool { panel != nil }
    var line: WisdomLine? { model?.line }

    func show(_ line: WisdomLine, tool: WisdomTool) {
        self.tool = tool
        if let model, let panel {
            // Already up: swap the line in place.
            FrameProbe.start("wisdom swap", columns: ["h"], film: panel) { [weak panel] in [Double(panel?.frame.height ?? 0)] }
            withAnimation(Motion.pop) {
                model.line = line
                model.kept = tool.isKept(line)
            }
            scheduleFade()
            return
        }
        let model = WisdomCardModel(line: line)
        model.kept = tool.isKept(line)
        let panel = FloatingPanel()
        panel.level = .statusBar
        panel.onEscape = { [weak self] in self?.dismiss() }
        // Set before hosting: the view reports its size to resize(), which needs the panel.
        self.panel = panel
        self.model = model
        place(panel, CGSize(width: 364, height: 160))
        panel.host(WisdomCardView(model: model, controller: self))
        panel.orderFrontRegardless()
        DispatchQueue.main.async { withAnimation(Motion.pop) { model.visible = true } }
        scheduleFade()
    }

    /// Grows at once; shrinks once the old line has blurred out, so it isn't clipped mid-flight.
    func resize(_ size: CGSize) {
        guard let panel else { return }
        shrinkWork?.cancel()
        if size.height >= panel.frame.height {
            place(panel, size)
        } else {
            let work = DispatchWorkItem { [weak self, weak panel] in if let panel { self?.place(panel, size) } }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    private var shrinkWork: DispatchWorkItem?

    private func place(_ panel: NSPanel, _ size: CGSize) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let anchor = AppModel.shared.status.buttonRect
            ?? NSRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 0, height: 0)
        let visible = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? screen).visibleFrame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 4), visible.maxX - size.width - 4)
        panel.setFrame(NSRect(x: x, y: min(anchor.minY, visible.maxY) - size.height, width: size.width, height: size.height), display: true)
    }

    /// One pending fade at a time; hovering cancels it, leaving restarts it.
    func scheduleFade() {
        fadeWork?.cancel()
        guard WisdomStay.current(Pref.wisdomStay) == .fade else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        fadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 16, execute: work)
    }

    func hovering(_ inside: Bool) {
        if inside { fadeWork?.cancel() } else { scheduleFade() }
    }

    func keep() {
        guard let model, let tool else { return }
        tool.keep(model.line)
        withAnimation(Motion.pop) { model.kept = true }
    }

    func another() { tool?.show() }

    func notForMe() {
        guard let model, let tool else { return }
        tool.hide(model.line)
        tool.show()
    }

    func dismiss() {
        guard let panel, let model else { return }
        fadeWork?.cancel()
        self.panel = nil
        self.model = nil
        withAnimation(Motion.exit) { model.visible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { panel.orderOut(nil) }
    }
}

struct WisdomCardView: View {
    let model: WisdomCardModel
    let controller: WisdomCardController
    @AppStorage(Pref.style) private var style = AppStyle.glass.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Wisdom", systemImage: "quote.opening")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                Spacer()
                Button { controller.notForMe() } label: {
                    Image(systemName: "hand.thumbsdown").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(PressableStyle(scale: 0.9))
                .foregroundStyle(.secondary)
                .help("Not for me: never show this one again")
                Button { controller.dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(PressableStyle(scale: 0.9))
                .foregroundStyle(.secondary)
                .help("Close (Esc)")
            }

            // Overlapping in a ZStack, so a swap never makes the card jump (Emil: interruptible).
            ZStack(alignment: .topLeading) {
                WisdomQuote(line: model.line, size: 17)
                    .id(model.line.id)
                    .transition(.blurFade)
            }

            HStack(spacing: 8) {
                WisdomButton(model.kept ? "Kept in Plan" : "Keep", symbol: model.kept ? "checkmark" : "bookmark") { controller.keep() }
                WisdomButton("Another", symbol: "arrow.clockwise") { controller.another() }
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 340, alignment: .leading)
        .modifier(CardSurface(glass: AppStyle(rawValue: style) == .glass))
        .scaleEffect(model.visible || !Motion.moves ? 1 : 0.96, anchor: .top)
        .offset(y: model.visible || !Motion.moves ? 0 : -10)
        .opacity(model.visible ? 1 : 0)
        .onHover { controller.hovering($0) }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 24)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { controller.resize($0) }
    }
}

private struct CardSurface: ViewModifier {
    let glass: Bool
    func body(content: Content) -> some View {
        if glass { content.glassEffect(.regular, in: .rect(cornerRadius: 24)) } else { content.nookSurface(radius: 24) }
    }
}
