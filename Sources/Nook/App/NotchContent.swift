import NookCore
import SwiftUI

/// Only the body expands. The join stays the width of the camera on every frame.
nonisolated struct NotchSilhouette: Shape {
    let neck: CGFloat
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
                let width = startWidth + (rect.width - startWidth) * p
                let height = startHeight + (rect.height - startHeight) * p
                let frame = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
                return Path(roundedRect: frame, cornerRadius: 16 + 12 * p, style: .continuous)
            }
            let inset = 1 - p
            let floating = rect.insetBy(dx: rect.width * inset * 0.04, dy: rect.height * inset * 0.04)
            return Path(roundedRect: floating, cornerRadius: 28, style: .continuous)
        }
        let g = NotchLayout.CameraShape(bounds: rect, neck: neck, offset: neckOffset,
                                        progress: p, fromActivity: fromIsland)
        let seamLeft = g.seam.lowerBound, seamRight = g.seam.upperBound
        let shoulder = g.shoulder, start = rect.minY, y = start + shoulder
        let left = g.left, right = g.right, bottom = g.bottom, r = g.radius
        let leftRadius = min(r, max(0, seamLeft - shoulder - left))
        let rightRadius = min(r, max(0, right - seamRight - shoulder))
        let k = r * 0.64
        var path = Path()
        path.move(to: CGPoint(x: seamLeft, y: start))
        path.addLine(to: CGPoint(x: seamRight, y: start))
        path.addCurve(to: CGPoint(x: seamRight + shoulder, y: y),
                      control1: CGPoint(x: seamRight, y: y - shoulder * 0.32),
                      control2: CGPoint(x: seamRight + shoulder * 0.32, y: y))
        path.addLine(to: CGPoint(x: right - rightRadius, y: y))
        path.addCurve(to: CGPoint(x: right, y: y + rightRadius),
                      control1: CGPoint(x: right - rightRadius * 0.36, y: y),
                      control2: CGPoint(x: right, y: y + rightRadius * 0.36))
        path.addLine(to: CGPoint(x: right, y: bottom - r))
        path.addCurve(to: CGPoint(x: right - r, y: bottom), control1: CGPoint(x: right, y: bottom - r + k), control2: CGPoint(x: right - r + k, y: bottom))
        path.addLine(to: CGPoint(x: left + r, y: bottom))
        path.addCurve(to: CGPoint(x: left, y: bottom - r), control1: CGPoint(x: left + r - k, y: bottom), control2: CGPoint(x: left, y: bottom - r + k))
        path.addLine(to: CGPoint(x: left, y: y + leftRadius))
        path.addCurve(to: CGPoint(x: left + leftRadius, y: y),
                      control1: CGPoint(x: left, y: y + leftRadius * 0.36),
                      control2: CGPoint(x: left + leftRadius * 0.36, y: y))
        path.addLine(to: CGPoint(x: seamLeft - shoulder, y: y))
        path.addCurve(to: CGPoint(x: seamLeft, y: start),
                      control1: CGPoint(x: seamLeft - shoulder * 0.32, y: y),
                      control2: CGPoint(x: seamLeft, y: y - shoulder * 0.32))
        path.closeSubpath()
        return path
    }
}

struct NotchSurface: ViewModifier {
    let neck: CGFloat
    let expanded: Bool
    let ready: Bool
    var accent: Color = .indigo
    var fromIsland = false
    var neckOffset: CGFloat = 0
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let moves = Motion.moves
        let shape = NotchSilhouette(neck: neck, progress: expanded || !moves ? 1 : 0,
                                    fromIsland: fromIsland, neckOffset: neckOffset)
        let active = ready ? Color.mint : accent
        let rim = contrast == .increased ? 0.62 : 0.22
        content
            .offset(y: moves && !expanded ? -5 : 0)
            .opacity(expanded ? 1 : 0)
            .background {
                ZStack {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.12),
                                           .init(color: Color(white: 0.054), location: 0.6),
                                           .init(color: Color(white: 0.083), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [active.opacity(ready ? 0.22 : 0.14), .clear],
                                   center: UnitPoint(x: 0.18, y: 1), startRadius: 0, endRadius: 190)
                    if neck > 0 {
                        LinearGradient(stops: [.init(color: .black, location: 0),
                                               .init(color: .black, location: 0.11),
                                               .init(color: .clear, location: 0.25)],
                                       startPoint: .top, endPoint: .bottom)
                    }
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

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let layout = NotchLayout.Content(size: size, compact: compact, attached: neck > 0, home: page == .home)
            let side = min(12, layout.inset / 2, max(0, (size.width - neck) / 2 - abs(neckOffset)))
            let lowerEdge = min(12, layout.bottom / 2)
            VStack(spacing: 0) {
                if layout.header > 0 {
                    header.frame(height: layout.header)
                    activityLine.frame(height: layout.timeline)
                }
                ZStack {
                    if let entry = state.entry {
                        if entry == .task || entry == .note {
                            NotchComposer(state: state, note: entry == .note).id(state.entryID).transition(.opacity)
                        } else {
                            NotchEntry(kind: entry, narrow: size.width < 350).id(state.entryID).transition(.opacity)
                        }
                    } else {
                        pageBody(layout: layout)
                            .id(page)
                            .transition(Motion.moves ? .scale(scale: 0.98).combined(with: .opacity) : .opacity)
                    }
                }
                .frame(height: layout.body)
                if layout.tabs > 0 {
                    if layout.header == 0 && state.search != nil {
                        NotchToolSearch(state: state).frame(height: layout.tabs)
                    } else {
                        NotchTabs(state: state, hasFiles: !preview && !tray.items.files.isEmpty)
                            .frame(height: layout.tabs)
                    }
                }
            }
            .padding(.horizontal, layout.inset - side)
            .padding(.top, layout.top)
            .padding(.bottom, layout.bottom - lowerEdge)
            .opacity(state.acceptsDrop == nil ? 1 : 0)
            .overlay {
                if let accepted = state.acceptsDrop {
                    NotchDropLabel(accepted: accepted, park: state.trayDrop).padding(.horizontal, 22)
                }
            }
            .modifier(NotchSurface(neck: neck, expanded: expanded, ready: state.acceptsDrop == true, accent: page.tint,
                                   fromIsland: fromIsland, neckOffset: neckOffset))
            .padding(.horizontal, side)
            .padding(.bottom, lowerEdge)
        }
        .environment(\.colorScheme, .dark)
        .animation(Motion.press, value: state.acceptsDrop)
        .onChange(of: !preview && model.notch.hasActivity) {
            if !preview && page == .home { model.notch.fitContent() }
        }
        .onChange(of: page) {
            if page == .media { source = floatVideo == nil ? MusicApp.preferred : nil }
        }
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
            HStack(spacing: 8) {
                ForEach(home, id: \.self) { id in
                    if id == "folder" && !preview {
                        shortcut(id, showsDetail: false)
                            .contextMenu { NotchAccessMenu() }
                    } else {
                        shortcut(id, showsDetail: false)
                    }
                }
            }
            .frame(height: min(layout.body, 76))
        case .more:
            let results = NotchController.directory(matching: state.search)
            if let answer = state.answer {
                let copied = state.copiedAnswer == answer
                Button { model.notch.copyAnswer() } label: {
                    HStack(spacing: 10) {
                        Text("=").foregroundStyle(.orange)
                        Text(answer).monospacedDigit()
                        Spacer(minLength: 4)
                        Label(copied ? "Copied" : "Copy  ↩", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(copied ? .mint : .white)
                    }
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: min(layout.body, 60))
                    .background { NookKey(tint: .orange, lit: false, radius: 14) }
                }
                .buttonStyle(PressableStyle())
                .help("Copy result  ↩")
            } else if results.isEmpty {
                Label("No matching tools", systemImage: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.78))
            } else {
                NotchDirectory(ids: results, columns: layout.columns, height: layout.body, focused: state.highlighted,
                               searching: state.search != nil) {
                    let id = $0
                    shortcut(id, showsDetail: true)
                        .contextMenu {
                            if NotchController.shortcutIDs.contains(id) {
                                Menu(home.contains(id) ? "Move on Home" : "Add to Home") {
                                    ForEach(Array(home.prefix(5).enumerated()), id: \.offset) { index, current in
                                        let name = NotchController.shortcutName(current)
                                        Button("\(index + 1) · \(name)") {
                                            arrangement = QuickLayout.replacing(arrangement, available: NotchController.shortcutIDs, at: index, with: id)
                                            model.notch.select(.home, keyboard: true)
                                            state.highlighted = id
                                        }
                                        .disabled(current == id)
                                    }
                                }
                            }
                            if let tool = NotchController.tool(id), !id.hasPrefix("app.") {
                                Button("\(tool.name) Settings…") {
                                    model.notch.hide()
                                    model.settings.show(id)
                                }
                            }
                        }
                }
            }
        case .focus:
            if let tool = model.tool("timer") as? TimerTool {
                NotchFocus(tool: tool, compact: layout.body < 104)
            }
        case .today, .media, .tray:
            if layout.header > 0 {
                sectionBody.frame(height: min(layout.body, 76))
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        if page != .media { sectionBody.frame(height: 54) }
                        header.frame(height: 46)
                        if page == .media {
                            activityLine.frame(height: 16)
                            sectionBody.frame(height: 54)
                        }
                    }
                }
                .defaultScrollAnchor(.top)
                .scrollIndicators(.visible)
            }
        }
    }

    @ViewBuilder private var sectionBody: some View {
        switch page {
        case .today: NotchToday()
        case .tray: NotchTray(tray: tray, dropEnabled: edgeDrop)
        case .media: NotchSources(source: $source, video: floatVideo, showFloat: showFloat)
        default: EmptyView()
        }
    }

    @ViewBuilder private func shortcut(_ id: String, showsDetail: Bool) -> some View {
        if id == "folder" {
            shortcut(id, showsDetail ? "Folder" : "Tools", "square.grid.2x2.fill", .white, showsDetail ? "Open the Nook folder" : "Browse all tools or type to search", showsDetail: showsDetail)
        } else if let target = NotchController.destination(id) {
            shortcut(id, target.name, target.icon, id == "note" ? .yellow : target.page.tint,
                     target.name, showsDetail: showsDetail)
        } else if let item = NotchController.tool(id) {
            let feed = id == "feeds" && primary == "x"
            let label = id == "feeds" ? (feed ? "X" : "Pinterest") : item.name
            shortcut(id, label, feed ? nil : item.symbol, item.tint,
                     item.showsTile ? item.tileHint : "Set up \(item.name)",
                     showsDetail: showsDetail, setup: !item.showsTile)
        }
    }

    private func shortcut(_ id: String, _ name: String, _ icon: String?, _ color: Color, _ help: String,
                          showsDetail: Bool, setup: Bool = false) -> some View {
        let lit = highlighted == id
        let tint = color.mix(with: .white, by: 0.24)
        return Button { model.notch.activate(id) } label: {
            Group {
                if showsDetail {
                    HStack(spacing: 7) {
                        glyph(id, icon: icon, size: 19, tint: tint).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.system(size: 12.5, weight: .semibold))
                            if setup {
                                Text("Set up").font(.system(size: 11)).foregroundStyle(.white.opacity(0.68))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7)
                } else {
                    VStack(spacing: 5) {
                        glyph(id, icon: icon, size: 22, tint: tint)
                            .scaleEffect(lit && Motion.moves ? 1.06 : 1)
                        Text(name).font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.74)
            .foregroundStyle(.white.opacity(lit ? 1 : 0.9))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if !showsDetail {
                    GeometryReader { bounds in
                        NookKey(tint: id == "folder" ? .blue : color, lit: lit,
                                radius: min(bounds.size.width, bounds.size.height) * 0.3)
                    }
                } else if lit {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(tint.opacity(0.13))
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(tint.opacity(0.35)) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.93))
        .overlay(alignment: .topTrailing) {
            if !showsDetail, !preview, let badge = NotchController.tool(id)?.badge {
                Text(badge).font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(.black).padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(tint, in: .capsule).padding(4)
                    .allowsHitTesting(false)
            }
        }
        .offset(y: Motion.moves && lit && !showsDetail ? -2 : 0)
        .scaleEffect(Motion.moves && lit && !showsDetail ? 1.045 : 1)
        .animation(Motion.tile, value: lit)
        .overlay {
            if id == "timer", !showsDetail, !preview, let timer = model.tool(id) as? TimerTool {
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
        .shadow(color: tint.opacity(0.30), radius: 7, y: 1)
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
            } else if state.entry == .task || state.entry == .note {
                let note = state.entry == .note
                NotchHeading(icon: note ? "note.text" : "checklist", tint: note ? .yellow : .mint,
                             title: note ? "New note" : "New task", detail: "Press Return to save in Plan")
            } else if state.entry == nil && page == .focus {
                NotchHeading(icon: "scope", tint: .orange, title: "Focus",
                             detail: timerTool?.soonest == nil ? "Choose a session or take five" : "Manage active timers")
            } else if state.entry == nil && page == .today {
                NotchTodayHeader()
            } else if state.entry == nil && page == .tray {
                NotchTrayHeader(tray: tray)
            } else if state.entry == nil && page == .more {
                if state.search != nil {
                    NotchToolSearch(state: state)
                } else {
                    NotchHeading(icon: "square.grid.2x2", tint: .orange, title: "All Tools", detail: "Type to search · Return to open")
                    smallButton("magnifyingglass", "Find a tool  ⌘F") { model.notch.findTools() }
                }
            } else if state.entry == nil && page == .media && (source != nil || video == nil) {
                MusicControls(app: source ?? MusicApp.preferred, titles: titles)
                    .id(source ?? MusicApp.preferred)
            } else if let timer, let timerTool, video == nil || !prefersVideo {
                timerStatus(timer, tool: timerTool)
            } else if let video {
                videoStatus(video).id(video.state.id)
            } else {
                Group {
                    if let id = state.entry.map({ $0 == .timer ? "timer" : "float" }) ?? highlighted, let tool = NotchController.tool(id) {
                        tool.glyph(size: 19).foregroundStyle(tool.tint.mix(with: .white, by: 0.32).gradient)
                    } else {
                        Image(systemName: "folder.fill").font(.system(size: 19, weight: .medium)).foregroundStyle(.white.gradient)
                    }
                }
                    .id(highlighted)
                    .transition(.opacity)
                    .frame(width: 37, height: 37)
                    .shadow(color: .white.opacity(0.19), radius: 8)
                    .accessibilityHidden(true)
                idleHeadline
            }
            if timer != nil && video != nil {
                smallButton(preferPlayer ? "timer" : "pip", preferPlayer ? "Show timer" : "Show playback") {
                    preferPlayer.toggle()
                }
            } else if page != .media || state.entry != nil {
                smallButton("gearshape", "Notch & Island settings  ⌘,") { model.notch.hide(); model.settings.show("notch") }
            }
            smallButton("xmark", "Close Quick Actions") { model.notch.hide() }
        }
        .animation(Motion.layout, value: preferPlayer)
        .animation(Motion.layout, value: timer?.id)
        .animation(Motion.layout, value: video?.state.id)
    }

    private var idleHeadline: some View {
        let active = state.entry.map { $0 == .timer ? "timer" : "float" } ?? highlighted
        let tool = active.flatMap { NotchController.tool($0) }
        let key = tool.flatMap { Shortcut(stored: Pref.string($0.shortcutKey)) }
        let name = active == "folder" ? "Tools" : active.flatMap(NotchController.destination)?.name ?? tool?.name ?? "Nook"
        let detail = switch active {
        case "folder": "Type to search · Arrow keys to browse"
        case "float": state.entry == nil ? "⌥-click to float a copied link" : "Press Return to open"
        case "feeds": "⌥-click for " + (primary == "x" ? "Pinterest" : "X")
        case "book": "Open your current book"
        case "timer": state.entry == nil ? "Pull down to set the time" : "Choose a preset or type a time"
        default: tool != nil ? "Open " + name : (edgeDrop ? "Paste a link with ⌘V or drop a video" : "Your quick actions")
        }
        return headline(name + (key.map { "  " + $0.label } ?? ""), detail: detail)
            .contentTransition(.opacity)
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
            .buttonStyle(PressableStyle())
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
    @State private var text = ""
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
        .buttonStyle(PressableStyle())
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
                .onAppear { focused = true }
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
                Picker("Layout", selection: $compact) {
                    Text("Roomy").tag(false)
                    Text("Compact").tag(true)
                }.pickerStyle(.segmented)
                if !compact { Toggle("Show timer, video and track titles", isOn: $titles) }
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
        let menuHeight: CGFloat = 22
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
                    NotchContent(state: sample, neck: floating ? 0 : camera, compact: compact,
                                 fromIsland: floating, preview: true, previewTimer: floating || activity ? example.timer : nil)
                        .frame(maxWidth: size.width)
                    if floating && !sample.open, let screen = NSScreen.main {
                        IslandPill(status: example, screen: screen, preview: true)
                            .transition(.opacity)
                    }
                    if !sample.open {
                        Label("Click to expand", systemImage: "cursorarrow.click")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.top, floating ? 52 : 28)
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
