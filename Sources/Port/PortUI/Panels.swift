// Menus, tips and questions, drawn as macOS draws them, in windows of their own.

private final class SmallPanel: NSPanel {
    var key = false, pressed: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { key }
    override var canBecomeMain: Bool { false }
    init(level: Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; self.level = level; isReleasedWhenClosed = true
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { pressed?(e) ?? false }
}
/// What is behind the window, blurred and darkened, with the light edge the system gives menus.
private struct PanelBack: View {
    let radius: CGFloat
    var body: some View {
        ZStack {
            Blurred().clipShape(.rect(cornerRadius: radius))
            RoundedRectangle(cornerRadius: radius).fill(Color(white: 0.13).opacity(0.72))
            RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
    }
    private struct Blurred: NSViewRepresentable { func makeNSView(context: Context) -> NSVisualEffectView { NSVisualEffectView() }; func updateNSView(_ v: NSVisualEffectView, context: Context) {} }
}

// MARK: Menus

@Observable final class MenuState { var over: Int? }
/// One menu that is open. Lines inside it open the next.
final class MenuPanel {
    private static var open: [MenuPanel] = [], ears: [Any] = [], done: ((NSMenuItem?) -> Void)?, since = 0.0
    private static let room: CGFloat = 26
    private let menu: NSMenu, panel = SmallPanel(level: .popUpMenu), state = MenuState(), depth: Int
    private var kid: Int?

    static func open(_ m: NSMenu, _ at: NSPoint, _ done: @escaping (NSMenuItem?) -> Void) {
        closeAll()
        guard m.items.contains(where: { !$0.isHidden }) else { return done(nil) }
        self.done = done; since = _Platform.clock()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: m)
        MenuPanel(m, depth: 0).show(at, beside: nil)
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let x = NSEvent.addGlobalMonitorForEvents(matching: presses, handler: { _ in finish(nil) }) { ears.append(x) }
        if let x = NSEvent.addLocalMonitorForEvents(matching: presses, handler: { e in if open.contains(where: { $0.panel === e.window }) { return e }; finish(nil); return nil }) { ears.append(x) }
        if let x = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in open.last?.key(e); return nil }) { ears.append(x) }
    }
    static func closeAll() { finish(nil) }
    private static func finish(_ i: NSMenuItem?) {
        guard !open.isEmpty else { return }
        ears.forEach(NSEvent.removeMonitor); ears = []
        let all = open, f = done
        open = []; done = nil
        all.forEach { $0.panel.close() }
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: all[0].menu)
        f?(i)
    }
    private init(_ m: NSMenu, depth: Int) { menu = m; self.depth = depth }

    private func show(_ at: NSPoint, beside: NSRect?) {
        let v = NSHostingView(rootView: MenuLines(items: menu.items, state: state, point: { [weak self] in self?.point($0) }, pick: { [weak self] in self?.pick($0) }))
        let s = v.fittingSize, edge = Self.room, screen = (NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let w = s.width - edge * 2, h = s.height - edge * 2
        var x = at.x, y = at.y - h
        if let beside { x = beside.maxX - 4; if x + w > screen.maxX { x = beside.minX - w + 4 } } else if x + w > screen.maxX { x = max(screen.minX, at.x - w) }
        if y < screen.minY { y = beside == nil && at.y + h <= screen.maxY ? at.y : screen.minY + 4 }
        panel.contentView = v
        panel.setFrame(NSRect(x: x - edge, y: y - edge, width: s.width, height: s.height), display: true)
        Self.open.append(self)
        panel.orderFrontRegardless()
    }
    private func point(_ i: Int?) {
        state.over = i
        guard kid != i else { return }
        while Self.open.count > depth + 1 { Self.open.removeLast().panel.close() }
        kid = nil
        guard let i, let sub = menu.items[i].submenu, menu.items[i].isEnabled else { return }
        kid = i
        let above = menu.items[..<i].reduce(0) { $0 + MenuLines.height($1) }, f = panel.frame.insetBy(dx: Self.room, dy: Self.room)
        MenuPanel(sub, depth: depth + 1).show(NSPoint(x: f.maxX, y: f.maxY - above), beside: f)
    }
    private func pick(_ i: Int) {
        let m = menu.items[i]
        guard m.isEnabled, m.submenu == nil, !m.isSeparatorItem, !m.isHeader else { return }
        // The press that opened it isn't also a choice.
        guard _Platform.clock() - Self.since > 0.15 else { return }
        Self.finish(m)
    }
    private func key(_ e: NSEvent) {
        let ways = menu.items.indices.filter { menu.items[$0].isEnabled && !menu.items[$0].isSeparatorItem && !menu.items[$0].isHeader }
        func step(_ d: Int) { guard !ways.isEmpty else { return }; let at = state.over.flatMap { ways.firstIndex(of: $0) }; state.over = ways[at.map { ($0 + d + ways.count) % ways.count } ?? (d > 0 ? 0 : ways.count - 1)] }
        switch e.keyCode {
        case 125: step(1)
        case 126: step(-1)
        case 124: if let o = state.over, menu.items[o].submenu != nil { point(o); Self.open.last?.key(Self.down) }
        case 123: if depth > 0 { Self.open.removeLast().panel.close(); Self.open.last?.kid = nil }
        case 36, 76, 49: if let o = state.over { if menu.items[o].submenu != nil { point(o) } else { pick(o) } }
        case 53: Self.finish(nil)
        default:
            guard let c = e.charactersIgnoringModifiers?.lowercased(), !c.isEmpty else { return }
            if let i = ways.first(where: { menu.items[$0].title.lowercased().hasPrefix(c) }) { state.over = i }
        }
    }
    private static var down: NSEvent { let e = NSEvent(.keyDown); e.keyCode = 125; return e }
}
private struct MenuLines: View {
    let items: [NSMenuItem], state: MenuState, point: (Int?) -> Void, pick: (Int) -> Void
    static func height(_ i: NSMenuItem) -> CGFloat { i.isHidden ? 0 : i.isSeparatorItem ? 11 : i.subtitle == nil ? 24 : 36 }
    private var marks: Bool { items.contains { $0.state != .off } }
    private var pictures: Bool { items.contains { $0.symbol != nil || $0.image != nil } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { ForEach(Array(items.enumerated()).filter { !$0.element.isHidden }, id: \.offset) { i, m in line(i, m) } }
            .padding(5)
            .frame(minWidth: 120)
            .fixedSize()
            .background { PanelBack(radius: 13) }
            .padding(26)
    }
    @ViewBuilder private func line(_ i: Int, _ m: NSMenuItem) -> some View {
        if m.isSeparatorItem { Rectangle().fill(.white.opacity(0.14)).frame(height: 1).padding(.horizontal, 11).padding(.vertical, 5) }
        else if m.isHeader { Text(verbatim: m.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 11).frame(height: 24) }
        else {
            let on = state.over == i && m.isEnabled
            HStack(spacing: 0) {
                if marks { ZStack { if m.state == .on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) } }.frame(width: 18, alignment: .leading) }
                if pictures { ZStack { if let p = m.image, m.symbol == nil { Image(nsImage: p).resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16) } else if let s = m.symbol { Image(systemName: s).font(.system(size: 13)) } }.frame(width: 18).padding(.trailing, 6) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: m.title).font(.system(size: 13))
                    if let s = m.subtitle { Text(verbatim: s).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }
                }
                Spacer(minLength: 24)
                if m.submenu != nil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.5)) }
                else if !m.keyEquivalent.isEmpty { Text(verbatim: Self.keys(m)).font(.system(size: 13)).foregroundStyle(.white.opacity(on ? 0.9 : 0.4)) }
            }
            .foregroundStyle(.white.opacity(m.isEnabled ? 0.92 : 0.32))
            .padding(.horizontal, 11)
            .frame(height: Self.height(m))
            .background(on ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
            .onHover { if $0 { point(i) } else if state.over == i, m.submenu == nil { point(nil) } }
            .onTapGesture { pick(i) }
        }
    }
    static func keys(_ m: NSMenuItem) -> String {
        let f = m.keyEquivalentModifierMask, k = m.keyEquivalent.uppercased()
        #if canImport(Darwin)
        return (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "") + k
        #else
        return (f.contains(.control) ? "Win+" : "") + (f.contains(.command) ? "Ctrl+" : "") + (f.contains(.option) ? "Alt+" : "") + (f.contains(.shift) ? "Shift+" : "") + k
        #endif
    }
}

// MARK: Tips

enum TipPanel {
    private static var panel: SmallPanel?
    static func show(_ s: String?, _ at: NSPoint) {
        panel?.close(); panel = nil
        guard let s, !s.isEmpty else { return }
        let v = NSHostingView(rootView: Text(verbatim: s).font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)).frame(maxWidth: 280, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 7).padding(.vertical, 4)
            .background { RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.16)); RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.16), lineWidth: 0.5) })
        let z = v.fittingSize, p = SmallPanel(level: .popUpMenu), screen = (NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main)?.frame ?? .zero
        p.ignoresMouseEvents = true
        p.contentView = v
        p.setFrame(NSRect(x: min(at.x, screen.maxX - z.width - 4), y: at.y - 20 - z.height < screen.minY ? at.y + 8 : at.y - 20 - z.height, width: z.width, height: z.height), display: true)
        p.orderFrontRegardless()
        panel = p
    }
}

// MARK: Questions

/// A question that waits for its answer, as `NSAlert` does.
enum AskPanel {
    static func run(_ title: String, _ words: String, _ buttons: [String]) -> Int {
        var answer: Int?
        let p = SmallPanel(level: .modalPanel)
        func end(_ i: Int) { guard answer == nil else { return }; answer = i; Windows.call("loop.stop") }
        let v = NSHostingView(rootView: Question(title: title, words: words, buttons: buttons, pick: end)), z = v.fittingSize
        p.key = true; p.contentView = v
        p.pressed = { e in if e.keyCode == 36 || e.keyCode == 76 { end(0); return true }; if e.keyCode == 53 { end(buttons.count - 1); return true }; return false }
        let s = NSScreen.main?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: s.midX - z.width / 2, y: s.midY - z.height / 2 + s.height * 0.1, width: z.width, height: z.height), display: true)
        p.makeKeyAndOrderFront(nil)
        while answer == nil { if Windows.call("loop.run") == nil { break } }
        p.close()
        return answer ?? max(0, buttons.count - 1)
    }
    private struct Question: View {
        let title: String, words: String, buttons: [String], pick: (Int) -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48).padding(.bottom, 12)
                Text(verbatim: title).font(.system(size: 13, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if !words.isEmpty { Text(verbatim: words).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
                HStack(spacing: 8) { ForEach(Array(buttons.enumerated()).reversed(), id: \.offset) { i, b in
                    Text(verbatim: b).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 28)
                        .background(i == 0 ? Color.accentColor : .white.opacity(0.12), in: .capsule).contentShape(.capsule).onTapGesture { pick(i) }
                } }.padding(.top, 18)
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(18).frame(width: 280)
            .background { PanelBack(radius: 24) }
            .padding(26)
        }
    }
}

// MARK: Dragging between apps

final class DragInfo: NSDraggingInfo {
    let draggingPasteboard: NSPasteboard, draggingSource: Any?, draggingSequenceNumber: Int
    var draggingLocation: NSPoint, numberOfValidItemsForDrop: Int
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .link, .generic] }
    init(_ p: NSPasteboard, _ at: NSPoint, _ n: Int, own: Any?) { (draggingPasteboard, draggingLocation, draggingSequenceNumber, draggingSource, numberOfValidItemsForDrop) = (p, at, n, own, max(1, p.held?.files.count ?? 1)) }
}
/// Follows what is dragged over Nook, and starts drags out of it.
enum Dropping {
    /// What Nook itself is dragging.
    private(set) static var ours: NSItemProvider?
    private static var info: DragInfo?, count = 0
    private static weak var native: NSView?, node: DropNode?, window: NSWindow?

    static func begin(_ p: NSItemProvider) {
        guard ours == nil else { return }
        ours = p
        // Comes back once it has been let go of.
        Windows.call("drag.out", ["files": p.file.map { [$0.path] } ?? [], "text": p.text ?? "", "own": !p.own.isEmpty])
        ours = nil
    }
    static func heard(_ w: NSWindow?, _ what: String, _ p: NSPoint, _ v: Windows.Values) -> Int32 {
        if what == "enter" {
            let b = NSPasteboard(.drag)
            b.held = (v.text("text"), (v["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) })
            count += 1; info = DragInfo(b, p, count, own: ours); window = w
        }
        guard let info, let w else { return 0 }
        info.draggingLocation = p
        switch what {
        case "enter", "over":
            let (n, d) = find(w, p)
            if d !== node { node?.over?(false); node = d; d?.over?(true) }
            if d != nil { if let native { native.draggingExited(info) }; native = nil; return Int32(NSDragOperation.copy.rawValue) }
            if n !== native { native?.draggingExited(info); native = n; return Int32(truncatingIfNeeded: (n?.draggingEntered(info) ?? []).rawValue & 31) }
            return Int32(truncatingIfNeeded: (n?.draggingUpdated(info) ?? []).rawValue & 31)
        case "drop":
            var took = false
            if let node { node.over?(false); took = node.take?(info.draggingPasteboard.held?.files ?? [], ours.map { [$0] } ?? given(info), node.localPoint(w.contentView?.convert(p, from: nil) ?? p)) ?? false }
            else if let native, native.prepareForDragOperation(info) { took = native.performDragOperation(info); native.concludeDragOperation(info) }
            end()
            return took ? 1 : 0
        default: node?.over?(false); native?.draggingExited(info); end(); return 0
        }
    }
    private static func given(_ i: DragInfo) -> [NSItemProvider] { let h = i.draggingPasteboard.held; return (h?.files ?? []).map { NSItemProvider(object: $0 as NSURL) } + (h?.text.map { [NSItemProvider(object: $0)] } ?? []) }
    private static func end() { if let info { native?.draggingEnded(info) }; native = nil; node = nil; info = nil }
    /// The innermost place under the pointer that takes things.
    private static func find(_ w: NSWindow, _ p: NSPoint) -> (NSView?, DropNode?) {
        var best: NSView?, node: DropNode?
        guard w._solid(p) else { return (nil, nil) }
        w.contentView?._tracked { v in
            guard !v.isHidden else { return }
            let q = v.convert(p, from: nil)
            if v.takesDrops, v.bounds.contains(q) { best = v }
            guard let h = v as? any _Hosts, v.bounds.contains(q) else { return }
            for n in h._host.hit(q) {
                if let d = n as? DropNode { node = d; return }
                if let n = n as? NativeNode { n.view._tracked { if $0.takesDrops, $0.bounds.contains($0.convert(p, from: nil)) { best = $0 } }; if best != nil { return } }
            }
        }
        return (best, node)
    }
}
#if !canImport(Darwin)
extension Dropping {
    static func heard(_ id: Int32, _ v: Windows.Values) -> Int32 {
        let at = WinBacking.place(id, v.number("x") ?? 0, v.number("y") ?? 0)
        if let x = v.number("sx"), let y = v.number("sy") { NSEvent.mouseLocation = Desk.now.points(CGPoint(x: x, y: y)) }
        return heard(at?.0, v.text("kind") ?? "leave", at?.1 ?? .zero, v)
    }
}
#endif
