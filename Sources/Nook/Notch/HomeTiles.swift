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
        case .sites: "Quick View"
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
    /// Stands the full height on its own.
    var tall: Bool { [.sky, .timer, .book].contains(self) }
    var width: Double { self == .sky ? 184 : self == .timer ? 290 : self == .book ? 150 : 232 }
    var widths: ClosedRange<Double> { self == .sky ? 150...300 : self == .timer ? 246...400 : self == .book ? 130...280 : 190...360 }
    var item: HomeGrid.Item {
        HomeGrid.Item(rawValue, tall: tall, least: tall ? 0 : self == .next || self == .clipboard || self == .week || self == .wisdom ? 82 : 52)
    }

    /// Its tool is switched on, so there is something to show.
    @MainActor var available: Bool { tool.flatMap { AppModel.shared.tool($0)?.showsTile } ?? true }
    /// The tool that has to be on for it.
    var tool: String? { switch self { case .clipboard, .awake, .stats: rawValue; case .sites: "feeds"; default: nil } }
    @MainActor static func shown(_ saved: String) -> [HomeTile] {
        var seen = Set<HomeTile>()
        return Arrange.list(saved).compactMap(HomeTile.init).filter { $0.available && seen.insert($0).inserted }
    }
}

/// A small tile: a press opens the page it belongs to, and its buttons act at once.
private struct SmallTile<Content: View>: View {
    let page: String, label: String
    @ViewBuilder let content: Content
    @State private var over = false
    var body: some View {
        content
            .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { AppModel.shared.notch.select(page) }
            .well(radius: 18, lit: over)
            .notchHover { over = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: label) { AppModel.shared.notch.select(page) }
    }
}

/// The next few days at a glance.
struct WeekTile: View {
    let weather: Bool
    var body: some View {
        SmallTile(page: "sky", label: "Open the weather") {
            if weather, let r = WeatherStore.shared.report {
                HStack(spacing: 0) {
                    ForEach(r.week(at: .now).dropFirst().prefix(4)) { day in
                        VStack(spacing: 4) {
                            Text(r.weekday(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
                            Image(systemName: SkyScene.symbol(day.code, night: false)).symbolRenderingMode(.multicolor).font(.system(size: 14)).frame(height: 17)
                            Text(WeatherStore.degrees(day.high)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text(weather ? "Getting the weather…" : "Choose your city").font(.system(size: 13, weight: .semibold))
            }
        }
    }
}

struct MusicTile: View {
    @State private var model = MusicModel()
    var body: some View {
        SmallTile(page: "media", label: "Open Music") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.track ?? model.app.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                    Text(model.line).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if model.running {
                    HoodButton(title: model.playing == true ? "Pause" : "Play", symbol: model.symbol) { model.send(.play) }
                    HoodButton(title: "Next", symbol: "forward.fill") { model.send(.next) }
                } else { HoodButton(title: model.opens, symbol: "arrow.up.right") { model.open() } }
            }
        }
        .animation(Motion.page, value: model.track)
        .modifier(FollowsMusic(model: model))
    }
}

/// The first few sites of Quick View, one press away.
struct SitesTile: View {
    @AppStorage(Pref.feedSites) private var saved = ""
    @AppStorage(Pref.notchHomeSizes) private var sizes = ""
    var body: some View {
        SmallTile(page: "feeds", label: "Open Quick View") {
            let room = Int((Arrange.sizes(sizes)["sites"] ?? HomeTile.sites.width) - 16) / 42
            HStack(spacing: 4) {
                ForEach(FeedsTool.sites(saved).prefix(max(3, room)), id: \.self) { site in
                    Button { FeedsTool.open(site) } label: { SiteMark(site: site, size: 19).frame(maxWidth: .infinity, maxHeight: .infinity) }
                        .buttonStyle(SoftPress(scale: 0.84)).accessibilityLabel(site.name).help(site.name)
                }
            }
            .frame(maxHeight: 44)
        }
    }
}

struct AwakeTile: View {
    let tool: AwakeTool
    var body: some View {
        let on = tool.reason != nil
        SmallTile(page: "awake", label: "Open Awake") {
            HStack(spacing: 9) {
                Image(systemName: on ? "cup.and.heat.waves.fill" : "moon.zzz.fill").font(.system(size: 17, weight: .medium)).frame(width: 24)
                    .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                Text(on ? "Staying awake" : "Sleeps as usual").font(.system(size: 13, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 0)
                HoodButton(title: on ? "Let it sleep" : "Keep awake", symbol: "power", filled: on) { withAnimation(Motion.page) { tool.toggle() } }
            }
        }
    }
}

/// Measured only while it is on screen.
struct StatsTile: View {
    let tool: StatsTool
    var body: some View {
        let s = tool.now
        SmallTile(page: "stats", label: "Open Stats") {
            HStack(spacing: 0) {
                number("CPU", s.cpu.total)
                number("Memory", s.memory.usedFraction)
                if s.battery.present { number("Battery", s.battery.percent / 100) }
            }
        }
        .onAppear { tool.panelAppeared() }
        .onDisappear { tool.panelGone() }
    }
    private func number(_ name: String, _ value: Double) -> some View {
        VStack(spacing: 0) {
            Text("\(Int((value * 100).rounded()))%").font(.system(size: 16, weight: .semibold)).monospacedDigit()
            Text(name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The line of the day.
struct WisdomTile: View {
    let tool: WisdomTool
    var body: some View {
        SmallTile(page: "wisdom", label: "Open Wisdom") {
            if let line = tool.today {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.text).font(.system(size: 13, weight: .medium, design: .serif)).lineLimit(3).minimumScaleFactor(0.8)
                    Text(line.attribution).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
            }
        }
    }
}
