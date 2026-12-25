import NookCore
import SwiftUI

/// Something being moved by hand, and where everything it can move among is.
@Observable
final class Arranging {
    nonisolated static let space = "arranging"
    private(set) var held: String?
    fileprivate(set) var at = CGPoint.zero
    @ObservationIgnored fileprivate var places: [String: (rect: CGRect, by: UUID)] = [:]
    @ObservationIgnored private var refused = false
    @ObservationIgnored private var acted = CGPoint.zero
    /// What a click on one does, what its corner button does, and whether its right edge can be pulled.
    @ObservationIgnored var tap: ((String) -> Void)?
    @ObservationIgnored var remove: ((String) -> Void)?
    @ObservationIgnored var name: ((String) -> String)?
    @ObservationIgnored var nudge: ((String, Int) -> Void)?
    var resizable: ((String) -> Bool)?
    /// Its bottom edge and corner too.
    var resizesBothWays = false
    /// Where in the thing it was taken hold of.
    @ObservationIgnored private(set) var grip = CGSize.zero
    /// How small the things are drawn, so their handles stay the size of a fingertip.
    var zoom: CGFloat = 1
    enum Edge { case side, foot, corner }
    /// Which edge is in hand, when it is one and not the whole thing.
    private(set) var edge: Edge?
    /// The thing whose edge is in hand.
    var pulling: String? { edge == nil ? nil : held }

    func frame(_ id: String) -> CGRect? { places[id]?.rect }
    private func under(_ p: CGPoint) -> (String, Edge?)? {
        guard let (id, place) = places.first(where: { $0.value.rect.insetBy(dx: -2, dy: -2).contains(p) }) else { return nil }
        guard resizable?(id) == true else { return (id, nil) }
        let r = place.rect, side = p.x > r.maxX - min(12, r.width * 0.3), foot = resizesBothWays && p.y > r.maxY - min(12, r.height * 0.3)
        let corner = resizesBothWays && p.x > r.maxX - 18 && p.y > r.maxY - 18 && min(r.width, r.height) > 44
        return (id, corner || side && foot ? .corner : side ? .side : foot ? .foot : nil)
    }

    fileprivate func drag(_ v: DragGesture.Value, moved: (String, CGPoint) -> Void, pulled: (String, CGSize, Bool) -> Void) {
        let starts = held == nil
        if starts {
            guard !refused else { return }
            guard let (id, edge) = under(v.startLocation) else { refused = true; return }
            let r = places[id]?.rect ?? .zero
            grip = CGSize(width: v.startLocation.x - r.minX, height: v.startLocation.y - r.minY)
            self.edge = edge
            Haptic.tick(major: true)
            (at, acted) = (v.location, v.startLocation)
            withAnimation(Motion.hover) { held = id }
        }
        at = v.location
        if let pulling { return pulled(pulling, v.translation, starts) }
        // Things shift as it passes them; a little travel between moves keeps them from flickering.
        guard let held, hypot(at.x - acted.x, at.y - acted.y) > 5 else { return }
        acted = at
        moved(held, at)
    }
    fileprivate func drop() { refused = false; if held != nil { withAnimation(Motion.rebound) { held = nil; edge = nil } } }
}

/// One of the things that can be moved.
struct Arrangeable: ViewModifier {
    let id: String
    var on = true
    var removable = true
    @Environment(Arranging.self) private var board: Arranging?
    @State private var me = UUID()
    @State private var over = false

    func body(content: Content) -> some View {
        if on, let board {
            content
                .allowsHitTesting(false)
                .overlay {
                    Color.clear.contentShape(.rect).onTapGesture { board.tap?(id) }
                }
                .opacity(board.held == id && board.edge == nil ? 0.22 : 1)
                .overlay(alignment: .trailing) {
                    if board.resizable?(id) == true, !board.resizesBothWays || over || board.pulling == id {
                        Capsule().fill(.white.opacity(over || board.pulling == id ? 0.95 : 0.5)).frame(width: 4 / board.zoom, height: 30 / board.zoom)
                            .frame(width: 12 / board.zoom).frame(maxHeight: .infinity).contentShape(.rect)
                            .pointerStyle(.frameResize(position: .trailing)).help("Drag to change its width")
                    }
                }
                .overlay(alignment: .bottom) {
                    if board.resizesBothWays, over || board.pulling == id {
                        Capsule().fill(.white.opacity(0.95)).frame(width: 30 / board.zoom, height: 4 / board.zoom)
                            .frame(height: 12 / board.zoom).contentShape(.rect)
                            .pointerStyle(.frameResize(position: .bottom)).help("Drag to change its height")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if board.resizesBothWays, over || board.pulling == id {
                        Circle().fill(.white).frame(width: 9 / board.zoom, height: 9 / board.zoom).padding(3 / board.zoom).contentShape(.rect)
                            .pointerStyle(.frameResize(position: .bottomTrailing)).help("Drag to change its size")
                    }
                }
                .overlay(alignment: .topLeading) {
                    if removable, board.remove != nil, board.held == nil {
                        Press { board.remove?(id) } label: {
                            Image(systemName: "minus").font(.system(size: 10 / board.zoom, weight: .bold)).foregroundStyle(.black)
                                .frame(width: 18 / board.zoom, height: 18 / board.zoom).background(.white.opacity(0.92), in: .circle)
                                .padding(5 / board.zoom).contentShape(.rect)
                        }
                        .buttonStyle(SoftPress(scale: 0.8)).help("Remove")
                        .offset(x: -12 / board.zoom, y: -12 / board.zoom)
                        .accessibilityHidden(true)
                    }
                }
                .notchHover { over = $0 }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Arranging.space)) }) { board.places[id] = ($0, me) }
                .onDisappear { if board.places[id]?.by == me { board.places[id] = nil } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(board.name?(id) ?? id)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { board.tap?(id) }
                .accessibilityAction(named: "Move earlier") { board.nudge?(id, -1) }
                .accessibilityAction(named: "Move later") { board.nudge?(id, 1) }
                .accessibilityAction(named: "Remove") { board.remove?(id) }
        } else { content }
    }
}

extension View {
    /// Makes this the place things are moved about in. The drag belongs to the whole place, so it
    /// carries on when what you hold changes row.
    func arranges<Ghost: View>(_ board: Arranging, moved: @escaping (String, CGPoint) -> Void,
                               pulled: @escaping (String, CGSize, Bool) -> Void = { _, _, _ in }, @ViewBuilder ghost: @escaping (String) -> Ghost) -> some View {
        environment(board)
            .contentShape(.rect)
            // Alongside, so a slider in the same place still has its own drag.
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Arranging.space))
                .onChanged { board.drag($0, moved: moved, pulled: pulled) }
                .onEnded { _ in if board.held != nil { Haptic.tick(major: false) }; board.drop() })
            .overlay(alignment: .topLeading) {
                // On its own, so following the pointer redraws this and nothing else.
                InHand(board: board, ghost: ghost)
            }
            .coordinateSpace(.named(Arranging.space))
            .onDisappear { board.drop() }
    }
}

private struct InHand<Ghost: View>: View {
    let board: Arranging
    let ghost: (String) -> Ghost
    var body: some View {
        if let id = board.held, board.pulling == nil {
            ghost(id).fixedSize().scaleEffect(Motion.moves ? 1.12 : 1).position(board.at).allowsHitTesting(false).transition(.blurFade)
        }
    }
}

/// Puts its views in rows, going to the next when one is full.
struct Wrap: Layout {
    var gap: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let wide = proposal.width ?? .infinity, spots = place(subviews, wide)
        return CGSize(width: proposal.width ?? spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, bounds.width)) { view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .unspecified) }
    }
    private func place(_ views: Subviews, _ wide: CGFloat) -> [CGRect] {
        var at = CGPoint.zero, tall: CGFloat = 0
        return views.map { view in
            let size = view.sizeThatFits(.unspecified)
            if at.x > 0, at.x + size.width > wide { at = CGPoint(x: 0, y: at.y + tall + gap); tall = 0 }
            defer { at.x += size.width + gap; tall = max(tall, size.height) }
            return CGRect(origin: at, size: size)
        }
    }
}

/// Your tools: which are on, and which of those stand in the strip under the notch. Everything that
/// is on can always be reached from All tools, so the strip only needs the few used every day.
enum Strip {
    #if PORT
    static let all = ["timer", "book", "plan", "clipboard", "tray", "float", "media", "feeds", "inbox",
                      "awake", "stats", "mirror", "speak", "wisdom", "flick", "minicast", "clean"]
    #else
    static let all = ["timer", "book", "plan", "clipboard", "tray", "float", "media", "feeds", "inbox",
                      "awake", "stats", "mirror", "speak", "wisdom", "flick", "minicast", "clean", "menubar"]
    #endif
    static let usual = ["timer", "plan", "clipboard", "book", "media"]
    /// They need an app of their own, and are set up under Connected apps.
    static let connected = ["flick", "minicast"]
    /// More than this and it is a wall of icons again.
    static let most = 12
    /// Off means off: these stop working as well as leaving.
    private static let switches = ["speak": Pref.speakShow, "wisdom": Pref.wisdomShow, "clipboard": Pref.clipboardShow, "float": Pref.floatShow, "feeds": Pref.feedsShow, "inbox": Pref.inboxShow, "awake": Pref.awakeShow,
                                   "stats": Pref.statsShow, "mirror": Pref.mirrorShow, "minicast": Pref.miniCastShow, "flick": Pref.flickShow, "clean": Pref.cleanShow, "menubar": Pref.menuBarHide]
    static var keys: [String] { [Pref.notchStripPicks, Pref.notchStripHidden, Pref.notchStripNames] + switches.values.filter { $0 != Pref.menuBarHide }.sorted() }

    static var named: Bool { Pref.bool(Pref.notchStripNames) }
    static var side: CGFloat { min(46, max(28, CGFloat(Pref.double(Pref.notchStripSize)))) }
    /// One place in the strip, with its name under it or without.
    static var place: CGSize { named ? CGSize(width: max(side + 8, 60), height: side + 13) : CGSize(width: side, height: side) }

    /// What you chose for the strip, whether or not each one is on.
    static var picks: [String] {
        let saved = Pref.string(Pref.notchStripPicks)
        if !saved.isEmpty { return Arrange.list(saved == "none" ? "" : saved).filter(all.contains) }
        // Arranged before All tools existed: the start of that order.
        let old = Arrange.list(Pref.string(Pref.notchStrip)).filter(all.contains)
        return old.isEmpty ? usual + connected.filter(isOn) : Array(old.filter(isOn).prefix(9))
    }
    static var shown: [String] { picks.filter(isOn) }
    private static func save(_ new: [String]) { UserDefaults.standard.set(new.isEmpty ? "none" : new.joined(separator: ","), forKey: Pref.notchStripPicks) }

    /// Until 2.0, Speak and Quotes were on unless put away. Now they are off until wanted, and someone who had chosen when they come
    /// has said so already.
    static func carryOver() {
        let d = UserDefaults.standard, away = Arrange.list(Pref.string(Pref.notchStripHidden))
        for (id, show, often) in [("speak", Pref.speakShow, Pref.speakSchedule), ("wisdom", Pref.wisdomShow, Pref.wisdomSchedule)] where d.object(forKey: show) == nil && Pref.bool(often) && !away.contains(id) { d.set(true, forKey: show) }
    }

    static func isOn(_ id: String) -> Bool { switches[id].map(Pref.bool) ?? !Arrange.list(Pref.string(Pref.notchStripHidden)).contains(id) }
    /// Can be opened. A tool with no switch of its own still answers its shortcut when it is off.
    static func reachable(_ id: String) -> Bool { switches[id].map(Pref.bool) ?? all.contains(id) }

    /// Puts a tool in the strip, at a place among the ones you can see there.
    static func put(_ id: String, at slot: Int) {
        let seen = shown.filter { $0 != id }, rest = picks.filter { $0 != id }
        let at = slot < seen.count ? rest.firstIndex(of: seen[max(0, slot)])! : seen.last.flatMap { rest.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        save(Arrange.put(id, at: at, in: rest))
    }
    static func add(_ id: String) { if !shown.contains(id) { put(id, at: shown.count) } }
    /// Out of the strip. It stays on, in All tools.
    static func drop(_ id: String) { if picks.contains(id) { save(picks.filter { $0 != id }) } }

    static func set(_ id: String, _ on: Bool) {
        guard isOn(id) != on else { return }
        let d = UserDefaults.standard
        // Chosen by hand from here on, whatever ClipSync did with it.
        if id == "clipboard" { d.set(false, forKey: Pref.syncClipboard) }
        // You asked for these by connecting them, so they come where you can see them.
        if on, connected.contains(id) { save(picks.filter { $0 != id } + [id]) }
        if let key = switches[id] { d.set(on, forKey: key) } else {
            let hidden = Arrange.list(Pref.string(Pref.notchStripHidden)).filter { $0 != id }
            d.set((on ? hidden : hidden + [id]).joined(separator: ","), forKey: Pref.notchStripHidden)
        }
        // A tool you took away shouldn't still interrupt. Put back, it goes back to how it was.
        let paused = "notch.paused." + id, model = AppModel.shared
        func schedule(_ was: Bool, _ set: (Bool) -> Void) {
            if !on { d.set(was, forKey: paused); set(false) } else if d.bool(forKey: paused) { d.removeObject(forKey: paused); set(true) }
        }
        // Newer than the list you may have saved.
        for (tool, kind) in [("flick", LiveKind.flick), ("minicast", .watched)] where id == tool && on && !LiveKind.list().contains(kind) {
            d.set((LiveKind.list() + [kind]).map(\.rawValue).joined(separator: ","), forKey: Pref.liveKinds)
        }
        if id == "speak", let tool = model.tool(id) as? SpeakTool { schedule(Pref.bool(Pref.speakSchedule), tool.setSchedule) }
        if id == "wisdom", let tool = model.tool(id) as? WisdomTool { schedule(Pref.bool(Pref.wisdomSchedule), tool.setSchedule) }
    }

    /// Every tool can have a shortcut. Some had one before, under their own name.
    static func shortcut(_ id: String) -> String { id == "feeds" ? Pref.shortcutX : "shortcut." + id }
    static func shortcutDoes(_ id: String) -> String {
        switch id {
        case "book": "opens or closes the book"
        case "timer", "plan": "opens it, ready to type"
        case "speak": "asks a question now"
        case "wisdom": "shows a quote now"
        case "awake": "keeps the Mac awake, or lets it sleep"
        case "feeds": "shows or hides your first site"
        case "float": "shows or hides the windows"
        case "menubar": "shows or hides the icons"
        default: "opens or closes it"
        }
    }

    static func blurb(_ id: String) -> String {
        switch id {
        case "timer": "Set one with the dial, by typing “25m tea”, or by pulling down from the camera."
        case "book": "Reads PDFs and keeps your page."
        case "plan": "To-dos, notes and reminders."
        case "clipboard": "Everything you copy, to search and copy again. Off, it stops keeping copies."
        case "tray": "Holds files you drop on the notch, and can keep the same ones on your phone and other computers."
        case "float": "Plays videos and links in a small window that stays on top."
        case "media": "Play, pause and skip in Music or Spotify."
        case "feeds": "Instagram, WhatsApp, YouTube and any other site in a quick window."
        case "inbox": "Write to your people, see what’s unread, and read new mail."
        case "awake": "Keeps this Mac from sleeping for as long as you say."
        case "stats": "CPU, memory, battery and more. Measured only while you look."
        case "mirror": "See yourself before a call. The camera runs only while it’s open."
        case "speak": "Asks a question now and then to answer out loud. Off, it stops asking."
        case "wisdom": "Shows a quote now and then. Off, it stops appearing."
        case "flick": "Control this Mac by talking or typing. Needs the separate Flick app."
        case "minicast": "See and use your other computers here, and this Mac from them or your phone."
        case "menubar": "Hides other apps’ menu bar icons until you want them."
        case "clean": "Locks the keyboard for a minute so you can wipe it."
        default: ""
        }
    }
}
