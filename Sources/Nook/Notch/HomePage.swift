import AppKit
import NookCore
import SwiftUI

/// Home: the sky and the day, a timer under your fingers, the book you're in, and what's next.
struct HomePage: View {
    let state: NotchController.State
    let compact: Bool
    @AppStorage(Pref.weather) private var weather = false
    @AppStorage(Pref.notchHidden) private var hidden = ""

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
            if !compact, shows(.next) || shows(.tray) {
                VStack(spacing: 10) {
                    if shows(.next) { NextZone().frame(maxHeight: .infinity) }
                    if shows(.tray) { TrayZone(tray: model.notch.tray).frame(height: shows(.next) ? 58 : nil) }
                }
                .frame(width: 186).arrive(3)
            }
        }
        .frame(height: 184)
    }
}

// MARK: Sky

private struct SkyZone: View {
    let weather: Bool
    @State private var pointer: CGPoint?
    private var store: WeatherStore { .shared }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button { AppModel.shared.notch.select("sky") } label: {
            SkyView(scene: store.scene, pointer: Motion.moves ? pointer : nil, moves: Motion.moves)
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
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let p): pointer = CGPoint(x: p.x / 184, y: p.y / 184)
            case .ended: pointer = nil
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the weather")
        .help(weather ? "Weather" : "Add your city’s weather")
    }
}

/// The hours ahead, or choosing a place the first time.
struct SkyPage: View {
    @AppStorage(Pref.weather) private var weather = false
    @State private var query = WeatherStore.guess
    @State private var found: [WeatherPlace]?
    @State private var searching = false
    @State private var choosing = false
    @State private var pointer: CGPoint?
    private var store: WeatherStore { .shared }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack(alignment: .topLeading) {
            SkyView(scene: store.scene, pointer: Motion.moves ? pointer : nil, moves: Motion.moves)
            Group {
                if weather, store.place != nil, !choosing { report.transition(.blurFade) } else { chooser.transition(.blurFade) }
            }
            .padding(18)
        }
        .frame(width: 620, height: 236)
        .clipShape(shape)
        .onContinuousHover(coordinateSpace: .local) { phase in
            if case .active(let p) = phase { pointer = CGPoint(x: p.x / 620, y: p.y / 236) } else { pointer = nil }
        }
        .animation(Motion.page, value: choosing)
        .onAppear { if weather { store.refreshIfStale() } }
    }

    private var report: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { choosing = true } label: {
                        Label(store.place?.name ?? "", systemImage: "location.fill").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(SoftPress()).help("Choose another place")
                    if let r = store.report {
                        Text(WeatherStore.degrees(r.temperature)).font(.system(size: 56, weight: .semibold)).contentTransition(.numericText())
                    } else {
                        Text(store.failed ? "No connection" : "Looking up…").font(.system(size: 22, weight: .semibold)).padding(.top, 14)
                    }
                }
                Spacer()
                if let r = store.report {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(SkyScene.words(r.code)).font(.system(size: 16, weight: .semibold))
                        Text("High \(WeatherStore.degrees(r.high))  Low \(WeatherStore.degrees(r.low))").font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                        if let set = r.sunset, let rise = r.sunrise {
                            let next = Date.now > rise && Date.now < set ? ("sunset.fill", set) : ("sunrise.fill", rise)
                            Label { Text(next.1, format: .dateTime.hour().minute()) } icon: { Image(systemName: next.0) }
                                .font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(.white.opacity(0.94))
                }
            }
            Spacer(minLength: 0)
            if let r = store.report {
                HStack(spacing: 0) {
                    ForEach(r.hours.prefix(10)) { hour in
                        VStack(spacing: 6) {
                            Text(hour.at, format: .dateTime.hour()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            Image(systemName: SkyScene.symbol(hour.code, night: SkyScene.light(at: hour.at, sunrise: r.sunrise, sunset: r.sunset).sun < 0))
                                .symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(height: 18)
                            Text(WeatherStore.degrees(hour.temperature)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 10)
                .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(0.26)) }
            }
        }
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Which sky is yours?").font(.system(size: 22, weight: .semibold))
            Text("Nook asks Open-Meteo for this place’s weather when you open the notch. No account, and nothing in the background.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.86)).frame(width: 400, alignment: .leading)
            HStack(spacing: 8) {
                TextField("City", text: $query).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 13).frame(width: 230, height: 32).background(.black.opacity(0.36), in: .capsule)
                    .onSubmit(search)
                HoodButton(title: searching ? "Looking" : "Find", symbol: "magnifyingglass", filled: true, label: true, action: search)
                if weather {
                    HoodButton(title: "Turn off", symbol: "xmark", label: true) { weather = false; store.choose(nil); choosing = false }
                }
            }
            if let found {
                if found.isEmpty { Text("No place by that name.").font(.system(size: 12, weight: .medium)) }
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
                Text(open == 0 ? "Plan" : "Next").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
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
                Text("Nothing waiting").font(.system(size: 13, weight: .semibold))
                Text("Just start typing").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78))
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
        .padding(12)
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
    @State private var over = false

    var body: some View {
        let files = tray.items.files
        HStack(spacing: 10) {
            if files.isEmpty {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 17, weight: .medium))
                    .frame(width: 38)
                Text("Drag files here").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            } else {
                ZStack {
                    ForEach(Array(files.prefix(3).enumerated().reversed()), id: \.element) { i, file in
                        FileThumb(file: file, side: 34)
                            .rotationEffect(.degrees(Double(i) * (over ? 13 : 8)), anchor: .bottomLeading)
                            .offset(x: CGFloat(i) * (over ? 6 : 3))
                    }
                }
                .frame(width: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(files[0].lastPathComponent).font(.system(size: 12, weight: .semibold)).truncationMode(.middle).lineLimit(1).privacySensitive()
                    Text(files.count == 1 ? "In the tray" : "and \(files.count - 1) more").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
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
        .help("Tray")
    }
}

private struct DragOut: ViewModifier {
    let file: URL?
    func body(content: Content) -> some View {
        if let file { content.onDrag { NSItemProvider(object: file as NSURL) } } else { content }
    }
}
