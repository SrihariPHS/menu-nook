import NookCore
import SwiftUI

/// The hardware is the collapsed shape. Its sides open before its lower edge.
nonisolated struct NotchSilhouette: Shape {
    let neck: CGFloat
    var cameraHeight: CGFloat = 0
    var progress: CGFloat = 1
    var fromIsland = false
    var neckOffset: CGFloat = 0
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = min(1, max(0, progress))
        if neck <= 0 {
            if fromIsland {
                let pill = NotchLayout.islandSize
                let startWidth = min(pill.width, rect.width)
                let startHeight = min(pill.height, rect.height)
                let growth = NotchLayout.expansion(p)
                let width = startWidth + (rect.width - startWidth) * growth.width
                let height = startHeight + (rect.height - startHeight) * growth.height
                let frame = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
                return Path(roundedRect: frame, cornerRadius: 16 + 12 * p, style: .continuous)
            }
            let inset = 1 - p
            let floating = rect.insetBy(dx: rect.width * inset * 0.04, dy: rect.height * inset * 0.04)
            return Path(roundedRect: floating, cornerRadius: 28, style: .continuous)
        }
        let g = NotchLayout.CameraShape(bounds: rect, neck: neck, offset: neckOffset,
                                        progress: p, cameraHeight: cameraHeight)
        let top = rect.minY, bottom = g.bottom
        let corner = min(g.shoulder, max(0, g.seam.lowerBound - g.left), max(0, g.right - g.seam.upperBound))
        let left = g.left + corner, right = g.right - corner
        let r = min(g.radius, (right - left) / 2)
        var path = Path()
        path.move(to: CGPoint(x: g.left, y: top))
        path.addLine(to: CGPoint(x: g.right, y: top))
        path.addQuadCurve(to: CGPoint(x: right, y: top + corner), control: CGPoint(x: right, y: top))
        path.addLine(to: CGPoint(x: right, y: bottom - r))
        path.addCurve(to: CGPoint(x: right - r, y: bottom),
                      control1: CGPoint(x: right, y: bottom - r * 0.35),
                      control2: CGPoint(x: right - r * 0.35, y: bottom))
        path.addLine(to: CGPoint(x: left + r, y: bottom))
        path.addCurve(to: CGPoint(x: left, y: bottom - r),
                      control1: CGPoint(x: left + r * 0.35, y: bottom),
                      control2: CGPoint(x: left, y: bottom - r * 0.35))
        path.addLine(to: CGPoint(x: left, y: top + corner))
        path.addQuadCurve(to: CGPoint(x: g.left, y: top), control: CGPoint(x: left, y: top))
        path.closeSubpath()
        return path
    }
}

struct NotchSurface: ViewModifier {
    let neck: CGFloat
    var cameraHeight: CGFloat = 0
    let expanded: Bool
    let ready: Bool
    var accent: Color = .indigo
    var sky: Sky? = nil
    var position: Double = 0.63
    var depth: Double = 0
    var drift: Double = 0
    var fromIsland = false
    var neckOffset: CGFloat = 0
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let moves = Motion.moves
        let shape = NotchSilhouette(neck: neck, cameraHeight: cameraHeight, progress: expanded || !moves ? 1 : 0,
                                    fromIsland: fromIsland, neckOffset: neckOffset)
        let active = ready ? Color.mint : accent
        let rim = contrast == .increased ? 0.62 : 0.22
        content
            .scaleEffect(moves && !expanded ? 0.91 : 1, anchor: .top)
            .blur(radius: moves && !expanded ? 6 : 0)
            .offset(y: moves && !expanded && neck == 0 ? -5 : 0)
            .opacity(expanded ? 1 : 0)
            .background {
                if let sky {
                    HorizonScene(sky: sky, position: position, depth: depth, drift: drift)
                        .overlay(.black.opacity(0.67 * depth))
                } else {
                    LinearGradient(colors: [.black, Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [active.opacity(ready ? 0.22 : 0.14), .clear],
                                   center: .bottomLeading, startRadius: 0, endRadius: 190)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.stroke(LinearGradient(stops: [
                    .init(color: neck > 0 ? .clear : .white.opacity(rim), location: 0),
                    .init(color: neck > 0 ? .clear : .white.opacity(rim * 0.5), location: 0.11),
                    .init(color: .white.opacity(rim * 0.55), location: 0.26),
                    .init(color: active.opacity(ready ? 0.78 : 0.27), location: 1)
                ], startPoint: .top, endPoint: .bottom), lineWidth: ready ? 1.4 : 0.8)
                .allowsHitTesting(false)
            }
            .overlay {
                shape.stroke(LinearGradient(colors: [.clear, .white.opacity(0.12), .clear, active.opacity(0.24)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2.8)
                    .blur(radius: 2).clipShape(shape).allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.52), radius: 8, y: 4)
            .offset(y: neck <= 0 && !fromIsland && moves && !expanded ? -5 : 0)
            .opacity(expanded || fromIsland && moves ? 1 : 0)
    }
}

/// Keep settings and the full folder reachable in compact mode with the status icon hidden.
struct NotchAccessMenu: View {
    private var model: AppModel { .shared }

    var body: some View {
        Button("Notch & Island Settings…", systemImage: "gearshape") {
            model.notch.hide()
            model.settings.show("notch")
        }
        if let bar = model.tool("menubar") as? MenuBarTool, bar.sections.isOn {
            Button("Toggle Hidden Icons", systemImage: "menubar.rectangle") {
                model.notch.clickTopEdge(on: model.notch.screen, modifiers: .option)
            }
        }
        Button("Focus", systemImage: "scope") {
            model.notch.show(keyboard: true)
            model.notch.select(.focus)
        }
        Button("Open Folder", systemImage: "folder") {
            if model.notch.isOpen { model.folder.openFromNotch() }
            else { model.folder.open() }
        }
        Divider()
        Button("Quit Nook") { NSApp.terminate(nil) }
    }
}

struct NotchContent: View {
    let state: NotchController.Presentation
    let neck: CGFloat
    var cameraHeight: CGFloat = 0
    let compact: Bool
    var fromIsland = false
    var neckOffset: CGFloat = 0
    var preview = false
    var previewTimer: NookTimer? = nil
    @AppStorage(Pref.notchTitles) private var titles = false
    @AppStorage(Pref.quickTools) private var arrangement = QuickLayout.defaults
    @AppStorage(Pref.floatShow) private var showFloat = true
    @AppStorage("feeds.primary") private var primary = "x"
    @AppStorage("float.edgeDrop") private var edgeDrop = true
    private var highlighted: String? { state.hovered ?? state.highlighted }
    @State private var preferPlayer = false
    @State private var pullingTimer = false
    @State private var source: MusicApp?
    private var home: [String] { NotchController.homeTools(arrangement) }
    private var tray: NotchController.Tray { model.notch.tray }
    private var page: NotchController.Page { state.page }
    private var model: AppModel { .shared }
    private var expanded: Bool { state.open }

    @AppStorage("notch.sky") private var palette = Sky.automatic.rawValue
    private var dial: Int? { state.skyMinutes }
    @State private var drift = 0.0
    private var sky: Sky { (Sky(rawValue: palette) ?? .automatic).resolved(at: .now) }
    private var landing: Bool { page == .home && state.entry == nil }
    private var activeTimer: NookTimer? { preview ? previewTimer : (model.tool("timer") as? TimerTool)?.soonest }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let layout = NotchLayout.Content(size: size, compact: compact, attached: neck > 0, cameraHeight: cameraHeight)
            let side = neck > 0 ? 0 : min(10, layout.inset / 2)
            let lower = min(10, layout.bottom / 2)
            let narrow = size.width < 345
            let inner = size.width - layout.inset * 2
            let split = !narrow && neck > 0 && (inner - neck) / 2 - abs(neckOffset) >= 81
            let extra = neck > 0 && !split ? min(layout.body, cameraHeight) : 0
            VStack(spacing: 0) {
                if extra > 0 { Color.clear.frame(height: extra) }
                HorizonBar(state: state, sky: sky, files: !preview && !tray.items.files.isEmpty,
                           gap: split ? neck : 0, offset: neckOffset)
                    .frame(minWidth: 326)
                    .scaleEffect(narrow ? max(0.5, (size.width - layout.inset * 2) / 326) : 1)
                    .frame(width: max(1, size.width - layout.inset * 2), height: layout.tabs)
                ZStack {
                    if let entry = state.entry {
                        VStack(alignment: .leading, spacing: 10) {
                            if layout.body > 110 {
                                Text(entry == .timer ? "Set a timer" : entry == .float ? "Float a video" : entry == .task ? "New task" : "New note")
                                    .font(.system(size: 23, weight: .medium, design: .rounded))
                            }
                            if entry == .task || entry == .note {
                                NotchComposer(state: state, note: entry == .note)
                            } else {
                                NotchEntry(kind: entry, narrow: narrow, initial: state.timerInput)
                            }
                        }.id(state.entryID).transition(reveal)
                    } else {
                        pageBody(layout: layout).id(page).transition(reveal)
                    }
                }
                .padding(.horizontal, neck > 0 ? 9 : 0)
                .frame(height: max(0, layout.body - extra))
            }
            .padding(.horizontal, layout.inset - side)
            .padding(.top, layout.top)
            .padding(.bottom, layout.bottom - lower)
            .foregroundStyle(.white)
            .opacity(state.acceptsDrop == nil ? 1 : 0)
            .overlay {
                if let accepted = state.acceptsDrop {
                    NotchDropLabel(accepted: accepted, park: state.trayDrop).padding(.horizontal, 22)
                }
            }
            .modifier(NotchSurface(neck: neck, cameraHeight: cameraHeight, expanded: expanded, ready: state.acceptsDrop == true,
                accent: sky.light, sky: sky, position: dial.map(Horizon.position) ?? 0.64,
                depth: landing && state.acceptsDrop == nil ? 0 : 1, drift: drift,
                fromIsland: fromIsland, neckOffset: neckOffset))
            .padding(.horizontal, side).padding(.bottom, lower)
            .onContinuousHover { phase in
                guard Motion.moves, landing, !preview else { return }
                let next = if case .active(let point) = phase { point.x / max(1, size.width) * 2 - 1 } else { 0.0 }
                if abs(next - drift) > 0.04 { withAnimation(Motion.layout) { drift = next } }
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(Motion.press, value: state.acceptsDrop)
        .onChange(of: page) {
            if page == .media { source = floatVideo == nil ? MusicApp.preferred : nil }
        }
    }

    private var reveal: AnyTransition {
        Motion.moves ? .offset(y: 8).combined(with: .scale(scale: 0.97)).combined(with: .opacity) : .opacity
    }

    private var activityLine: some View {
        Group {
            if let player = activeVideo, prefersVideo, player.video.duration != nil, !player.video.ad {
                VideoTimeline(c: player, compact: true)
            } else {
                Rectangle().fill(.white.opacity(0.115)).frame(height: 1)
            }
        }
    }

    @ViewBuilder private func pageBody(layout: NotchLayout.Content) -> some View {
        switch page {
        case .home:
            VStack(spacing: 0) {
                if layout.body > 104 {
                    if activeTimer != nil || activeVideo != nil {
                        VStack(spacing: 4) {
                            header
                            if activeVideo != nil && prefersVideo { activityLine.frame(height: 14) }
                        }.frame(maxHeight: .infinity)
                    } else {
                        HorizonClock(sky: sky, compact: compact, dial: Binding(get: { state.skyMinutes }, set: { state.skyMinutes = $0 }))
                    }
                    quickLine.frame(height: compact ? 24 : 30)
                }
                HStack(spacing: 0) {
                    ForEach(home, id: \.self) { id in
                        if id == "folder" && !preview {
                            shortcut(id).contextMenu { NotchAccessMenu() }
                        } else { shortcut(id) }
                    }
                }
                .background {
                    DockLight(index: highlighted.flatMap { home.firstIndex(of: $0) },
                              count: home.count, tint: sky.light)
                        .offset(y: compact ? -5 : -7)
                }
                .padding(.horizontal, 4)
                .frame(height: min(layout.body, compact ? 59 : 71))
                .background { GlassWell(radius: 25) }
            }
        case .more:
            CommandDrawer(state: state, sky: sky, height: layout.body)
        case .focus:
            if let tool = model.tool("timer") as? TimerTool {
                NotchFocus(tool: tool, compact: compact || layout.body < 145, sky: sky)
            }
        case .today, .media, .tray:
            ViewThatFits(in: .vertical) {
                section
                ScrollView { section }
            }
        }
    }

    private var section: some View {
        VStack(spacing: compact ? 6 : 12) {
            header.frame(height: 46)
            if page == .media, activeVideo != nil { activityLine.frame(height: 12) }
            sectionBody.frame(height: compact ? 78 : 98)
        }
    }

    private var quickLine: some View {
        HStack(spacing: 6) {
            if let plan = model.tool("plan") as? PlanTool, !preview,
               let task = plan.upNext ?? plan.todos.first(where: { !$0.isDone }) {
                Button { model.notch.select(.today) } label: {
                    Label(titles ? task.title : "Next task", systemImage: "circle.dotted")
                }.help("Open Today")
                Button {
                    plan.startTimer(task.id)
                    model.notch.select(.focus)
                } label: { Image(systemName: "play.fill").frame(width: 24, height: 22) }
                .accessibilityLabel("Start task timer").help("Start task timer")
            } else {
                Button { model.notch.activate("task") } label: { Label("New task", systemImage: "plus") }
            }
            Spacer(minLength: 4)
            Button { model.notch.activate("note") } label: {
                Label(state.draftNote.isEmpty ? "Quick note" : "Resume note", systemImage: "square.and.pencil")
            }
        }
        .lineLimit(1).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.88))
        .buttonStyle(SoftPress()).padding(.horizontal, 5)
    }

    @ViewBuilder private var sectionBody: some View {
        switch page {
        case .today: NotchToday()
        case .tray: NotchTray(tray: tray, dropEnabled: edgeDrop)
        case .media: NotchSources(source: $source, video: floatVideo, showFloat: showFloat)
        default: EmptyView()
        }
    }

    @ViewBuilder private func shortcut(_ id: String) -> some View {
        if id == "book", let book = model.tool(id) as? BookTool, let record = book.state.current {
            shortcut(id, book.dotsShown || (titles && highlighted == id) ? record.title : book.name,
                     book.symbol, book.tint, "Open Book · Swipe sideways to switch books")
                .id(record.id)
                .transition(Motion.moves ? .push(from: book.direction > 0 ? .trailing : .leading) : .opacity)
                .clipped()
        } else if id == "folder" {
            shortcut(id, "Tools", "command", .white, "Search tools, calculate or pin a shortcut")
        } else if let target = NotchController.destination(id) {
            shortcut(id, target.name, target.icon, id == "note" ? .yellow : target.page.tint,
                     target.name)
        } else if let item = NotchController.tool(id) {
            let feed = id == "feeds" && primary == "x"
            let label = id == "feeds" ? (feed ? "X" : "Pinterest") : item.name
            shortcut(id, label, feed ? nil : item.symbol, item.tint,
                     item.showsTile ? item.tileHint : "Set up \(item.name)")
        }
    }

    private func shortcut(_ id: String, _ name: String, _ icon: String?, _ color: Color, _ help: String) -> some View {
        let lit = highlighted == id
        let tint = color.mix(with: .white, by: 0.24)
        return Button { model.notch.activate(id) } label: {
            VStack(spacing: compact ? 2 : 4) {
                let side: CGFloat = compact ? 32 : 39
                let diameter = lit && Motion.moves ? side * 1.16 : side
                let hue = lit ? sky.light : tint
                glyph(id, icon: icon, size: compact ? 15 : 17, tint: .white)
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.42), radius: 1, y: 1)
                    .background { GlassLens(tint: hue, lit: lit, reflection: Motion.moves ? drift : 0) }
                    .frame(width: side, height: side, alignment: .bottom)
                    .offset(y: lit && Motion.moves ? -2 : 0)
                Text(name).font(.system(size: 10.5, weight: .medium)).truncationMode(.tail)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(lit ? sky.light : .white.opacity(0.86))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.93))
        .overlay(alignment: .topTrailing) {
            if !preview, let badge = NotchController.tool(id)?.badge {
                Text(badge).font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(.black).padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(tint, in: .capsule).padding(.top, 3).padding(.trailing, 3)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.tile, value: lit)
        .overlay {
            if id == "timer", !preview, let timer = model.tool(id) as? TimerTool {
                TileCatcher(id: id, onPress: { pullingTimer = $0 }, onClick: { _ in model.notch.activate(id) },
                            menu: { nil }, drag: { model.notch.startTimerDrag(timer, from: $0) },
                            acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                            dragEnded: model.notch.endTimerDrag)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(id == "timer" && pullingTimer && Motion.moves ? 0.9 : 1)
        .animation(Motion.press, value: pullingTimer)
        .onHover { inside in
            withAnimation(Motion.press) {
                if inside { state.hovered = id } else if state.hovered == id { state.hovered = nil }
            }
        }
        .accessibilityLabel(name)
        .accessibilityHint(help)
        .help(help)
    }

    private func glyph(_ id: String, icon: String?, size: CGFloat, tint: Color) -> some View {
        Group {
            if let app = NotchController.tool(id) as? AppTile {
                LaunchIconView(item: app.item).frame(width: size, height: size)
            } else if let icon {
                Image(systemName: icon).font(.system(size: size, weight: .medium))
            } else {
                Image(nsImage: FeedMark.x).resizable().frame(width: size - 2, height: size - 2)
            }
        }
        .foregroundStyle(tint.gradient)
        .shadow(color: tint.opacity(0.15), radius: 4, y: 1)
        .frame(height: size + 3)
        .accessibilityHidden(true)
    }

    private var floatVideo: FloatController? {
        guard !preview, showFloat else { return nil }
        return (model.tool("float") as? FloatTool)?.activeVideo
    }

    private var activeVideo: FloatController? {
        guard state.entry == nil, page == .home || (page == .media && source == nil) else { return nil }
        return floatVideo
    }

    private var prefersVideo: Bool {
        page == .media || preferPlayer || (model.tool("timer") as? TimerTool)?.soonest == nil
    }

    private var header: some View {
        let timerTool = model.tool("timer") as? TimerTool
        let timer = preview ? previewTimer : (state.entry == nil && page == .home ? timerTool?.soonest : nil)
        let video = activeVideo
        return HStack(spacing: 10) {
            if let notice = state.notice {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.mint)
                headline(notice, detail: page == .tray ? "Originals stay in place" : "Saved in Plan")
            } else if state.entry == nil && page == .today {
                NotchTodayHeader()
            } else if state.entry == nil && page == .tray {
                NotchTrayHeader(tray: tray)
            } else if state.entry == nil && page == .media && (source != nil || video == nil) {
                MusicControls(app: source ?? MusicApp.preferred, titles: titles)
                    .id(source ?? MusicApp.preferred)
            } else if let timer, let timerTool, video == nil || !prefersVideo {
                timerStatus(timer, tool: timerTool)
            } else if let video {
                videoStatus(video).id(video.state.id)
            }
            if timer != nil && video != nil {
                smallButton(preferPlayer ? "timer" : "pip", preferPlayer ? "Show timer" : "Show playback") {
                    preferPlayer.toggle()
                }
            }
        }
        .animation(Motion.layout, value: preferPlayer)
        .animation(Motion.layout, value: timer?.id)
        .animation(Motion.layout, value: video?.state.id)
    }

    private func headline(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 18, weight: .semibold))
            Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72))
        }
        .lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func smallButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        let primary = icon == "play.fill" || icon == "pause.fill"
        let skip = icon == "gobackward.10" || icon == "goforward.10"
        return Button(action: action) {
            Image(systemName: icon).font(.system(size: skip ? 16 : 13, weight: .semibold))
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                .foregroundStyle(primary ? Color.black : .white)
                .frame(width: 34, height: 34)
                .background(.white.opacity(primary ? 0.96 : (skip ? 0 : 0.095)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(PressableStyle(scale: 0.87))
        .accessibilityLabel(label).help(label)
    }

    private func timerStatus(_ timer: NookTimer, tool: TimerTool) -> some View {
        let paused = timer.state == .paused
        return Group {
            CountdownLabel(timer: timer, compact: false, preview: preview) { date, remaining in
                HStack(spacing: 11) {
                    ZStack {
                        Circle().stroke(.orange.opacity(0.24), lineWidth: 3)
                        Circle().trim(from: 0, to: max(0, 1 - timer.progress(at: date)))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "timer").font(.system(size: 15, weight: .medium)).foregroundStyle(.orange)
                    }.frame(width: 33, height: 33)
                    let status = paused ? "Timer paused" : "Timer running"
                    let name = titles && !timer.name.isEmpty ? timer.name : nil
                    headline(remaining, detail: name.map { paused ? $0 + " · Paused" : $0 } ?? status)
                        .monospacedDigit()
                }
            }
            smallButton("scope", "Manage timers in Focus  ⌘6") { model.notch.select(.focus) }
            smallButton(paused ? "play.fill" : "pause.fill", paused ? "Resume timer" : "Pause timer") {
                if paused { tool.resume(timer.id) } else { tool.pause(timer.id) }
            }
        }
    }

    private func videoStatus(_ controller: FloatController) -> some View {
        let video = controller.video
        let title = titles ? controller.displayName : (video.paused ? "Video paused" : "Now playing")
        let time = VideoTime.format(video.time) + (video.duration.map { "  /  " + VideoTime.format($0) } ?? "")
        return Group {
            Button { model.notch.hide(); controller.bringForward() } label: {
                headline(title, detail: time).monospacedDigit()
            }
            .buttonStyle(SoftPress())
            .onAppear { controller.watchFromNotch(true) }
            .onDisappear { controller.watchFromNotch(false) }
            .help("Bring the video forward")
            smallButton("gobackward.10", "Back 10 seconds") { controller.skip(-10) }
            smallButton(video.paused ? "play.fill" : "pause.fill", video.paused ? "Play video" : "Pause video") { controller.togglePlay() }
            smallButton("goforward.10", "Forward 10 seconds") { controller.skip(10) }
        }
    }
}

/// Quick timer and Float actions use the same submission paths as the full tools.
private struct NotchEntry: View {
    let kind: NotchController.Entry
    let narrow: Bool
    init(kind: NotchController.Entry, narrow: Bool, initial: String) {
        self.kind = kind
        self.narrow = narrow
        _text = State(initialValue: initial)
    }
    @State private var text: String
    @State private var error: String?
    @FocusState private var focused: Bool
    private var model: AppModel { .shared }
    private var timer: Bool { kind == .timer }
    private var tint: Color { timer ? .orange : .indigo }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var submitLabel: String { timer ? "Start timer" : "Open in Float" }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Button { model.notch.back() } label: {
                    Image(systemName: "chevron.backward").font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 30)
                }
                .help("Back to quick actions (Esc)").accessibilityLabel("Back to quick actions")
                input.layoutPriority(1)
                Button { submit(query) } label: {
                    Image(systemName: timer ? "play.fill" : "arrow.up.right").font(.system(size: 14, weight: .bold))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(timer ? .black : .white)
                        .background(tint.gradient, in: .circle)
                }
                .opacity(query.isEmpty ? 0.46 : 1)
                .disabled(query.isEmpty)
                .help(submitLabel + " (Return)").accessibilityLabel(submitLabel)
                Button {
                    model.folder.openFromNotch(select: timer ? "timer" : "float", focusInput: true)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                        .frame(width: 27, height: 30)
                }
                .help("More options in the folder").accessibilityLabel("More options in the folder")
            }
            HStack(spacing: 6) {
                if !timer && query.isEmpty {
                    Button(action: openCopiedLink) {
                        HStack(spacing: 4) {
                            Image(systemName: "clipboard")
                            if !narrow || error == nil { Text(narrow ? "Copied Link" : "Open Copied Link").lineLimit(1) }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(.white.opacity(0.095), in: .capsule)
                    }
                    .help("Open the web link on the clipboard").accessibilityLabel("Open Copied Link")
                }
                if let error {
                    Text(error).font(.system(size: 11, weight: .medium)).foregroundStyle(.orange)
                        .lineLimit(2)
                } else if timer {
                    if query.isEmpty {
                        ForEach([5, 15, 25], id: \.self) { minutes in
                            Button { submit("\(minutes)m") } label: {
                                Text("\(minutes)m").font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.orange).frame(width: 36, height: 26)
                                    .background(.orange.opacity(0.15), in: .capsule)
                            }
                            .accessibilityLabel("Start a \(minutes) minute timer")
                        }
                    } else {
                        Text("Add a name after the time").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if !timer {
                    Button {
                        guard let tool = model.tool("float") as? FloatTool else { return }
                        model.notch.hide()
                        tool.chooseFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                            if !narrow { Text("File…") }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(.white.opacity(0.095), in: .capsule)
                    }
                    .help("Play media or preview a document").accessibilityLabel("Float File")
                }
            }
            .frame(height: 26)
            .padding(.leading, 31)
            .padding(.trailing, narrow ? 0 : 32)
        }
        .buttonStyle(SoftPress())
        .foregroundStyle(.white)
    }

    private var input: some View {
        HStack(spacing: 6) {
            if !narrow {
                Image(systemName: timer ? "timer" : "link")
                    .foregroundStyle(tint.mix(with: .white, by: 0.28))
                    .accessibilityHidden(true)
            }
            TextField(timer ? (narrow ? "25m" : "25m or 3:30pm") : (narrow ? "Link or search" : "Link or YouTube search"),
                      text: Binding(get: { text }, set: { text = $0; error = nil }))
                .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).focused($focused)
                .accessibilityLabel(timer ? "Timer duration or end time" : "Link or YouTube search")
                .accessibilityHint(error ?? "Press Return to confirm")
                .onSubmit { submit(query) }
                .task {
                    await Task.yield()
                    guard !Task.isCancelled, model.notch.state.open, model.notch.state.entry == kind else { return }
                    focused = true
                }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(.white.opacity(0.09), in: .capsule)
        .overlay { Capsule().strokeBorder(error == nil ? tint.opacity(focused ? 0.78 : 0.3) : .orange) }
    }

    private func openCopiedLink() {
        guard let link = FloatTool.clipboardLink() else {
            showError("Copy a web link first.")
            return
        }
        submit(link)
    }

    private func submit(_ query: String) {
        guard !query.isEmpty else { return }
        if timer {
            guard let timers = model.tool("timer") as? TimerTool else { return }
            if let message = timers.submit(query, mode: .once) {
                showError(message)
                return
            }
            model.notch.back()
        } else if let tool = model.tool("float") as? FloatTool {
            guard tool.submit(query, from: model.notch.anchor) else {
                let isFile = FloatURL.entry(query)?.isFileURL == true
                showError(isFile ? "Choose the file with the folder button." : "Enter a web link or YouTube search.")
                return
            }
            model.notch.hide()
        }
    }

    private func showError(_ message: String) {
        error = message
        focused = true
        AccessibilityNotification.Announcement(message).post()
    }
}

struct NotchDropLabel: View {
    var accepted: Bool?
    var park = false
    var body: some View {
        let ready = accepted == true
        HStack(spacing: 12) {
            Image(systemName: park ? "tray.and.arrow.down" : ready ? "pip.enter" : "pip")
                .font(.system(size: 22, weight: .medium))
                .frame(width: 42, height: 42)
                .background((ready ? Color.mint : .indigo).opacity(0.2), in: .circle)
                .foregroundStyle(ready ? Color.mint : Color.white)
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
            VStack(alignment: .leading, spacing: 2) {
                Text(accepted == false ? "Can’t accept this drop" : park ? "Release to add to Tray" : ready ? "Release to Float" : "Drop a video or link")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(accepted == false ? "Try a video or web link" : park ? "Your originals stay in place" : ready ? "Video file or web link" : "Open Tray to park other files.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer(minLength: 0)
            Image(systemName: ready ? "checkmark.circle.fill" : "arrow.down.circle")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(ready ? Color.mint : .secondary)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}

struct NotchSettings: View {
    @AppStorage("notch.sky") private var palette = Sky.automatic.rawValue
    @AppStorage(Pref.notchHoverDelay) private var hoverDelay = 0.11
    @AppStorage(Pref.hideNookIcon) private var hideIcon = false
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage(Pref.preferIsland) private var preferIsland = false
    @AppStorage(Pref.notchActivity) private var activity = true
    @AppStorage(Pref.quickTools) private var arrangement = QuickLayout.defaults
    @AppStorage(Pref.notchSwipe) private var swipe = true
    @AppStorage(Pref.notchCompact) private var compact = false
    @AppStorage(Pref.notchTitles) private var titles = false
    @AppStorage(Pref.menuBarClick) private var action = NookClick.quick.rawValue
    @AppStorage(Pref.menuBarHide) private var hideIcons = false
    @AppStorage("float.edgeDrop") private var drop = true
    @State private var rectangular = NSScreen.main?.nookCutout == nil
    private var floating: Bool { rectangular || preferIsland }
    @State private var previousLayout: String?

    private func applyLayout(_ layout: String) {
        guard arrangement != layout else { return }
        previousLayout = arrangement
        arrangement = layout
    }

    @State private var sample: NotchController.Presentation = {
        let presentation = NotchController.Presentation()
        presentation.open = true
        return presentation
    }()
    @State private var example: IslandShelf.Status = {
        let status = IslandShelf.Status()
        var timer = NookTimer(name: "Focus block", duration: 1500, start: .now.addingTimeInterval(-646))
        timer.pause(at: .now)
        status.timer = timer
        return status
    }()

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
                Picker("Preview", selection: $rectangular) {
                    Text("With notch").tag(false)
                    Text("Without notch").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: floating) { sample.open = true }
            }
            Section("Quick Actions") {
                Picker("Open from the top", selection: $mode) {
                    Text("Hover or click").tag("hover")
                    Text("Click only").tag("click")
                    Text("Off").tag("off")
                }
                if mode == "hover" {
                    Picker("Hover delay", selection: $hoverDelay) {
                        Text("Instant").tag(0.0)
                        Text("Quick").tag(0.11)
                        Text("Deliberate").tag(0.32)
                    }.pickerStyle(.segmented)
                }
                Toggle("Hide Nook’s menu bar icon", isOn: $hideIcon).disabled(mode == "off")
                Note("Right-click the camera or Tools for settings. Nook restores the icon if no notch or permanent island is available.")
                if hideIcons {
                    Note("Option-click the camera or island to show or hide all menu bar icons.")
                }
                Picker("Displays with a notch", selection: $preferIsland) {
                    Text("Integrated").tag(false)
                    Text("Floating island").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(mode == "off")
                if !preferIsland {
                    Toggle("Show activity in the menu bar", isOn: $activity).disabled(mode == "off")
                }
                Picker(preferIsland ? "Floating island" : "Displays without a notch", selection: $island) {
                    Text("During activity").tag("activity")
                    Text("Always").tag("always")
                    Text("Never").tag("never")
                }
                .disabled(mode == "off")
                if mode == "off" {
                    Note("The camera and island stay off. Use the menu bar or a shortcut to open Quick Actions.")
                } else if !preferIsland && activity {
                    Note("Timers and Float playback get a menu bar control. Click the readout to expand or use its play and pause button. The island setting applies to displays without a notch.")
                } else if island != "never" {
                    Note("Click the island to expand. During a timer or video, use the button on the right to pause or resume.")
                }
                Picker("Landscape", selection: $palette) {
                    ForEach(Sky.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Note("Daylight follows local time. Drag across the sky on Home to choose a Focus duration.")
                Picker("Layout", selection: $compact) {
                    Text("Roomy").tag(false)
                    Text("Compact").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Show task, timer, video and track titles", isOn: $titles)
                Toggle("Swipe horizontally to switch sections", isOn: $swipe)
                Toggle("Accept video and link drops", isOn: $drop)
                if drop { Note("Only links and videos trigger Float. Open Tray to park other files, then choose Float to preview one.") }
            }
            Section("Home shortcuts") {
                let slots = QuickLayout.row(arrangement, available: NotchController.shortcutIDs)
                let tools = NotchController.availableTools
                ForEach(Array(slots.indices), id: \.self) { i in
                    Picker("Position \(i + 1)", selection: Binding(
                        get: { slots[i] },
                        set: { arrangement = QuickLayout.replacing(arrangement, available: NotchController.shortcutIDs, at: i, with: $0) })) {
                        Label("Tools", systemImage: "square.grid.2x2.fill").tag("folder")
                        ForEach(NotchController.destinations) { target in
                            Label(target.name, systemImage: target.icon).tag(target.id)
                        }
                        Divider()
                        ForEach(tools, id: \.id) { tool in
                            HStack {
                                tool.glyph(size: 13)
                                Text(tool.name)
                            }.tag(tool.id)
                        }
                    }
                }
                HStack {
                    Menu("Apply a layout") {
                        Button("Work") { applyLayout("folder,focus,task,note,today") }
                        Button("Watch") { applyLayout("folder,media,float,tray,timer") }
                        Button("Read") { applyLayout("folder,book,note,wisdom,focus") }
                    }
                    if let previousLayout {
                        Button("Undo layout") {
                            arrangement = previousLayout
                            self.previousLayout = nil
                        }
                    }
                    Button("Restore shortcuts") { applyLayout(QuickLayout.defaults) }
                        .disabled(arrangement == QuickLayout.defaults)
                }
                Note("Choose a section, quick action, tool or saved app. Choosing an item already on Home swaps its position.")
                Note("⌘1–6 switches sections. ⌘6 opens Focus. ⌘L opens Float, ⌘T adds a task and ⌘N writes a note.")
            }
            Section("Access") {
                if hideIcons {
                    ChoicePicker("Clicking Nook shows", key: Pref.menuBarClick, NookClick.self, segmented: false)
                } else {
                    Picker("Clicking Nook shows", selection: Binding(
                        get: { action == NookClick.quick.rawValue },
                        set: { action = ($0 ? NookClick.quick : .both).rawValue })) {
                        Text("Folder").tag(false)
                        Text("Quick Actions").tag(true)
                    }.pickerStyle(.segmented)
                }
                Note(action == NookClick.quick.rawValue ? "Shift-click Nook for the full folder." : "Shift-click Nook for Quick Actions on any display.")
                LabeledContent("Show or hide") { ShortcutRecorder(key: Pref.shortcutNotch) }
                Button("Show Quick Actions now") { AppModel.shared.notch.show() }
            }
        }
    }

    private var preview: some View {
        let size = CGSize(width: compact ? NotchLayout.compactWidth : NotchLayout.width,
                          height: NotchLayout.homeHeight(compact: compact, active: floating || activity))
        let camera: CGFloat = 176
        let menuHeight: CGFloat = floating ? 22 : 0
        return Button {
            withAnimation(sample.open ? Motion.exit : Motion.spring(0.3, bounce: 0.06)) {
                sample.open.toggle()
            }
        } label: {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.08)).frame(height: menuHeight)
                    if !rectangular {
                        UnevenRoundedRectangle(bottomLeadingRadius: !floating && sample.open ? 0 : 8,
                                                bottomTrailingRadius: !floating && sample.open ? 0 : 8)
                            .fill(.black)
                            .frame(width: camera, height: menuHeight)
                    }
                }
                ZStack(alignment: .top) {
                    NotchContent(state: sample, neck: floating ? 0 : camera, cameraHeight: floating ? 0 : 32, compact: compact,
                                 fromIsland: floating, preview: true, previewTimer: floating || activity ? example.timer : nil)
                        .frame(maxWidth: size.width)
                    if !floating {
                        UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                            .fill(.black).frame(width: camera, height: 32)
                    }
                    if floating && !sample.open, let screen = NSScreen.main {
                        IslandPill(status: example, screen: screen, preview: true)
                            .transition(.opacity)
                    }
                    if !sample.open {
                        Label("Click to expand", systemImage: "cursorarrow.click")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.top, 52)
                    }
                }
                .frame(height: size.height)
                .padding(.top, floating ? 6 : 0)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .background {
                LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.25),
                                        Color(red: 0.24, green: 0.18, blue: 0.34)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sample.open ? "Collapse notch preview" : "Expand notch preview")
        .animation(Motion.layout, value: compact)
    }
}
