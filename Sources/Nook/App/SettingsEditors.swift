import NookCore
import SwiftUI

/// A way back from anything changed on the settings page, whatever changed it.
@Observable
final class LookUndo {
    private(set) var steps: [[String: AnyHashable]] = []
    @ObservationIgnored private var now: [String: AnyHashable] = [:]
    @ObservationIgnored private var work: DispatchWorkItem?

    private static var keys: [String] {
        SettingsPage.Part.allCases.flatMap(\.keys) + [Pref.notchScale, Pref.speakSchedule, Pref.wisdomSchedule] + Hotkeys.bindings.map(\.key)
    }
    private static func snapshot() -> [String: AnyHashable] {
        keys.reduce(into: [:]) { all, key in all[key] = UserDefaults.standard.object(forKey: key) as? AnyHashable }
    }

    func begin() { work?.cancel(); work = nil; now = Self.snapshot(); steps = [] }
    /// Something was set. One slide of a slider is one step.
    func changed() {
        work?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    private func settle() {
        work?.cancel(); work = nil
        let new = Self.snapshot()
        guard new != now else { return }
        steps = steps.suffix(39) + [now]
        now = new
    }
    func undo() {
        settle()
        guard let last = steps.popLast() else { return }
        let d = UserDefaults.standard
        for key in Set(last.keys).union(now.keys) where last[key] != now[key] {
            if let value = last[key] { d.set(value.base, forKey: key) } else { d.removeObject(forKey: key) }
        }
        let model = AppModel.shared
        (model.tool("speak") as? SpeakTool)?.setSchedule(Pref.bool(Pref.speakSchedule))
        (model.tool("wisdom") as? WisdomTool)?.setSchedule(Pref.bool(Pref.wisdomSchedule))
        model.notch.resize(to: Pref.double(Pref.notchScale), live: false)
        now = Self.snapshot()
        Haptic.tick(major: false)
    }
}

/// The parts of Settings you change by hand and see change: each keeps its own keys, for Undo and Reset.
enum SettingsPage {
    static let width: CGFloat = 632

    enum Part: String, CaseIterable {
        case home, tools, camera, look, opening
        var keys: [String] {
            switch self {
            case .home: [Pref.notchGrid, Pref.notchRows, Pref.notchHome, Pref.notchHomeSizes, Pref.notchHomeHeight]
            case .tools: Strip.keys + [Pref.notchStripSize]
            case .camera: [Pref.notchActivity, Pref.liveKinds, Pref.liveShape, Pref.liveDial, Pref.liveMorph, Pref.liveSize, Pref.liveColour, Pref.liveSide, Pref.liveSides, Pref.notchPlace, Pref.liveTimers, Pref.livePicks, Pref.liveSkips, Pref.liveCharge, Pref.liveWords, Pref.liveLead, Pref.notchLevels]
            case .look: [Pref.notchNumbers, Pref.notchCalendar, Pref.notchWeight, Pref.notchGlass, Pref.notchTiles, Pref.notchCorners, Pref.notchLooks, Pref.motion, Pref.accent]
            case .opening: [Pref.notchOpen, Pref.notchStart, Pref.notchOpening, Pref.notchOpenSpeed, Pref.notchCloseSpeed, Pref.notchHoverDelay, Pref.notchLeaveDelay, Pref.notchLeaveDistance, Pref.notchSwipeClose, Pref.notchType, Pref.island, Pref.islandShape, Pref.islandPosition, Pref.islandLocked, Pref.islandMotion, Pref.preferIsland, "float.edgeDrop"]
            }
        }
        func reset() {
            withAnimation(Motion.layout) {
                keys.filter { $0 != Pref.notchLooks }.forEach(UserDefaults.standard.removeObject)
                if self == .look { AppModel.shared.notch.resize(to: 1, live: false) }
            }
        }
    }
}

// MARK: Parts

/// A name, its control, and what it is set to.
struct EditRow<C: View>: View {
    let title: String
    var value: String?
    @ViewBuilder let control: C
    init(_ title: String, _ value: String? = nil, @ViewBuilder control: () -> C) { (self.title, self.value, self.control) = (title, value, control()) }
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(width: 98, alignment: .leading)
            control.frame(maxWidth: .infinity)
            if let value { Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.78)).frame(width: 42, alignment: .trailing) }
        }
        .frame(height: 35)
    }
}

/// One of a fixed set, kept as text.
private struct Pick<C: Choice>: View {
    @AppStorage private var raw: String
    init(_ key: String, _ type: C.Type) { _raw = AppStorage(wrappedValue: C.allCases[0].rawValue, key) }
    var body: some View {
        LensPicker(options: C.allCases.map { ($0.rawValue, $0.label) }, selection: Binding(get: { raw }, set: { raw = $0 ?? raw }))
    }
}

/// Something not in use, to drag in or click.
private struct Chip: View {
    let label: String, symbol: String
    var body: some View {
        HStack(spacing: 6) {
            Glyph(symbol).font(.system(size: 12, weight: .semibold))
            Text(label).font(.system(size: 12, weight: .semibold))
            Image(systemName: "plus").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 11).frame(height: 30)
        .background(.white.opacity(0.12), in: .capsule)
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1) }
}

// MARK: Home

/// Home itself, smaller: drag its tiles anywhere, pull their edges or corner, add the ones below.
struct ArrangeHome: View {
    let state: NotchController.State
    @AppStorage(Pref.notchGrid) private var saved = ""
    @AppStorage(Pref.notchRows) private var tall = 0.0
    @State private var board = Arranging()
    @State private var from: (tile: HomeGrid.Tile, zoom: CGFloat)?
    @State private var picked: String?
    private static let stage: CGFloat = 192

    private var tiles: [HomeGrid.Tile] { HomeBoard.tiles }
    private var rows: Int { HomeBoard.rows }
    private var spare: [HomeTile] { let there = Set(tiles.map(\.id)); return HomeTile.allCases.filter { !there.contains($0.rawValue) } }
    private func zoom(_ size: CGSize) -> CGFloat { min(0.8, (SettingsPage.width - 28) / size.width, (Self.stage - 20) / size.height) }

    var body: some View {
        let _ = (state.arranged, saved, tall)
        let tiles = tiles, size = HomeBoard.size(tiles, rows: rows), zoom = zoom(size)
        VStack(alignment: .leading, spacing: 8) {
            HomeBoard(tiles: tiles, rows: rows, room: zoom * size.width)
                .environment(\.previewing, true)
                .frame(width: SettingsPage.width, height: Self.stage)
                .background(.white.opacity(0.05), in: .rect(cornerRadius: 20, style: .continuous))
            sizes.frame(width: SettingsPage.width, height: 35)
            EditRow("Home’s height", "\(rows)") {
                LineSlider(name: "Height of Home", value: Binding(get: { Double(rows) }, set: { tall = $0 }), range: Double(HomeGrid.rows.lowerBound)...Double(HomeGrid.rows.upperBound), detents: HomeGrid.rows.count - 1)
            }
            Wrap { ForEach(spare) { Chip(label: $0.label, symbol: $0.symbol).modifier(Arrangeable(id: $0.rawValue, removable: false)).transition(.blurFade) } }
                .frame(width: SettingsPage.width, height: 66, alignment: .topLeading)
        }
        .animation(Motion.layout, value: saved)
        .animation(Motion.layout, value: tall)
        .arranges(board, moved: move, pulled: pull) { id in if let tile = HomeTile(rawValue: id) { Chip(label: tile.label, symbol: tile.symbol).background(.black.opacity(0.7), in: .capsule) } }
        .onAppear {
            board.resizesBothWays = true
            board.tap = { id in
                if HomeBoard.tiles.contains(where: { $0.id == id }) { withAnimation(Motion.page) { picked = id } } else if let tile = HomeTile(rawValue: id) { turnOn(tile); save(HomeGrid.add(tile.usual, to: HomeBoard.tiles, rows: HomeBoard.rows)); picked = id }
            }
            board.remove = { id in remove(id) }
            board.name = { HomeTile(rawValue: $0)?.label ?? $0 }
            board.nudge = { id, by in
                let now = HomeBoard.tiles
                if let i = now.firstIndex(where: { $0.id == id }), now.indices.contains(i + by) { var new = now; new.swapAt(i, i + by); save(new) }
            }
            board.resizable = { id in HomeBoard.tiles.contains { $0.id == id } }
        }
        .onChange(of: zoom, initial: true) { board.zoom = zoom }
    }

    /// The tile you clicked, in sizes ready to use.
    @ViewBuilder private var sizes: some View {
        if let picked, let tile = HomeTile(rawValue: picked), let now = tiles.first(where: { $0.id == picked }) {
            HStack(spacing: 12) {
                Text(tile.label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).frame(width: 98, alignment: .leading)
                LensPicker(options: TileSizing.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { TileSizing.allCases.first { $0.size(of: tile) == (now.wide, now.tall) } }, set: { if let s = $0?.size(of: tile) { set(picked, s.wide, s.tall) } }))
                Text("\(now.wide) × \(now.tall)").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.78)).frame(width: 42, alignment: .trailing).contentTransition(.numericText())
            }
            .transition(.blurFade)
        } else {
            Hint("Drag a tile to move it. Pull its edges or corner to make it any size, or click it for ready-made sizes.").frame(maxWidth: .infinity, alignment: .leading).transition(.blurFade)
        }
    }

    private func move(_ id: String, _ p: CGPoint) {
        guard let tile = HomeTile(rawValue: id) else { return }
        guard p.y < Self.stage + 6 else { return remove(id) }
        let now = tiles, here = now.first { $0.id == id }
        let size = HomeBoard.size(now, rows: rows), zoom = zoom(size), square = CGFloat(HomeGrid.step) * zoom
        let held = here ?? tile.usual
        // From the row of spares it comes in by its middle.
        let grip = here == nil ? CGSize(width: HomeGrid.length(held.wide) * zoom / 2, height: HomeGrid.length(min(rows, held.tall)) * zoom / 2) : board.grip
        let x = (SettingsPage.width - size.width * zoom) / 2, y = (Self.stage - size.height * zoom) / 2
        if here == nil { turnOn(tile) }
        save(HomeGrid.put(held, column: (p.x - grip.width - x) / square, row: (p.y - grip.height - y) / square, in: now, rows: rows))
        if picked != id { withAnimation(Motion.page) { picked = id } }
    }

    private func pull(_ id: String, _ travel: CGSize, _ starts: Bool) {
        if starts { from = tiles.first { $0.id == id }.map { ($0, board.zoom) }; withAnimation(Motion.page) { picked = id } }
        guard let from, let edge = board.edge else { return }
        let square = CGFloat(HomeGrid.step) * from.zoom
        // The board is centred, so a point of travel sideways is up to two of width.
        let wide = edge == .foot ? from.tile.wide : from.tile.wide + Int((travel.width * 1.6 / square).rounded())
        let tall = edge == .side ? from.tile.tall : from.tile.tall + Int((travel.height / square).rounded())
        set(id, wide, tall)
    }

    private func set(_ id: String, _ wide: Int, _ tall: Int) {
        var new = tiles
        guard let i = new.firstIndex(where: { $0.id == id }) else { return }
        new[i].wide = min(HomeGrid.widest, max(HomeGrid.least, wide))
        new[i].tall = min(rows, max(HomeGrid.least, tall))
        new[i].row = min(rows - new[i].tall, new[i].row)
        save(new)
    }
    private func turnOn(_ tile: HomeTile) { if let tool = tile.tool, !Strip.isOn(tool) { Strip.set(tool, true) } }
    private func remove(_ id: String) {
        let now = tiles
        if now.count > 1 { save(now.filter { $0.id != id }) }
        if picked == id { picked = nil }
    }
    private func save(_ new: [HomeGrid.Tile]) {
        let words = HomeGrid.text(new)
        guard words != HomeGrid.text(tiles) else { return }
        Haptic.tick(major: false)
        withAnimation(Motion.layout) { saved = words }
    }
}

// MARK: Tools

/// The strip under the notch: which tools are in it, and in what order.
struct ArrangeTools: View {
    let state: NotchController.State
    @AppStorage(Pref.notchStripSize) private var size = 34.0
    @AppStorage(Pref.notchStripNames) private var named = true
    @State private var board = Arranging()
    private static let stage: CGFloat = 84

    var body: some View {
        let _ = state.arranged
        let shown = Strip.shown, wide = min(62, (SettingsPage.width - 28) / CGFloat(max(1, shown.count)) - 4)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(shown, id: \.self) { id in face(id, wide).modifier(Arrangeable(id: id)).help(ToolCard.name(id)).transition(.blurFade) }
                if shown.isEmpty { Hint("Nothing here. Type a tool’s name to open it.") }
            }
            .frame(width: SettingsPage.width, height: Self.stage)
            .background(.white.opacity(0.05), in: .rect(cornerRadius: 20, style: .continuous))
            Hint("Drag to rearrange, or drag one off. Everything you leave out still opens when you type its name.").frame(height: 24)
            EditRow("Icon size", "\(Int(size.rounded()))") {
                HStack(spacing: 16) {
                    LineSlider(name: "Icon size", value: $size, range: 28...46, detents: 18)
                    Toggle(isOn: $named) { Text("Names") }.toggleStyle(HoodSwitch()).fixedSize()
                }
            }
        }
        .animation(Motion.layout, value: shown)
        .arranges(board, moved: move) { id in face(id, wide).background(.black.opacity(0.7), in: .rect(cornerRadius: 14, style: .continuous)) }
        .onAppear {
            board.tap = { AppModel.shared.settings.show($0) }
            board.remove = { id in withAnimation(Motion.layout) { Strip.drop(id) } }
            board.name = { ToolCard.name($0) }
            board.nudge = { id, by in if let i = Strip.shown.firstIndex(of: id) { withAnimation(Motion.layout) { Strip.put(id, at: i + by) } } }
        }
    }

    private func face(_ id: String, _ wide: CGFloat) -> some View {
        VStack(spacing: 4) {
            Glyph(ToolCard.symbol(id)).font(.system(size: 17, weight: .medium)).frame(height: 22)
            if named { Text(NotchController.made(id)?.name ?? id).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .frame(width: wide, height: 56)
        .background(.white.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func move(_ id: String, _ p: CGPoint) {
        guard p.y < Self.stage + 8 else { if Strip.shown.contains(id) { Haptic.tick(major: false); withAnimation(Motion.layout) { Strip.drop(id) } }; return }
        // All in one row, so only how far along matters.
        let slot = Strip.shown.filter { $0 != id }.count { board.frame($0).map { $0.midX < p.x } == true }
        guard slot != Strip.shown.firstIndex(of: id) else { return }
        Haptic.tick(major: false)
        withAnimation(Motion.layout) { Strip.put(id, at: slot) }
    }
}

// MARK: When closed

/// What shows by the camera while the notch is closed, drawn as it will be.
struct ClosedSettings: View {
    let state: NotchController.State
    @AppStorage(Pref.notchActivity) private var on = true
    @AppStorage(Pref.liveKinds) private var saved = LiveKind.standard
    @AppStorage(Pref.liveShape) private var shape = LiveShape.dot.rawValue
    @AppStorage(Pref.liveTimers) private var timers = LiveTimers.next.rawValue
    @AppStorage(Pref.notchLevels) private var levels = false
    @State private var board = Arranging()
    @State private var picked = LiveKind.timer
    @State private var looks = false
    @AppStorage(Pref.liveSize) private var size = 1.0
    @AppStorage(Pref.liveColour) private var colour = true
    private static let row: CGFloat = 145

    private var kinds: [LiveKind] { LiveKind.list(saved) }

    var body: some View {
        let off = LiveKind.here.filter { !kinds.contains($0) }
        VStack(alignment: .leading, spacing: 7) {
            LivePreview(kinds: kinds).opacity(on ? 1 : 0.3)
            HStack(spacing: 12) {
                LensPicker(options: [(false, "What shows"), (true, "How it looks")], selection: Binding(get: { looks }, set: { looks = $0 ?? false }))
                Toggle(isOn: $on) { Text(on ? "On" : "Off").frame(width: 24, alignment: .leading) }.toggleStyle(HoodSwitch()).accessibilityLabel("Show these when the notch is closed").help(on ? "Show nothing" : "Show these")
            }
            if looks { style.transition(.blurFade) } else { content(off).transition(.blurFade) }
        }
        .animation(Motion.page, value: looks)
        .animation(Motion.layout, value: saved)
        .animation(Motion.page, value: shape)
        .animation(Motion.page, value: picked)
        .arranges(board, moved: move) { id in if let kind = LiveKind(rawValue: id) { Chip(label: kind.label, symbol: kind.symbol).background(.black.opacity(0.7), in: .capsule) } }
        .onAppear {
            board.tap = { id in
                guard let kind = LiveKind(rawValue: id) else { return }
                if !kinds.contains(kind) { save(kinds + [kind]) }
                picked = kind
            }
            board.name = { LiveKind(rawValue: $0)?.label ?? $0 }
            board.nudge = { id, by in if let i = kinds.firstIndex(where: { $0.rawValue == id }) { save(Arrange.put(id, at: i + by, in: kinds.map(\.rawValue)).compactMap(LiveKind.init)) } }
        }
    }

    @ViewBuilder private func content(_ off: [LiveKind]) -> some View {
        HStack(spacing: 6) {
            ForEach(kinds) { kind in
                HStack(spacing: 6) {
                    Glyph(kind.symbol).font(.system(size: 12, weight: .semibold))
                    if kinds.count < 5 || picked == kind { Text(kind.label).font(.system(size: 12, weight: .semibold)).fixedSize() }
                }
                .foregroundStyle(picked == kind ? .black : .white)
                .padding(.horizontal, 12).frame(height: 32)
                .background(.white.opacity(picked == kind ? 0.92 : 0.14), in: .capsule)
                .modifier(Arrangeable(id: kind.rawValue)).help(kind.label).transition(.blurFade)
            }
        }
        .frame(height: 34)
        option.frame(width: SettingsPage.width, height: 35)
        Hint("Drag to change the order, drag one off to hide it, or add one of these:")
        Wrap {
            ForEach(off) { Chip(label: $0.label, symbol: $0.symbol).modifier(Arrangeable(id: $0.rawValue, removable: false)).transition(.blurFade) }
            if picked == .timer, timers == LiveTimers.chosen.rawValue, kinds.contains(.timer) { Hint("To pick one, open Timer and click the eye beside it.").frame(height: 30) }
            HoodButton(title: levels ? "Volume and brightness is on" : "Volume and brightness", symbol: levels ? "checkmark" : "speaker.wave.2.fill", filled: levels, label: true) { withAnimation(Motion.layout) { levels.toggle() } }
        }
        .frame(width: SettingsPage.width, height: 66, alignment: .topLeading)
    }

    private var style: some View {
        VStack(spacing: 4) {
            EditRow("Show them as") { Pick(Pref.liveShape, LiveShape.self) }
            EditRow("Where") { if shape == LiveShape.notch.rawValue { Pick(Pref.notchPlace, ActivityPlace.self) } else { SidePick() } }
            EditRow("Timers show") { Pick(Pref.liveDial, LiveDial.self) }
            EditRow("They appear") { Pick(Pref.liveMorph, LiveMorph.self) }
            EditRow("Size", "\(Int((size * 100).rounded()))%") {
                HStack(spacing: 16) {
                    LineSlider(name: "Size", value: $size, range: 0.7...1.2, detents: 20)
                    Toggle(isOn: $colour) { Text("Colour") }.toggleStyle(HoodSwitch()).fixedSize()
                }
            }
        }
    }

    /// The chosen kind's one setting.
    @ViewBuilder private var option: some View {
        if kinds.contains(picked) {
            Group {
                switch picked {
                case .timer: EditRow("Which timers") { Pick(Pref.liveTimers, LiveTimers.self) }
                case .charging: EditRow("Show the battery") { Pick(Pref.liveCharge, LiveCharge.self) }
                case .reminder: EditRow("From") { Pick(Pref.liveLead, LiveLead.self) }
                case .word: EditRow("Show a word") { Pick(Pref.liveWords, LiveWords.self) }
                case .music: Hint("Shows while Music or Spotify is playing.")
                case .video: Hint("Shows while a floating video is open.")
                case .event: Hint(UserDefaults.standard.bool(forKey: Pref.planAgenda) ? "Shows what’s next today, as early as reminders do." : "First turn on today’s calendar under Plan.")
                case .sound: Hint("Says where sound plays when headphones connect or leave.")
                case .sharing: Hint("Shows while ClipSync shares the clipboard with your other Mac.")
                case .files: Hint("Shows while there are files in the tray.")
                case .copied: Hint("Says “Copied” for a moment after something joins the clipboard history.")
                case .awake: Hint("Shows while Awake is keeping this Mac from sleeping.")
                case .unread: Hint("The numbers from Messages, WhatsApp and other chat apps that are open. Checked when you switch apps.")
                case .flick: Hint("Shows while Flick is working, listening, or waiting for your answer.")
                case .watched: Hint("Shows while another device sees this Mac’s screen through Tandem. Press it to disconnect them.")
                case .question: Hint("A speaking question you haven’t answered waits here for an hour.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).id(picked).transition(.blurFade)
        } else { Hint("Drag these into the order you want, or pull one off to hide it.").frame(maxWidth: .infinity, alignment: .leading) }
    }

    private func move(_ id: String, _ p: CGPoint) {
        guard let kind = LiveKind(rawValue: id) else { return }
        guard abs(p.y - Self.row) < 26 else { if kinds.contains(kind) { save(kinds.filter { $0 != kind }) }; return }
        let others = kinds.filter { $0 != kind }, slot = others.count { board.frame($0.rawValue).map { $0.midX < p.x } == true }
        save(Arrange.put(id, at: slot, in: others.map(\.rawValue)).compactMap(LiveKind.init))
        picked = kind
    }
    private func save(_ new: [LiveKind]) {
        let words = new.map(\.rawValue).joined(separator: ",")
        guard words != saved else { return }
        Haptic.tick(major: false)
        withAnimation(Motion.layout) { saved = words }
    }
}

/// Moves them all, including any dragged to a side of their own.
private struct SidePick: View {
    @AppStorage(Pref.liveSide) private var side = LiveSide.right.rawValue
    @AppStorage(Pref.liveSides) private var own = ""
    var body: some View {
        LensPicker(options: LiveSide.allCases.map { ($0.rawValue, $0.label) }, selection: Binding(get: { own.isEmpty ? side : nil }, set: { if let new = $0 { own = ""; side = new } }))
    }
}

/// A camera with made-up things beside it.
private struct LivePreview: View {
    let kinds: [LiveKind]
    @AppStorage(Pref.liveShape) private var shape = LiveShape.dot.rawValue
    @AppStorage(Pref.liveSide) private var side = LiveSide.right.rawValue
    @AppStorage(Pref.notchPlace) private var place = ActivityPlace.beside.rawValue
    @AppStorage(Pref.liveTimers) private var timers = LiveTimers.next.rawValue
    @AppStorage(Pref.liveMorph) private var morph = LiveMorph.drip.rawValue
    @AppStorage(Pref.liveSize) private var size = 1.0
    @State private var model = LiveRowModel()
    @State private var began = Date.now
    private static let tall: CGFloat = 78, camera = CGSize(width: 150, height: 32)

    private var items: [LiveItem] {
        kinds.flatMap { kind -> [LiveItem] in
            switch kind {
            case .timer: ([("Tea", 1500.0, 720.0), ("Laundry", 3600, 2400)].prefix(timers == LiveTimers.next.rawValue ? 1 : 2)).map { name, length, left in
                LiveItem(id: "timer" + name, kind: kind, title: name, symbol: "timer", timer: NookTimer(name: name, duration: length, start: began - (length - left))) }
            case .video: [LiveItem(id: "video", kind: kind, title: "Video", text: "Playing", symbol: "pip.fill")]
            case .music: [LiveItem(id: "music", kind: kind, title: "Song", text: "Song name", symbol: "music.note")]
            case .charging: [LiveItem(id: "battery", kind: kind, title: "Charging", text: "63%", symbol: "bolt.fill", level: 0.63)]
            case .reminder: [LiveItem(id: "reminder", kind: kind, title: "Call mum", text: "12 min", symbol: "bell.fill")]
            case .word: [LiveItem(id: "word", kind: kind, title: "ephemeral", text: "ephemeral", symbol: "textformat.abc")]
            case .event: [LiveItem(id: "event", kind: kind, title: "Lunch", text: "25 min", symbol: kind.symbol)]
            case .sound: [LiveItem(id: "sound", kind: kind, title: "Sound plays on AirPods", text: "AirPods", symbol: "airpods.gen3")]
            case .sharing: [LiveItem(id: "sharing", kind: kind, title: "Sharing the clipboard", text: "Sharing", symbol: kind.symbol)]
            case .files: [LiveItem(id: "files", kind: kind, title: "3 files", text: "3 files", symbol: kind.symbol)]
            case .copied: [LiveItem(id: "copied", kind: kind, title: "Copied", text: "Copied", symbol: kind.symbol)]
            case .question: [LiveItem(id: "question", kind: kind, title: "A question", text: "Question", symbol: kind.symbol)]
            case .unread: [LiveItem(id: "unread", kind: kind, title: "3 unread", text: "3", symbol: kind.symbol)]
            case .flick: [LiveItem(id: "flick", kind: kind, title: "Flick", text: "Working", symbol: kind.symbol)]
            case .watched: [LiveItem(id: "watched", kind: kind, title: "Phone can see this screen", text: "Phone", symbol: kind.symbol)]
            case .awake: [LiveItem(id: "awake", kind: kind, title: "Awake", text: "2h", symbol: "cup.and.heat.waves.fill")]
            }
        }
    }

    var body: some View {
        let shape = LiveShape(rawValue: shape) ?? .dot, side = shape == .notch ? .right : LiveSide(rawValue: side) ?? .right
        let all = items, mid = SettingsPage.width / 2, half = Self.camera.width / 2, wings = shape == .notch && place == ActivityPlace.beside.rawValue && !all.isEmpty
        let (near, far) = IslandShelf.wings(all.first), reach = half + (wings ? far : 0)
        let wall = switch side { case .right: CGPoint(x: mid + reach, y: 16); case .left: CGPoint(x: mid - reach, y: 16); case .below: CGPoint(x: mid, y: 32) }
        ZStack(alignment: .top) {
            LiveRowView(model: model, shape: shape == .notch ? .dot : shape, side: side, size: 24 * size, wall: wall, preview: true).id(side)
            WingShape(shown: wings, camera: Self.camera, wing: near, far: far) {
                if let lead = all.first { LiveFace(item: lead, size: 26, wide: false, full: false, preview: true) }
            } right: {
                if let lead = all.first { label(lead).frame(maxWidth: max(0, far - 20)) }
            }
            .animation(Motion.notchOpen, value: wings)
            if shape == .notch, !wings, let lead = all.first {
                HStack(spacing: 6) { LiveFace(item: lead, size: 22, wide: false, full: false, preview: true); label(lead) }
                    .frame(width: Self.camera.width, height: 28).background(.black, in: .rect(bottomLeadingRadius: 12, bottomTrailingRadius: 12)).offset(y: 31).transition(.blurFade)
            }
        }
        .frame(width: SettingsPage.width, height: Self.tall)
        .background(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.2)], startPoint: .top, endPoint: .bottom))
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .onChange(of: kinds.map(\.rawValue).joined() + timers + shape.rawValue + side.rawValue, initial: true) { model.room = side == .left ? 230 : 240; model.show(shape == .notch ? Array(all.dropFirst()) : all) }
        .onChange(of: morph) {
            // Goes in and comes out again, to show how.
            let back = shape == .notch ? Array(all.dropFirst()) : all
            model.show([])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { model.show(back) }
        }
        .accessibilityHidden(true)
    }
    private func label(_ item: LiveItem) -> some View {
        Group { if let timer = item.timer { CountdownLabel(timer: timer, compact: true, preview: true) { _, words in Text(words).monospacedDigit() } } else { Text(item.text) } }
            .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
    }
}

// MARK: Look

/// Everything about how the notch looks, apart from its size: that stays yours between looks.
nonisolated struct NotchLook: Codable, Hashable, Identifiable {
    var name: String
    var numbers = Lettering.plain.rawValue, calendar = Lettering.wide.rawValue, weight = LetterWeight.medium.rawValue
    var glass = 0.7, tiles = 0.10, corners = 1.0
    var id: String { name }

    static let ours = [
        NotchLook(name: "Standard"),
        NotchLook(name: "Soft", numbers: "rounded", calendar: "rounded", glass: 0.6, tiles: 0.14, corners: 1.25),
        NotchLook(name: "Clear", calendar: "plain", weight: "light", glass: 1, tiles: 0.05),
        NotchLook(name: "Classic", numbers: "serif", calendar: "serif", glass: 0.5, tiles: 0.08, corners: 0.6),
        NotchLook(name: "Bold", numbers: "wide", calendar: "wide", weight: "bold", glass: 0.35, tiles: 0.13, corners: 0.8),
    ]
    static func current(_ name: String) -> NotchLook {
        NotchLook(name: name, numbers: Pref.string(Pref.notchNumbers), calendar: Pref.string(Pref.notchCalendar), weight: Pref.string(Pref.notchWeight),
                  glass: Pref.double(Pref.notchGlass), tiles: Pref.double(Pref.notchTiles), corners: Pref.double(Pref.notchCorners))
    }
    func matches(_ o: NotchLook) -> Bool {
        numbers == o.numbers && calendar == o.calendar && weight == o.weight && abs(glass - o.glass) + abs(tiles - o.tiles) + abs(corners - o.corners) < 0.03
    }
    func wear() {
        let d = UserDefaults.standard
        for (key, value) in [(Pref.notchNumbers, numbers), (Pref.notchCalendar, calendar), (Pref.notchWeight, weight)] { d.set(value, forKey: key) }
        for (key, value) in [(Pref.notchGlass, glass), (Pref.notchTiles, tiles), (Pref.notchCorners, corners)] { d.set(value, forKey: key) }
    }
}

struct LookSettings: View {
    let state: NotchController.State
    @AppStorage(Pref.notchNumbers) private var numbers = Lettering.plain.rawValue
    @AppStorage(Pref.notchCalendar) private var calendar = Lettering.wide.rawValue
    @AppStorage(Pref.notchWeight) private var weight = LetterWeight.medium.rawValue
    @AppStorage(Pref.notchGlass) private var glass = 0.7
    @AppStorage(Pref.notchTiles) private var tiles = 0.10
    @AppStorage(Pref.notchCorners) private var corners = 1.0
    @AppStorage(Pref.notchLooks) private var data = Data()

    private var mine: [NotchLook] { (try? JSONDecoder().decode([NotchLook].self, from: data)) ?? [] }

    var body: some View {
        let now = NotchLook(name: "", numbers: numbers, calendar: calendar, weight: weight, glass: glass, tiles: tiles, corners: corners)
        let known = (NotchLook.ours + mine).first { $0.matches(now) }
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(NotchLook.ours) { look($0, on: known == $0) }
                    ForEach(mine) { l in
                        look(l, on: known == l)
                            .contextMenu { Button("Remove \(l.name)", role: .destructive) { keep(mine.filter { $0 != l }) } }
                            .help("Right-click to remove")
                    }
                    if known == nil {
                        HoodButton(title: "Save this look", symbol: "plus", filled: true, label: true) {
                            let n = (1...).first { n in !mine.contains { $0.name == "Mine \(n)" } }!
                            keep(mine + [.current("Mine \(n)")])
                        }
                        .transition(.blurFade)
                    }
                }
            }
            .scrollIndicators(.hidden).frame(height: 44)
            HStack(alignment: .top, spacing: 14) {
                sample.frame(width: 176, height: 280)
                VStack(spacing: 5.8) {
                    EditRow("Numbers") { Pick(Pref.notchNumbers, Lettering.self) }
                    EditRow("Date") { Pick(Pref.notchCalendar, Lettering.self) }
                    EditRow("Weight") { Pick(Pref.notchWeight, LetterWeight.self) }
                    EditRow("Size", "\(Int((state.scale * 100).rounded()))%") { LineSlider(name: "Size", value: Binding(get: { state.scale }, set: { AppModel.shared.notch.resize(to: $0, live: false) }), range: 0.85...1.2, detents: 14) }
                    EditRow("Clear glass", "\(Int((glass * 100).rounded()))%") { LineSlider(name: "Clear glass", value: $glass, range: 0.2...1) }
                    EditRow("Lighter tiles", "\(Int((tiles / 0.24 * 100).rounded()))%") { LineSlider(name: "Lighter tiles", value: $tiles, range: 0...0.24, detents: 24) }
                    EditRow("Round corners", "\(Int((corners * 100).rounded()))%") { LineSlider(name: "Round corners", value: $corners, range: 0.3...1.3, detents: 20) }
                }
            }
        }
        .animation(Motion.page, value: known)
        .animation(Motion.page, value: data)
    }

    private func keep(_ looks: [NotchLook]) { data = (try? JSONEncoder().encode(looks)) ?? Data() }

    private func look(_ l: NotchLook, on: Bool) -> some View {
        Press { withAnimation(Motion.page) { l.wear() } } label: {
            HStack(spacing: 8) {
                let letters = Lettering(rawValue: l.numbers) ?? .plain
                Text("27").font(.system(size: 17, weight: (LetterWeight(rawValue: l.weight) ?? .medium).weight, design: letters.design)).fontWidth(letters == .wide ? .expanded : .standard)
                Text(l.name).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(on ? .black : .white)
            .padding(.horizontal, 13).frame(height: 40)
            .background(.white.opacity(on ? 0.92 : 0.10), in: .rect(cornerRadius: 14 * l.corners, style: .continuous))
        }
        .buttonStyle(SoftPress()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Date.now, format: .dateTime.day()).lettered(54, key: Pref.notchCalendar).contentTransition(.interpolate)
            Text(Date.now, format: .dateTime.weekday(.wide)).titled(14)
            Spacer(minLength: 8)
            Text("25:00").lettered(40).monospacedDigit()
            Text("37%").lettered(30).monospacedDigit().padding(.top, 2)
            LevelLines(value: 0.37).padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .well(radius: 22)
        .animation(Motion.page, value: numbers + calendar + weight)
    }
}

// MARK: Opening

struct OpeningSettings: View {
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.notchOpenSpeed) private var openSpeed = 1.0
    @AppStorage(Pref.notchCloseSpeed) private var closeSpeed = 1.0
    @AppStorage(Pref.notchHoverDelay) private var hoverDelay = 0.08
    @AppStorage(Pref.notchLeaveDelay) private var leaveDelay = 0.12
    @AppStorage(Pref.notchLeaveDistance) private var distance = 20.0
    @AppStorage(Pref.notchSwipeClose) private var swipeClose = true
    @AppStorage(Pref.notchType) private var type = true

    var body: some View {
        VStack(spacing: 2.6) {
            EditRow("Opens with") { LensPicker(options: [("hover", "Pointing or a click"), ("click", "Only a click")], selection: Binding(get: { mode }, set: { mode = $0 ?? mode })) }
            EditRow("Opens on") { Pick(Pref.notchStart, NotchStart.self) }
            EditRow("Movement") { Pick(Pref.notchOpening, NotchOpening.self) }
            EditRow("Opening speed", times(openSpeed)) { LineSlider(name: "Opening speed", value: $openSpeed, range: 0.5...2, detents: 15) }
            EditRow("Closing speed", times(closeSpeed)) { LineSlider(name: "Closing speed", value: $closeSpeed, range: 0.5...2, detents: 15) }
            Group {
                if mode == "hover" { EditRow("Wait to open", seconds(hoverDelay)) { LineSlider(name: "Wait to open", value: $hoverDelay, range: 0...0.5, detents: 25) } }
                else { EditRow("Wait to open") { HStack { Why("Only used when pointing opens it."); Spacer(minLength: 0) } } }
            }
            EditRow("Closes when", distance < 1 ? "You leave it" : "\(Int(distance)) away") { LineSlider(name: "How far the pointer goes before it closes", value: $distance, range: 0...200, detents: 20) }
            EditRow("Wait to close", seconds(leaveDelay)) { LineSlider(name: "Wait to close", value: $leaveDelay, range: 0...1.5, detents: 30) }
            EditRow("Typing") { LensPicker(options: [(true, "As soon as it opens"), (false, "After a click")], selection: Binding(get: { type }, set: { type = $0 ?? true })) }
            EditRow("Swipe up") { LensPicker(options: [(false, "Does nothing"), (true, "Closes the notch")], selection: Binding(get: { swipeClose }, set: { swipeClose = $0 ?? false })) }
            EditRow("Shortcut") { HStack { HoodRecorder(key: Pref.shortcutNotch); Spacer(minLength: 0) } }
        }
        .animation(Motion.page, value: mode)
    }

    private func times(_ v: Double) -> String { String(format: "%.1f×", v) }
    private func seconds(_ v: Double) -> String { v < 0.005 ? "None" : String(format: "%.2fs", v) }
}
