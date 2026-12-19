import AppKit
import NookCore
import SwiftUI

/// Home: whatever you put there, wherever and at whatever size you like.
struct HomePage: View {
    let state: NotchController.State
    @AppStorage(Pref.notchGrid) private var saved = ""
    @AppStorage(Pref.notchRows) private var rows = 0.0

    var body: some View {
        let _ = (saved, rows)
        HomeBoard(tiles: HomeBoard.tiles, rows: HomeBoard.rows, room: HomeBoard.room(state))
    }
}

/// The tiles laid out, for Home and for arranging it. It shrinks to fit rather than run off.
struct HomeBoard: View {
    let tiles: [HomeGrid.Tile]
    let rows: Int
    let room: CGFloat
    @Environment(\.previewing) private var previewing

    /// What Home holds, leaving out tools that are switched off.
    static var tiles: [HomeGrid.Tile] {
        let saved = HomeGrid.tiles(Pref.string(Pref.notchGrid)).filter { HomeTile(rawValue: $0.id)?.available == true }
        guard saved.isEmpty else { return saved }
        let before = HomeGrid.carried(HomeTile.shown(Pref.string(Pref.notchHome)).map(\.rawValue), widths: Arrange.sizes(Pref.string(Pref.notchHomeSizes)), rows: rows) { HomeTile(rawValue: $0)?.usual }
        return before.isEmpty ? [HomeTile.sky.usual] : before
    }
    static var rows: Int {
        let saved = Int(Pref.double(Pref.notchRows))
        return min(HomeGrid.rows.upperBound, max(HomeGrid.rows.lowerBound, saved > 0 ? saved : HomeGrid.steps(Pref.double(Pref.notchHomeHeight))))
    }
    static func room(_ state: NotchController.State) -> CGFloat {
        (min(NotchController.canvas.width, AppModel.shared.notch.screen?.frame.width ?? 1440) - 110) / state.scale
    }
    static func size(_ tiles: [HomeGrid.Tile], rows: Int) -> CGSize {
        // As tall as its tiles, so a Home of small ones is a small Home.
        let places = HomeGrid.place(tiles, rows: rows)
        return CGSize(width: HomeGrid.length(max(1, places.map { $0.column + $0.tile.wide }.max() ?? 1)), height: HomeGrid.length(max(1, places.map { $0.tile.row + $0.tile.tall }.max() ?? 1)))
    }

    var body: some View {
        let places = HomeGrid.place(tiles, rows: rows), size = Self.size(tiles, rows: rows)
        Spots(rects: places.map(HomeGrid.rect), size: size) {
            ForEach(Array(places.enumerated()), id: \.element.tile.id) { i, place in
                if let tile = HomeTile(rawValue: place.tile.id) {
                    HomeTileView(tile: tile, tiles: tiles, size: HomeGrid.rect(place).size)
                        .frame(width: HomeGrid.rect(place).width, height: HomeGrid.rect(place).height)
                        .clipped()
                        .modifier(TileMenu(tile: tile, on: !previewing))
                        .modifier(Arrangeable(id: tile.rawValue, on: previewing, removable: tiles.count > 1))
                        .arrive(min(i, 4))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .modifier(Scaled(scale: min(1, room / size.width)))
    }
}

private struct TileMenu: ViewModifier {
    let tile: HomeTile, on: Bool
    func body(content: Content) -> some View { if on { content.contextMenu { HomeTileMenu(tile: tile) } } else { content } }
}

/// Puts each view in its own rectangle.
private struct Spots: Layout {
    let rects: [CGRect]
    let size: CGSize
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, r) in zip(subviews, rects) { view.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: .init(r.size)) }
    }
}

private struct HomeTileView: View {
    let tile: HomeTile
    let tiles: [HomeGrid.Tile]
    let size: CGSize
    @AppStorage(Pref.weather) private var weather = false

    var body: some View {
        let model = AppModel.shared
        switch tile {
        case .sky: SkyZone(weather: weather, size: size)
        case .timer: if let tool = model.tool("timer") as? TimerTool {
            if size.width >= 200, size.height >= 150 {
                // The dial and its header need six rows at full size.
                let scale = min(1, size.height / HomeGrid.length(6))
                TimerZone(tool: tool)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(width: size.width / scale, height: size.height / scale)
                    .scaleEffect(scale)
                    .frame(width: size.width, height: size.height)
                    .well(radius: 22)
            }
            else { TimerTile(tool: tool, size: size) }
        }
        case .book: if let tool = model.tool("book") as? BookTool { BookZone(tool: tool, size: size) }
        case .next:
            HStack(spacing: 10) {
                NextZone(size: size)
                // Kept files wait beside the to-do when the tray has no tile of its own.
                if size.width > 200, !tiles.contains(where: { $0.id == "tray" }), !model.notch.tray.items.files.isEmpty { TrayZone(tray: model.notch.tray, small: true).frame(width: 60).transition(.blurFade) }
            }
        case .clipboard: if let tool = model.tool("clipboard") as? ClipboardTool {
            if size.height >= 80, size.width >= 80 { ClipZone(tool: tool) } else { ClipTile(tool: tool, size: size) }
        }
        case .tray: TrayZone(tray: model.notch.tray, small: size.width < 130, tall: size.height >= 110 && size.width < 190)
        case .week: WeekTile(weather: weather, size: size)
        case .music: MusicTile(size: size)
        case .sites: SitesTile(size: size)
        case .awake: if let tool = model.tool("awake") as? AwakeTool { AwakeTile(tool: tool, size: size) }
        case .stats: if let tool = model.tool("stats") as? StatsTool { StatsTile(tool: tool, size: size) }
        case .wisdom: if let tool = model.tool("wisdom") as? WisdomTool { WisdomTile(tool: tool, size: size) }
        }
    }
}

// MARK: Sky

private struct SkyZone: View {
    let weather: Bool
    let size: CGSize
    private var store: WeatherStore { .shared }

    var body: some View {
        let report = weather ? store.report : nil, tall = size.height >= 140, wide = size.width >= 140
        Button { AppModel.shared.notch.select("sky") } label: {
            SkyView(scene: store.scene, moves: Motion.moves)
                .overlay(alignment: tall ? .topLeading : .trailing) {
                    if let r = report, tall || size.width >= 190 {
                        VStack(alignment: tall ? .leading : .trailing, spacing: -1) {
                            Text(WeatherStore.degrees(r.temperature)).lettered(tall ? (wide ? 36 : 26) : 24).contentTransition(.numericText())
                            if tall || size.height >= 80 { Text(SkyScene.words(r.code)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.88)).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                        .padding(tall ? 13 : 12)
                        .transition(.blurFade)
                    }
                }
                .overlay(alignment: tall ? .bottomLeading : wide ? .leading : .center) {
                    if tall {
                        VStack(alignment: .leading, spacing: 0) {
                            day(wide ? 50 : 36)
                            Text(Date.now, format: .dateTime.weekday(wide ? .wide : .abbreviated)).font(.system(size: 14, weight: .semibold))
                            Text(Date.now, format: .dateTime.month(wide ? .wide : .abbreviated)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.84))
                        }
                        .padding(wide ? 13 : 10)
                    } else if wide {
                        HStack(spacing: 9) {
                            day(size.height >= 80 ? 40 : 30)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(Date.now, format: .dateTime.weekday(size.width >= 260 ? .wide : .abbreviated)).font(.system(size: 13, weight: .semibold))
                                Text(Date.now, format: .dateTime.month(.abbreviated)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.84))
                            }
                        }
                        .padding(12)
                    } else {
                        // Small: the weather if there is any, under the day's number.
                        VStack(spacing: 0) {
                            day(size.height >= 80 ? 32 : 23)
                            if size.height >= 80 || report == nil { Text(Date.now, format: .dateTime.weekday(.abbreviated)).font(.system(size: 10.5, weight: .semibold)) }
                            else if let r = report { Text(WeatherStore.degrees(r.temperature)).font(.system(size: 11, weight: .semibold)) }
                        }
                    }
                }
                .rounded(min(22, size.height * 0.32))
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the weather")
        .help(weather ? "Weather" : "Add your city’s weather")
    }
    private func day(_ points: CGFloat) -> some View {
        Text(Date.now, format: .dateTime.day()).lettered(points, key: Pref.notchCalendar).frame(height: points * 0.92)
    }
}

/// The week, a day at a time: pick one and the hours, the details and the sky become that day's.
/// The first time, choosing a place.
struct SkyPage: View {
    @AppStorage(Pref.weather) private var weather = false
    @State private var query = WeatherStore.guess
    @State private var found: [WeatherPlace]?
    @State private var searching = false
    @State private var choosing = false
    /// The day shown; nil is today.
    @State private var picked: Date?
    @Namespace private var lens
    private var store: WeatherStore { .shared }
    private var week: [WeatherReport.Day] { store.report?.week(at: .now) ?? [] }
    /// Nil for today, which shows the weather now.
    private var later: WeatherReport.Day? { week.dropFirst().first { $0.at == picked } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack(alignment: .topLeading) {
            SkyView(scene: later.map(store.scene(on:)) ?? store.scene, moves: Motion.moves)
            Group {
                if weather, store.place != nil, !choosing { report.transition(.blurFade) } else { chooser.transition(.blurFade) }
            }
            .padding(18)
        }
        .frame(width: 620, height: 376)
        .clipShape(shape)
        .animation(Motion.page, value: choosing)
        .onAppear { picked = nil; if weather { store.refreshIfStale() } }
        .pageKeys("sky") { step in
            guard !choosing, !week.isEmpty else { return }
            let at = week.firstIndex { $0.at == picked } ?? 0
            show(week[min(week.count - 1, max(0, at + step))])
        }
    }

    private func show(_ day: WeatherReport.Day) {
        guard day.at != (later?.at ?? week.first?.at) else { return }
        Haptic.tick(major: false)
        withAnimation(Motion.spring(0.36, bounce: 0.18)) { picked = day.at }
    }

    private var report: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { choosing = true } label: {
                        Label(store.place?.name ?? "", systemImage: "location.fill").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(SoftPress()).help("Change city")
                    if let r = store.report {
                        Text(WeatherStore.degrees(later?.high ?? r.temperature)).font(.system(size: 56, weight: .semibold)).contentTransition(.numericText())
                    } else {
                        Text(store.failed ? "No connection" : "Getting the weather…").font(.system(size: 22, weight: .semibold)).padding(.top, 14)
                    }
                }
                Spacer()
                if let r = store.report {
                    let day = later ?? week.first
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(SkyScene.words(later?.code ?? r.code)).font(.system(size: 16, weight: .semibold))
                        Text("High \(WeatherStore.degrees(day?.high ?? r.high))  Low \(WeatherStore.degrees(day?.low ?? r.low))")
                            .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                        Text(WeatherStore.words(r.outlook(on: later, at: .now), r.calendar)).font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.94))
                    .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 0)
            if let r = store.report {
                VStack(spacing: 10) {
                    details(r)
                    hours(r)
                    if !week.isEmpty { days }
                }
            }
        }
    }

    private func details(_ r: WeatherReport) -> some View {
        let day = later ?? week.first
        var facts: [(String, String)] = []
        if later == nil, let feels = r.feels { facts.append(("Feels like", WeatherStore.degrees(feels))) }
        if let rain = day?.rain { facts.append(("Chance of rain", "\(rain)%")) }
        if let wind = later == nil ? r.wind : day?.wind { facts.append((later == nil ? "Wind" : "Wind up to", WeatherStore.speed(wind))) }
        if later == nil, let humidity = r.humidity { facts.append(("Humidity", "\(humidity)%")) }
        if let uv = day?.uv { facts.append(("Highest UV", WeatherStore.uv(uv))) }
        if let rise = day?.sunrise ?? r.sunrise, let set = day?.sunset ?? r.sunset {
            if later != nil || Date.now < rise { facts.append(("Sunrise", time(rise, r))) }
            if later != nil || Date.now >= rise { facts.append(("Sunset", time(set, r))) }
        }
        return HStack(spacing: 0) {
            ForEach(facts, id: \.0) { fact in
                VStack(spacing: 2) {
                    Text(fact.0).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(fact.1).font(.system(size: 13, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                }
                .lineLimit(1).fixedSize().frame(maxWidth: .infinity).transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 9).background { panel }
    }

    private func hours(_ r: WeatherReport) -> some View {
        HStack(spacing: 0) {
            // By position, so changing day rolls the numbers instead of swapping the row.
            ForEach(Array(r.hours(on: later, at: .now).enumerated()), id: \.offset) { _, hour in
                let day = r.days?.last { $0.at <= hour.at }
                let night = SkyScene.light(at: hour.at, sunrise: day?.sunrise ?? r.sunrise, sunset: day?.sunset ?? r.sunset, calendar: r.calendar).sun < 0
                VStack(spacing: 4) {
                    Text(WeatherStore.clock(hour.at, r.calendar)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    symbol(hour.code, night: night)
                    Text(WeatherStore.degrees(hour.temperature)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    chance(hour.rain)
                }
                .contentTransition(.numericText())
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(WeatherStore.clock(hour.at, r.calendar)), \(SkyScene.words(hour.code)), \(WeatherStore.degrees(hour.temperature)), \(hour.rain ?? 0)% chance of rain")
            }
        }
        .padding(.vertical, 9).background { panel }
    }

    private var days: some View {
        HStack(spacing: 0) {
            ForEach(week) { day in
                let on = day.at == (later?.at ?? week.first?.at)
                Button { show(day) } label: {
                    VStack(spacing: 4) {
                        Text(name(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.85))
                        symbol(day.code, night: false)
                        HStack(spacing: 5) {
                            Text(WeatherStore.degrees(day.high)).font(.system(size: 13, weight: .semibold))
                            Text(WeatherStore.degrees(day.low)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        }
                        .monospacedDigit()
                        chance(day.rain)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.2)).matchedGeometryEffect(id: "day", in: lens)
                        }
                    }
                }
                .buttonStyle(SoftPress(scale: 0.94))
                .accessibilityLabel("\(name(day)), \(SkyScene.words(day.code)), high \(WeatherStore.degrees(day.high)), low \(WeatherStore.degrees(day.low)), \(day.rain ?? 0)% chance of rain")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4).background { panel }
    }

    private var panel: some View { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(0.26)) }

    private func symbol(_ code: Int, night: Bool) -> some View {
        Image(systemName: SkyScene.symbol(code, night: night)).symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(height: 18)
    }

    /// Shown once it's worth knowing, with its room kept so the rows stay level.
    private func chance(_ rain: Int?) -> some View {
        Text("\(rain ?? 0)%").font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
            .opacity((rain ?? 0) >= 20 ? 1 : 0)
    }

    private func name(_ day: WeatherReport.Day) -> String {
        guard let calendar = store.report?.calendar else { return "" }
        if calendar.isDate(day.at, inSameDayAs: .now) { return "Today" }
        if day.at == week.dropFirst().first?.at { return "Tomorrow" }
        return store.report?.weekday(day) ?? ""
    }

    private func time(_ d: Date, _ r: WeatherReport) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = r.calendar.timeZone
        return d.formatted(style)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(weather ? "Change city" : "Choose your city").font(.system(size: 22, weight: .semibold))
            Text("Your city is saved. Its weather comes from Open-Meteo, and is only checked when you open the notch.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.86)).frame(width: 400, alignment: .leading)
            HStack(spacing: 8) {
                TextField("City", text: $query).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 13).frame(width: 230, height: 32).background(.black.opacity(0.36), in: .capsule)
                    .onSubmit(search)
                HoodButton(title: searching ? "Searching" : "Search", symbol: "magnifyingglass", filled: true, label: true, action: search)
                if weather, store.place != nil { HoodButton(title: "Cancel", symbol: "chevron.left", label: true) { choosing = false } }
                if weather {
                    HoodButton(title: "Turn off", symbol: "xmark", label: true) { weather = false; store.choose(nil); choosing = false }
                }
            }
            if let found {
                if found.isEmpty { Text("No city found with that name. Check the spelling.").font(.system(size: 12, weight: .medium)) }
                HStack(spacing: 7) {
                    ForEach(found.prefix(4)) { place in
                        Button { weather = true; store.choose(place); choosing = false } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.name).font(.system(size: 12.5, weight: .semibold))
                                Text(place.region).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.75))
                            }
                            .lineLimit(1).padding(.horizontal, 12).frame(height: 40).background(.black.opacity(0.36), in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(SoftPress())
                    }
                }
                .transition(.blurFade)
            }
        }
    }

    private func search() {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !searching else { return }
        searching = true
        Task {
            let places = await WeatherStore.search(name)
            searching = false
            withAnimation(Motion.page) { found = places ?? [] }
        }
    }
}

// MARK: Book

/// The book you're in, in words. Two fingers sideways slide to the next one; click to read on.
private struct BookZone: View {
    let tool: BookTool
    let size: CGSize
    @State private var over = false
    @State private var pressed = false

    var body: some View {
        BookCarousel(tool: tool, feather: 0) { record in BookWords(record: record, size: size).padding(size.height < 80 || size.width < 80 ? 9 : 14) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                TileCatcher(id: "book", onPress: { pressed = $0 }, onClick: { _ in AppModel.shared.notch.activate("book") },
                            menu: { tool.menu() }, drag: { _ in nil }, acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                            dragFromPoint: { ShelfDrag(tool, start: $0) })
            }
            .rounded(min(22, size.height * 0.32))
            .well(radius: min(22, size.height * 0.32), lit: over)
            .scaleEffect(pressed && Motion.moves ? 0.97 : 1)
            .notchHover { over = $0 }
            .animation(pressed ? Motion.press : Motion.rebound, value: pressed)
            .accessibilityElement()
            .accessibilityLabel(tool.state.current.map { "Read \($0.title)" } ?? "Add a book")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { AppModel.shared.notch.activate("book") }
            .help(tool.state.current.map { "\($0.title)\nSwipe sideways for another book" } ?? "Add a PDF to read")
    }
}

/// A book as its title and how far in you are.
struct BookWords: View {
    let record: BookRecord?
    var label = "Reading"
    var size = CGSize(width: 200, height: 184)
    @State private var arrived = false

    private var percent: String { "\(Int(((record?.progress ?? 0) * 100).rounded()))%" }

    var body: some View {
        Group {
            if size.width < 80 {
                VStack(spacing: 1) {
                    Image(systemName: record == nil ? "plus" : "book.closed.fill").font(.system(size: 15, weight: .medium))
                    if record != nil { Text(percent).font(.system(size: 11, weight: .semibold)).monospacedDigit() }
                }
                .frame(maxWidth: .infinity)
            } else if size.height < 130 {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(record?.title ?? "Add a PDF").font(.system(size: 13, weight: .semibold)).lineLimit(size.height < 80 ? 1 : 2).privacySensitive()
                        Spacer(minLength: 0)
                        if record != nil { Text(percent).font(.system(size: 13, weight: .semibold)).monospacedDigit().fixedSize() }
                    }
                    if let record { LevelLines(value: arrived ? record.progress : 0).frame(height: size.height < 80 ? 12 : 22) }
                }
            } else { whole }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear { arrived = true }
    }

    private var whole: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(record == nil ? "Book" : label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(record?.title ?? "Add a PDF").titled(size.width < 130 ? 14 : 17).lineLimit(3).minimumScaleFactor(0.75)
                .padding(.top, 4).privacySensitive()
            Spacer(minLength: 6)
            if let record {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(percent).lettered(size.width < 130 ? 25 : 32).monospacedDigit().fixedSize().contentTransition(.numericText())
                    if size.width >= 130, let left = record.timeLeft {
                        Text("\(Fmt.short(left)) left").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                LevelLines(value: arrived ? record.progress : 0).padding(.top, 6)
                    .animation(Motion.spring(0.9, bounce: 0.1).delay(Motion.moves ? 0.12 : 0), value: arrived)
                    .animation(Motion.page, value: record.progress)
            } else {
                Image(systemName: "plus").font(.system(size: 22, weight: .medium))
            }
        }
    }
}

// MARK: Next

/// What to do next, with a circle to tick. Given the height, as many as fit.
private struct NextZone: View {
    let size: CGSize
    @State private var over = false
    private var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }

    var body: some View {
        let all = plan?.todos.filter { !$0.isDone || plan?.settling.contains($0.id) == true } ?? []
        let first = plan?.upNext ?? all.first, items = [first].compactMap { $0 } + all.filter { $0.id != first?.id }
        let event = plan?.links.agenda.first, open = plan?.todos.filter { !$0.isDone }.count ?? 0
        let small = size.width < 110, low = size.height < 80
        Group {
            if small, low {
                VStack(spacing: 1) {
                    Image(systemName: "checklist").font(.system(size: 15, weight: .medium))
                    Text("\(open)").font(.system(size: 11, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    if !low {
                        HStack {
                            Text(open == 0 ? "To-dos" : size.height >= 140 ? "To-dos" : "Next to-do").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                            Spacer(minLength: 0)
                            if open > 1 { Text("\(open)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.78)).contentTransition(.numericText()) }
                        }
                    }
                    if items.isEmpty {
                        Text("No to-dos").font(.system(size: 13, weight: .semibold))
                        if !low { Text("Start typing to add one").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                    } else if let plan {
                        ForEach(items.prefix(max(1, Int((size.height - 44 - (event == nil ? 0 : 20)) / 38)))) { item in row(item, plan, low: low, small: small).transition(.blurFade) }
                    }
                    if !low { Spacer(minLength: 0) }
                    if let event, size.height >= 110, !small {
                        HStack(spacing: 5) {
                            Capsule().fill(event.color).frame(width: 3, height: 13)
                            Text(event.start, format: .dateTime.hour().minute()).monospacedDigit()
                            Text(event.title).foregroundStyle(.white.opacity(0.78))
                        }
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    }
                }
                .padding(.horizontal, small ? 9 : 12).padding(.vertical, low ? 0 : 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: low ? .leading : .topLeading)
            }
        }
        .contentShape(.rect)
        .onTapGesture { AppModel.shared.notch.select("plan") }
        .well(radius: min(18, size.height * 0.3), lit: over)
        .notchHover { over = $0 }
        .animation(Motion.page, value: first?.id)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open Plan") { AppModel.shared.notch.select("plan") }
    }

    private func row(_ item: PlanItem, _ plan: PlanTool, low: Bool, small: Bool) -> some View {
        HStack(alignment: low ? .center : .top, spacing: 8) {
            Button { plan.toggleDone(item.id); Haptic.tick(major: true) } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .medium))
                    .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
            }
            .buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Mark \(item.title) done")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: small ? 11.5 : 13, weight: .semibold)).lineLimit(low || size.height >= 140 ? 1 : 2).strikethrough(item.isDone).privacySensitive()
                if let at = item.remindAt, !small { Text(PlanTool.when(at)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1) }
            }
        }
        .id(item.id)
    }
}

/// Files waiting in the tray, fanned; drag one straight out.
private struct TrayZone: View {
    let tray: NotchController.Tray
    var small = false, tall = false
    @State private var over = false

    var body: some View {
        let files = tray.items.files
        (tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
            if files.isEmpty {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 17, weight: .medium))
                    .frame(width: 38)
                if !small || tall { Text(small || tall ? "Drop files here" : "Drop files here to keep them handy").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(tall ? .center : .leading) }
            } else {
                ZStack {
                    ForEach(Array(files.prefix(3).enumerated().reversed()), id: \.element) { i, file in
                        FileThumb(file: file, side: 34)
                            .rotationEffect(.degrees(Double(i) * (over ? 13 : 8)), anchor: .bottomLeading)
                            .offset(x: CGFloat(i) * (over ? 6 : 3))
                    }
                }
                .frame(width: 44)
                if !small { VStack(alignment: .leading, spacing: 1) {
                    Text(files[0].lastPathComponent).font(.system(size: 12, weight: .semibold)).truncationMode(.middle).lineLimit(1).privacySensitive()
                    Text(files.count == 1 ? "In the tray" : "and \(files.count - 1) more").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                } }
            }
            if !small, !tall { Spacer(minLength: 0) }
        }
        .padding(.horizontal, small ? 4 : 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .onTapGesture { AppModel.shared.notch.select("tray") }
        .modifier(DragOut(file: files.first))
        .well(radius: 18, lit: over)
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .animation(Motion.page, value: files)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { AppModel.shared.notch.select("tray") }
        .help(files.isEmpty ? "Tray" : "Tray, \(files.count) kept. Drag one out, or click to see them all")
    }
}

private struct DragOut: ViewModifier {
    let file: URL?
    func body(content: Content) -> some View {
        if let file { content.onDrag { NSItemProvider(object: file as NSURL) } } else { content }
    }
}
