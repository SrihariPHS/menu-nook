import AppKit
import NookCore
import SwiftUI

nonisolated enum NotchStart: String, Choice {
    case home, last
    var label: String { self == .home ? "Home" : "Where I left it" }
}

/// What Home can hold.
nonisolated enum HomeTile: String, Choice {
    case sky, timer, book, next, clipboard, week, music, sites, awake, tray, stats, wisdom

    static let standard = "sky,timer,book,next,clipboard"

    var label: String {
        switch self {
        case .sky: "Date and weather"
        case .next: "To-do"
        case .week: "Next days"
        case .sites: "Websites"
        case .wisdom: "Quote"
        default: rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .sky: "sun.horizon.fill"
        case .timer: "timer"
        case .book: "book.closed.fill"
        case .next: "checklist"
        case .clipboard: "doc.on.clipboard"
        case .week: "calendar"
        case .music: "music.note"
        case .sites: "macwindow.on.rectangle"
        case .awake: "cup.and.saucer.fill"
        case .tray: "tray.fill"
        case .stats: "gauge.with.dots.needle.50percent"
        case .wisdom: "quote.opening"
        }
    }
    /// The size it comes in, in squares.
    var usual: HomeGrid.Tile {
        let (wide, tall) = switch self {
        case .sky: (6, 6)
        case .timer: (9, 6)
        case .book: (5, 6)
        case .next, .clipboard, .week, .wisdom: (7, 3)
        case .music, .sites, .awake, .tray: (7, 2)
        case .stats: (6, 2)
        }
        return HomeGrid.Tile(rawValue, wide: wide, tall: tall)
    }

    /// Its tool is switched on, so there is something to show.
    @MainActor var available: Bool { if self == .wisdom { return Strip.isOn("wisdom") }; return tool.flatMap { AppModel.shared.tool($0)?.showsTile } ?? true }
    /// The tool that has to be on for it.
    var tool: String? { switch self { case .clipboard, .awake, .stats: rawValue; case .sites: "feeds"; default: nil } }
    @MainActor static func shown(_ saved: String) -> [HomeTile] {
        var seen = Set<HomeTile>()
        return Arrange.list(saved).compactMap(HomeTile.init).filter { $0.available && seen.insert($0).inserted }
    }
}

/// Sizes to choose instead of pulling an edge.
nonisolated enum TileSizing: String, CaseIterable {
    case small = "Small", wide = "Wide", tall = "Tall", square = "Square", large = "Large"
    func size(of tile: HomeTile) -> (wide: Int, tall: Int) {
        switch self {
        case .small: (2, 2)
        case .wide: (7, 2)
        case .tall: (3, 6)
        case .square: (4, 4)
        case .large: (max(8, tile.usual.wide), 6)
        }
    }
}

/// A tile for a tool: a press opens its page, and its buttons act at once.
private struct SmallTile<Content: View>: View {
    let page: String, label: String, size: CGSize
    @ViewBuilder let content: Content
    @State private var over = false
    var body: some View {
        content
            .padding(size.width < 80 ? 4 : 12).padding(.vertical, size.height < 80 ? -8 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: size.width < 110 ? .center : .leading)
            .contentShape(.rect)
            .onTapGesture { AppModel.shared.notch.select(page) }
            .well(radius: min(18, size.height * 0.3), lit: over)
            .notchHover { over = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: label) { AppModel.shared.notch.select(page) }
            .help(size.width < 110 ? label : "")
    }
}

/// A sign and a word or two, for a tile with room for nothing else.
private struct Sign: View {
    let symbol: String
    var text: String?
    var body: some View {
        VStack(spacing: 2) {
            Glyph(symbol).font(.system(size: 16, weight: .medium)).frame(height: 19)
            if let text { Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText()) }
        }
    }
}

/// A timer without the dial: two fingers change the minutes, the button starts it.
struct TimerTile: View {
    let tool: TimerTool
    let size: CGSize
    @State private var stop = DialScale.index(of: max(1, Int(((UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double])?.first { $0 >= 60 } ?? 1500) / 60)))
    @State private var travel: CGFloat = 0

    var body: some View {
        let small = size.width < 86 && size.height < 86, tall = size.height > size.width, number = min(34, max(20, min(size.width * 0.34, size.height * 0.5)))
        SmallTile(page: "timer", label: "Timer", size: CGSize(width: tall ? 60 : size.width, height: size.height)) {
            if let timer = tool.soonest {
                let paused = timer.state == .paused
                lay(tall) {
                    CountdownLabel(timer: timer, compact: true, preview: false) { _, words in
                        Text(words).lettered(small ? 16 : min(number, 28)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).opacity(paused ? 0.6 : 1)
                    }
                    if !small {
                        let others = tool.going.count - 1
                        if others > 0, tall || size.width >= 170 { Text("+\(others)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).fixedSize().help("\(others) more running") }
                        if !tall { Spacer(minLength: 0) }
                        HoodButton(title: paused ? "Resume timer" : "Pause timer", symbol: paused ? "play.fill" : "pause.fill", filled: true) { paused ? tool.resume(timer.id) : tool.pause(timer.id) }
                        if size.width >= 190 || size.height >= 150 { HoodButton(title: "End timer", symbol: "stop.fill") { tool.stop(timer.id) } }
                    }
                }
            } else {
                let minutes = DialScale.minutes[stop]
                lay(tall) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(minutes)").lettered(number).monospacedDigit().contentTransition(Motion.moves ? .numericText(value: Double(minutes)) : .opacity)
                        if size.width >= 130 { Text("min").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                    }
                    .fixedSize()
                    if !small {
                        if !tall { Spacer(minLength: 0) }
                        HoodButton(title: "Start \(minutes) minute timer", symbol: "play.fill", filled: true) { tool.add(seconds: Double(minutes) * 60) }
                    }
                }
                .animation(Motion.tick, value: minutes)
            }
        }
        .overlay { ScrollCatcher { scrolled($0) } }
        .pageKeys("home", move: { turn(-$0) }, enter: {
            if let timer = tool.soonest { timer.state == .paused ? tool.resume(timer.id) : tool.pause(timer.id) } else { tool.add(seconds: Double(DialScale.minutes[stop]) * 60) }
            return true
        })
    }

    private func lay<C: View>(_ tall: Bool, @ViewBuilder _ content: () -> C) -> some View {
        (tall ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))) { content() }
    }
    private func turn(_ by: Int) {
        let new = min(DialScale.minutes.count - 1, max(0, stop + by))
        guard new != stop else { return }
        stop = new
        Haptic.tick(major: DialScale.labelled(DialScale.minutes[new]))
    }
    private func scrolled(_ e: NSEvent) {
        guard tool.soonest == nil else { return }
        if e.phase == .began { travel = 0 }
        travel -= abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : -e.scrollingDeltaY
        let by = Int(travel / 14)
        if by != 0 { travel -= CGFloat(by) * 14; turn(by) }
    }
}

/// The last thing you copied, where there is no room to look through the rest.
struct ClipTile: View {
    let tool: ClipboardTool
    let size: CGSize
    var body: some View {
        let clip = tool.history.clips.first
        SmallTile(page: "clipboard", label: "Clipboard", size: size) {
            if size.width < 110 { Sign(symbol: "doc.on.clipboard", text: tool.history.clips.isEmpty ? nil : "\(tool.history.clips.count)") }
            else {
                HStack(spacing: 8) {
                    Glyph(clip?.symbol ?? "doc.on.clipboard").font(.system(size: 14, weight: .medium)).frame(width: 20)
                    Text(clip?.title ?? "Nothing copied yet").font(.system(size: 13, weight: .semibold)).lineLimit(1).privacySensitive()
                }
            }
        }
        .onAppear { tool.check() }
    }
}

/// The next few days at a glance: across if it is wide, down if it is tall.
struct WeekTile: View {
    let weather: Bool
    let size: CGSize
    var body: some View {
        SmallTile(page: "sky", label: "Open the weather", size: size) {
            if weather, let r = WeatherStore.shared.report {
                let days = Array(r.week(at: .now).dropFirst())
                if size.width < 80, size.height < 80 {
                    if let day = days.first { VStack(spacing: 1) { icon(day.code); Text(WeatherStore.degrees(day.high)).font(.system(size: 12, weight: .semibold)).monospacedDigit() } }
                } else if size.height > size.width * 1.1 {
                    VStack(spacing: 0) {
                        ForEach(days.prefix(max(2, Int((size.height - 20) / 27)))) { day in
                            HStack(spacing: 5) {
                                if size.width >= 80 { Text(size.width >= 130 ? r.weekday(day) : String(r.weekday(day).prefix(1))).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1) }
                                icon(day.code)
                                Text(WeatherStore.degrees(day.high)).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().fixedSize()
                            }
                            .frame(maxHeight: .infinity).accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(days.prefix(max(2, Int((size.width - 20) / 46)))) { day in
                            VStack(spacing: size.height < 80 ? 1 : 4) {
                                if size.height >= 80 { Text(r.weekday(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78)) }
                                icon(day.code)
                                Text(WeatherStore.degrees(day.high)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else if size.width < 110 { Sign(symbol: "cloud.sun.fill") }
            else { Text(weather ? "Getting the weather…" : "Choose your city").font(.system(size: 13, weight: .semibold)).lineLimit(2) }
        }
    }
    private func icon(_ code: Int) -> some View {
        Glyph(SkyScene.symbol(code, night: false)).symbolRenderingMode(.multicolor).font(.system(size: 14)).frame(height: 17)
    }
}

struct MusicTile: View {
    let size: CGSize
    @State private var model = MusicModel()
    var body: some View {
        let small = size.width < 110 && size.height < 80, tall = size.height >= 110
        SmallTile(page: "media", label: "Open Music", size: size) {
            if small || size.width < 80 && !tall {
                if model.running { HoodButton(title: model.playing == true ? "Pause" : "Play", symbol: model.symbol) { model.send(.play) } }
                else if model.starting { ProgressView().controlSize(.small) }
                else if model.app.url != nil { HoodButton(title: "Play \(model.app.rawValue)", symbol: "play.fill") { model.playQuietly() } }
                else { MusicIcon(app: model.app, size: 30) }
            } else {
                (tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))) {
                    VStack(alignment: .leading, spacing: 1) {
                        if size.height >= 140 { MusicIcon(app: model.app, size: 30).padding(.bottom, 4) }
                        Text(model.track ?? model.app.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(size.height >= 140 ? 3 : tall ? 2 : 1).contentTransition(.opacity)
                        Text(model.line).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        if model.running {
                            if size.width >= 130, tall { HoodButton(title: "Previous", symbol: "backward.fill") { model.send(.previous) } }
                            HoodButton(title: model.playing == true ? "Pause" : "Play", symbol: model.symbol, filled: tall) { model.send(.play) }
                            if size.width >= 96 { HoodButton(title: "Next", symbol: "forward.fill") { model.send(.next) } }
                        } else if model.starting { ProgressView().controlSize(.small).frame(width: 34, height: 34) }
                        // Plays where you are. Its own window stays away.
                        else if model.app.url != nil { HoodButton(title: "Play \(model.app.rawValue)", symbol: "play.fill", filled: true) { model.playQuietly() } }
                        else { HoodButton(title: model.opens, symbol: "arrow.up.right") { model.open() } }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .animation(Motion.page, value: model.track)
        .animation(Motion.page, value: model.starting)
        .modifier(FollowsMusic(model: model))
    }
}

/// The first sites of Quick View, one press away, in as many rows as fit.
struct SitesTile: View {
    let size: CGSize
    @AppStorage(Pref.feedSites) private var saved = ""
    var body: some View {
        let across = max(1, Int((size.width - 8) / 42)), down = max(1, Int((size.height - 8) / 42)), sites = Array(FeedsTool.sites(saved).prefix(across * down))
        SmallTile(page: "feeds", label: "Websites", size: CGSize(width: 60, height: 100)) {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(Array(stride(from: 0, to: sites.count, by: across)), id: \.self) { start in
                    GridRow {
                        ForEach(sites[start..<min(sites.count, start + across)], id: \.self) { site in
                            Press { FeedsTool.open(site) } label: { SiteMark(site: site, size: 19).frame(maxWidth: .infinity, maxHeight: .infinity) }
                                .buttonStyle(SoftPress(scale: 0.84)).accessibilityLabel(site.name).help(site.name)
                        }
                    }
                }
            }
        }
    }
}

struct AwakeTile: View {
    let tool: AwakeTool
    let size: CGSize
    var body: some View {
        let on = tool.reason != nil, flip = HoodButton(title: on ? "Let it sleep" : "Keep awake", symbol: size.width < 110 && size.height < 80 ? "cup.and.saucer.fill" : "power", filled: on) { withAnimation(Motion.page) { tool.toggle() } }
        SmallTile(page: "awake", label: "Open Awake", size: size) {
            if size.width < 110, size.height < 80 { flip }
            else if size.height >= 80, size.width < 190 {
                VStack(alignment: .leading, spacing: 4) {
                    flip
                    Spacer(minLength: 0)
                    Text(on ? "Staying awake" : "Sleeps as usual").font(.system(size: 13, weight: .semibold)).lineLimit(2).contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 9) {
                    Glyph(on ? "cup.and.heat.waves.fill" : "moon.zzz.fill").font(.system(size: 17, weight: .medium)).frame(width: 24)
                    Text(on ? "Staying awake" : "Sleeps as usual").font(.system(size: 13, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                    Spacer(minLength: 0)
                    flip
                }
            }
        }
    }
}

/// Measured only while it is on screen.
struct StatsTile: View {
    let tool: StatsTool
    let size: CGSize
    @Environment(\.previewing) private var previewing
    var body: some View {
        let s = tool.now, tall = size.height > size.width, fits = Int(tall ? (size.height - 12) / 44 : (size.width - 10) / 52)
        SmallTile(page: "stats", label: "Open Stats", size: size) {
            (tall ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
                number("CPU", s.cpu.total)
                if fits > 1 { number("Memory", s.memory.usedFraction) }
                if fits > 2, s.battery.present { number("Battery", s.battery.percent / 100) }
            }
        }
        // Moving it about is no reason to measure anything.
        .onAppear { if !previewing { tool.panelAppeared() } }
        .onDisappear { if !previewing { tool.panelGone() } }
    }
    private func number(_ name: String, _ value: Double) -> some View {
        VStack(spacing: 0) {
            Text("\(Int((value * 100).rounded()))%").font(.system(size: 16, weight: .semibold)).monospacedDigit()
            Text(name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The line of the day.
struct WisdomTile: View {
    let tool: WisdomTool
    let size: CGSize
    var body: some View {
        SmallTile(page: "wisdom", label: "Open Quotes", size: size) {
            if size.width < 110, size.height < 110 { Sign(symbol: "quote.opening") }
            else if let line = tool.today {
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.text).font(.system(size: size.height >= 140 && size.width >= 180 ? 16 : 13, weight: .medium, design: .serif)).lineLimit(max(2, Int((size.height - 30) / 18))).minimumScaleFactor(0.75)
                    if size.height >= 80 { Text(line.attribution).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).lineLimit(1) }
                }
            }
        }
    }
}
