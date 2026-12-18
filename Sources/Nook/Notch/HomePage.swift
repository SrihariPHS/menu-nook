import AppKit
import NookCore
import SwiftUI

/// Home: the sky and the day, a timer under your fingers, the book you're in, and what's next.
struct HomePage: View {
    let state: NotchController.State
    @AppStorage(Pref.notchCompact) private var compact = false
    @AppStorage(Pref.weather) private var weather = false
    @AppStorage(Pref.notchHidden) private var hidden = ""

    private var clips: ClipboardTool? { shows(.clipboard) ? (AppModel.shared.tool("clipboard") as? ClipboardTool).flatMap { $0.showsTile ? $0 : nil } : nil }
    private var tray: Bool { shows(.tray) }

    private func shows(_ tile: HomeTile) -> Bool { !hidden.split(separator: ",").contains(Substring(tile.rawValue)) }

    var body: some View {
        let model = AppModel.shared
        HStack(spacing: 10) {
            if shows(.sky) { SkyZone(weather: weather).frame(width: compact ? 168 : 184).arrive(0) }
            if shows(.timer), let timer = model.tool("timer") as? TimerTool {
                TimerZone(tool: timer).padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(width: compact ? 246 : 290).frame(maxHeight: .infinity).well(radius: 22).arrive(1)
            }
            if shows(.book), let book = model.tool("book") as? BookTool {
                BookZone(tool: book).frame(width: compact ? 138 : 150).arrive(2)
            }
            if !compact, shows(.next) || shows(.tray) || clips != nil {
                VStack(spacing: 10) {
                    if shows(.next) {
                        HStack(spacing: 10) {
                            NextZone()
                            // The clipboard has its usual place, so kept files wait beside the to-do.
                            if tray, clips != nil, !model.notch.tray.items.files.isEmpty { TrayZone(tray: model.notch.tray, small: true).frame(width: 60).transition(.blurFade) }
                        }
                        .frame(maxHeight: .infinity)
                    }
                    if let clips { ClipZone(tool: clips).frame(height: shows(.next) || tray ? 84 : nil) }
                    if tray, clips == nil || !shows(.next) { TrayZone(tray: model.notch.tray).frame(height: shows(.next) ? 58 : nil) }
                }
                .frame(width: 232).arrive(3)
            }
        }
        .frame(height: 184)
    }
}

// MARK: Sky

private struct SkyZone: View {
    let weather: Bool
    private var store: WeatherStore { .shared }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button { AppModel.shared.notch.select("sky") } label: {
            SkyView(scene: store.scene, moves: Motion.moves)
                .overlay(alignment: .topLeading) {
                    if weather, let r = store.report {
                        VStack(alignment: .leading, spacing: -1) {
                            Text(WeatherStore.degrees(r.temperature))
                                .lettered(36).contentTransition(.numericText())
                            Text(SkyScene.words(r.code)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                        }
                        .padding(13)
                        .transition(.blurFade)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Date.now, format: .dateTime.day()).lettered(50, key: Pref.notchCalendar).frame(height: 46)
                        Text(Date.now, format: .dateTime.weekday(.wide)).font(.system(size: 14, weight: .semibold))
                        Text(Date.now, format: .dateTime.month(.wide)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.84))
                    }
                    .padding(13)
                }
                .clipShape(shape)
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the weather")
        .help(weather ? "Weather" : "Add your city’s weather")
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
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = calendar.timeZone
        return day.at.formatted(style)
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
    @State private var over = false
    @State private var pressed = false

    var body: some View {
        BookCarousel(tool: tool, feather: 0) { record in BookWords(record: record).padding(14) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                TileCatcher(id: "book", onPress: { pressed = $0 }, onClick: { _ in AppModel.shared.notch.activate("book") },
                            menu: { tool.menu() }, drag: { _ in nil }, acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                            dragFromPoint: { ShelfDrag(tool, start: $0) })
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .well(radius: 22, lit: over)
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
    @State private var arrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(record == nil ? "Book" : label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(record?.title ?? "Add a PDF").titled(17).lineLimit(3).minimumScaleFactor(0.75)
                .padding(.top, 4).privacySensitive()
            Spacer(minLength: 6)
            if let record {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int((record.progress * 100).rounded()))%").lettered(32).monospacedDigit().fixedSize().contentTransition(.numericText())
                    if let left = record.timeLeft {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear { arrived = true }
    }
}

// MARK: Next

/// One thing to do, with its circle to tick. Nothing to do is a place to write.
private struct NextZone: View {
    @State private var over = false
    private var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }

    var body: some View {
        let item = plan.flatMap { p in p.upNext ?? p.todos.first { !$0.isDone || p.settling.contains($0.id) } }
        let event = plan?.links.agenda.first
        let open = plan?.todos.filter { !$0.isDone }.count ?? 0
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(open == 0 ? "To-dos" : "Next to-do").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
                Spacer()
                if open > 1 { Text("\(open)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.78)).contentTransition(.numericText()) }
            }
            if let item, let plan {
                HStack(alignment: .top, spacing: 8) {
                    Button { plan.toggleDone(item.id); Haptic.tick(major: true) } label: {
                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 17, weight: .medium))
                            .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                    }
                    .buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Mark \(item.title) done")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).strikethrough(item.isDone).privacySensitive()
                        if let at = item.remindAt { Text(PlanTool.when(at)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                    }
                }
                .id(item.id)
                .transition(.blurFade)
            } else {
                Text("No to-dos").font(.system(size: 13, weight: .semibold))
                Text("Start typing to add one").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            }
            Spacer(minLength: 0)
            if let event {
                HStack(spacing: 5) {
                    Capsule().fill(event.color).frame(width: 3, height: 13)
                    Text(event.start, format: .dateTime.hour().minute()).monospacedDigit()
                    Text(event.title).foregroundStyle(.white.opacity(0.78))
                }
                .font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { AppModel.shared.notch.select("plan") }
        .well(radius: 18, lit: over)
        .notchHover { over = $0 }
        .animation(Motion.page, value: item?.id)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open Plan") { AppModel.shared.notch.select("plan") }
    }
}

/// Files waiting in the tray, fanned; drag one straight out.
private struct TrayZone: View {
    let tray: NotchController.Tray
    var small = false
    @State private var over = false

    var body: some View {
        let files = tray.items.files
        HStack(spacing: 10) {
            if files.isEmpty {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 17, weight: .medium))
                    .frame(width: 38)
                Text("Drop files here to keep them handy").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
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
            if !small { Spacer(minLength: 0) }
        }
        .padding(.horizontal, small ? 0 : 11)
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
