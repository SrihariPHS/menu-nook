import AppKit
import NookCore
import SwiftUI

/// Picking up something by the camera: along its row to reorder it, over to another side to keep it
/// there, or away from the camera to hide it. A window of its own carries it, so it can go anywhere
/// on the screen. It exists only while something is held.
@Observable
final class LiveHand {
    static let shared = LiveHand()
    enum Spot: Equatable { case place(LiveSide, Int), away }

    private(set) var item: LiveItem?
    @ObservationIgnored private(set) var spot = Spot.away
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var look: Look?
    @ObservationIgnored private var monitors: [Any] = []
    private static let room = NSSize(width: 360, height: 130), middle = NSPoint(x: 180, y: 84)

    @Observable fileprivate final class Look {
        let item: LiveItem, size: CGFloat
        var wide: Bool
        var lifted = false
        var away = false
        var gone = false
        /// How far its middle was from the pointer when it was picked up; it closes as it lifts.
        var slip: CGSize
        init(_ item: LiveItem, size: CGFloat, wide: Bool, slip: CGSize) { (self.item, self.size, self.wide, self.slip) = (item, size, wide, slip) }
    }

    private var shelves: [LiveShelf] { AppModel.shared.notch.islands?.drops ?? [] }

    func take(_ item: LiveItem) {
        guard self.item == nil, !item.undo, let shelf = shelves.first(where: { $0.model.entries.contains { $0.id == item.id && $0.out } && $0.panel.isVisible }) else { return }
        let p = NSEvent.mouseLocation, middles = shelf.middles, at = middles.firstIndex { $0.id == item.id } ?? 0
        let from = middles.indices.contains(at) ? middles[at].at : p
        let look = Look(item, size: shelf.size, wide: shelf.shape == .pill, slip: CGSize(width: from.x - p.x, height: p.y - from.y))
        let w = NSPanel(contentRect: NSRect(origin: origin(p), size: Self.room), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.title = "Nook Live Item in Hand"
        w.level = .nookShelf
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.contentView = NSHostingView(rootView: InHand(look: look))
        w.orderFrontRegardless()
        shelf.model.hovered = nil
        (self.item, self.look, panel, spot) = (item, look, w, .place(shelf.side, at))
        AppModel.shared.notch.cancelHover()
        DispatchQueue.main.async { withAnimation(Motion.spring(0.32, bounce: 0.2)) { look.lifted = true; look.slip = .zero } }
        let held: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        let act: @MainActor (NSEvent) -> Void = { [weak self] e in e.type == .leftMouseUp ? self?.drop() : self?.move() }
        if let m = NSEvent.addLocalMonitorForEvents(matching: held, handler: { e in MainActor.assumeIsolated { act(e) }; return e }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: held, handler: { e in MainActor.assumeIsolated { act(e) } }) { monitors.append(m) }
    }

    private func origin(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x - Self.middle.x, y: p.y - Self.middle.y) }

    func move(to p: NSPoint = NSEvent.mouseLocation) {
        guard let panel, item != nil else { return }
        panel.setFrameOrigin(origin(p))
        let new = target(p)
        guard new != spot else { return }
        spot = new
        Haptic.tick(major: new == .away)
        withAnimation(Motion.hover) { look?.away = new == .away }
        AppModel.shared.notch.islands?.updateDrops()
    }

    /// Beside the camera, hanging below it, or far enough off that you mean to be rid of it.
    private func target(_ p: NSPoint) -> Spot {
        guard let item, let any = shelves.first(where: { $0.screen.frame.insetBy(dx: 0, dy: -2).contains(p) && $0.edge.width > 0 }) else { return .away }
        let edge = any.edge, below = edge.minY - p.y, fixed = LiveShape.now == .notch
        let side: LiveSide
        if !fixed, below > 2, below < 92, abs(p.x - edge.midX) < 190, below > 26 || abs(p.x - edge.midX) < edge.width / 2 { side = .below }
        else if below < 30, abs(p.x - edge.midX) < edge.width / 2 + 420 { side = fixed || p.x >= edge.midX ? .right : .left }
        else { return .away }
        let others = shelves.first { $0.screen == any.screen && $0.side == side }?.middles.filter { $0.id != item.id } ?? []
        return .place(side, others.count { side == .left ? $0.at.x > p.x : $0.at.x < p.x })
    }

    func drop() {
        guard let item, let panel, let look else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        let islands = AppModel.shared.notch.islands, still = LiveCenter.shared.items.contains { $0.id == item.id }
        guard still, case .place(let side, let at) = spot else {
            withAnimation(Motion.spring(0.28, bounce: 0)) { look.gone = true }
            self.item = nil
            if still { LiveCenter.shared.dismiss(item) }
            return finish(panel, after: 0.3, islands)
        }
        let row = shelves.first { $0.side == side && $0.middles.contains { $0.id == item.id } }
        commit(item.kind, side, at, row?.model.entries.map(\.item).filter { $0.id != item.id } ?? [])
        // It flies to the place kept for it, and the one in the row takes over once it is there.
        let to = row?.middles.first { $0.id == item.id }?.at ?? NSEvent.mouseLocation
        withAnimation(Motion.spring(0.26, bounce: 0)) { look.lifted = false; look.wide = row?.shape == .pill }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.moves ? 0.2 : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().setFrameOrigin(origin(to))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.item = nil
                self?.finish(panel, after: 0.04, islands)
            }
        }
    }

    private func finish(_ panel: NSPanel, after delay: Double, _ islands: IslandShelf?) {
        islands?.updateDrops()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            panel.orderOut(nil)
            panel.contentView = nil
            if self?.panel === panel { self?.panel = nil; self?.look = nil }
        }
    }

    /// The kind takes this side, and its place among the kinds already there.
    private func commit(_ kind: LiveKind, _ side: LiveSide, _ at: Int, _ others: [LiveItem]) {
        if LiveShape.now != .notch { LiveSide.put(kind, side) }
        var kinds = LiveKind.list().filter { $0 != kind }
        let next = others.dropFirst(at).first { $0.kind != kind }?.kind, last = others.prefix(at).last { $0.kind != kind }?.kind
        guard let slot = next.flatMap({ kinds.firstIndex(of: $0) }) ?? last.flatMap({ kinds.firstIndex(of: $0) }).map({ $0 + 1 }) else { return }
        kinds.insert(kind, at: slot)
        let words = kinds.map(\.rawValue).joined(separator: ",")
        if words != Pref.string(Pref.liveKinds) { UserDefaults.standard.set(words, forKey: Pref.liveKinds) }
    }

    private struct InHand: View {
        let look: Look
        var body: some View {
            let width = look.wide ? LiveFace.width(look.item, look.size, full: false) : look.size
            ZStack {
                LiveFace(item: look.item, size: look.size, wide: width > look.size + 8, full: false, preview: true)
                    .frame(width: width, height: look.size).background(.black, in: .capsule).clipShape(.capsule)
                    .opacity(look.away ? 0.82 : 1)
                    .scaleEffect(look.gone ? 0.2 : look.lifted && Motion.moves ? 1.16 : 1)
                    .offset(look.slip)
                    .position(x: LiveHand.middle.x, y: LiveHand.room.height - LiveHand.middle.y)
                if look.away, !look.gone {
                    Text("Let go to hide").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 26).background(.black, in: .capsule)
                        .position(x: LiveHand.middle.x, y: LiveHand.room.height - LiveHand.middle.y + look.size / 2 + 26)
                        .transition(.blurFade)
                }
            }
            .opacity(look.gone ? 0 : 1)
            .frame(width: LiveHand.room.width, height: LiveHand.room.height)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }
}
