import NookCore
import SwiftUI

/// The body widens along the underside of the menu bar and extends down from the camera.
nonisolated struct NotchSilhouette: Shape {
    let neck: CGFloat
    var progress: CGFloat = 1
    var fromIsland = false
    var neckOffset: CGFloat = 0
    var height: CGFloat? = nil

    private var expansion: NotchLayout.Expansion { .init(progress: progress) }

    func panelHeight(in height: CGFloat) -> CGFloat {
        min(height, max(0, self.height ?? height))
    }

    func path(in bounds: CGRect) -> Path {
        let rect = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
                          height: panelHeight(in: bounds.height))
        guard !rect.isEmpty else { return Path() }
        let p = min(1, max(0, progress))
        if neck <= 0 {
            if fromIsland {
                let pill = NotchLayout.islandSize
                let startWidth = min(pill.width, rect.width)
                let width = startWidth + (rect.width - startWidth) * expansion.spread
                let height = expansion.depth(in: rect.height, collapsed: pill.height)
                let frame = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
                return Path(roundedRect: frame, cornerRadius: 16 + 16 * expansion.unfold, style: .continuous)
            }
            let inset = 1 - p
            let floating = rect.insetBy(dx: rect.width * inset * 0.04, dy: rect.height * inset * 0.04)
            return Path(roundedRect: floating, cornerRadius: 28, style: .continuous)
        }
        let geometry = NotchLayout.CameraShape(bounds: rect, neck: neck, offset: neckOffset,
                                               progress: p, fromActivity: fromIsland)
        let top = rect.minY
        let topLeft = geometry.top.lowerBound, topRight = geometry.top.upperBound
        let left = geometry.sides.lowerBound, right = geometry.sides.upperBound
        let bottom = geometry.bottom, radius = geometry.radius
        let leftJoin = top + geometry.leftFlareDepth, rightJoin = top + geometry.rightFlareDepth
        let handle: CGFloat = 0.64
        let cornerControl = radius * (1 - handle)
        var path = Path()
        path.move(to: CGPoint(x: topLeft, y: top))
        path.addLine(to: CGPoint(x: topRight, y: top))
        path.addCurve(to: CGPoint(x: right, y: rightJoin),
                      control1: CGPoint(x: topRight - (topRight - right) * handle, y: top),
                      control2: CGPoint(x: right, y: rightJoin - geometry.rightFlareDepth * handle))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addCurve(to: CGPoint(x: right - radius, y: bottom),
                      control1: CGPoint(x: right, y: bottom - cornerControl),
                      control2: CGPoint(x: right - cornerControl, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addCurve(to: CGPoint(x: left, y: bottom - radius),
                      control1: CGPoint(x: left + cornerControl, y: bottom),
                      control2: CGPoint(x: left, y: bottom - cornerControl))
        path.addLine(to: CGPoint(x: left, y: leftJoin))
        path.addCurve(to: CGPoint(x: topLeft, y: top),
                      control1: CGPoint(x: left, y: leftJoin - geometry.leftFlareDepth * handle),
                      control2: CGPoint(x: topLeft + (left - topLeft) * handle, y: top))
        path.closeSubpath()
        return path
    }
}

struct NotchSurface: ViewModifier {
    let neck: CGFloat
    let expanded: Bool
    let ready: Bool
    var fromIsland = false
    var neckOffset: CGFloat = 0
    var continuous = false
    var height: CGFloat? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let moves = Motion.moves
        content.modifier(Reveal(progress: expanded || !moves ? 1 : 0, height: height ?? 0,
                                usesHeight: height != nil, surface: self, moves: moves))
            .opacity(moves || expanded ? 1 : 0)
    }

    private struct Reveal: ViewModifier, Animatable {
        var progress: CGFloat
        var height: CGFloat
        let usesHeight: Bool
        let surface: NotchSurface
        let moves: Bool

        var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { AnimatablePair(progress, moves ? height : 0) }
            set {
                progress = newValue.first
                if moves { height = newValue.second }
            }
        }

        func body(content: Content) -> some View {
            let p = min(1, max(0, progress))
            let attached = surface.neck > 0
            let shape = NotchSilhouette(neck: surface.neck, progress: p, fromIsland: surface.fromIsland,
                                        neckOffset: surface.neckOffset, height: usesHeight ? height : nil)
            let attachedOrIsland = attached || surface.fromIsland
            let expansion = NotchLayout.Expansion(progress: p)
            if surface.continuous && FrameProbe.isRecording { FrameProbe.values["notch"] = p }
            let foreground = attachedOrIsland ? expansion.foregroundOpacity : p
            let shell = attachedOrIsland ? 1 : min(1, p * 2)
            return content
                .offset(y: !attachedOrIsland && moves ? -4 * (1 - p) : 0)
                .opacity(foreground)
                .background {
                    GeometryReader { proxy in
                        surface.finish(shape: shape)
                            .frame(height: shape.panelHeight(in: proxy.size.height))
                    }
                    .allowsHitTesting(false)
                }
                .overlay {
                    surface.rim(shape: shape)
                        .allowsHitTesting(false)
                }
                .clipShape(shape)
                .shadow(color: .black.opacity(surface.continuous ? 0.40 * p : 0.52), radius: attached ? 5 : 8, y: 4)
                .offset(y: !attachedOrIsland && moves ? -5 * (1 - p) : 0)
                .opacity(shell)
        }
    }

    private var active: Color { ready ? .mint : Color(red: 0.52, green: 0.62, blue: 1) }

    private func finish(shape: NotchSilhouette) -> some View {
        let solid = reduceTransparency || contrast == .increased
        return ZStack {
            if continuous {
                if !solid {
                    Color.clear.glassEffect(.regular, in: shape)
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.035),
                                           .init(color: .black.opacity(0.96), location: 0.36),
                                           .init(color: .black.opacity(0.92), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [.white.opacity(0.055), .clear],
                                   center: UnitPoint(x: 0.69, y: 1.1), startRadius: 0, endRadius: 132)
                } else {
                    Color.black
                }
            } else {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: 0.12),
                                       .init(color: Color(white: 0.054), location: 0.6),
                                       .init(color: Color(white: 0.083), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [active.opacity(ready ? 0.22 : 0.11), .clear],
                               center: UnitPoint(x: 0.18, y: 1), startRadius: 0, endRadius: 190)
                if neck > 0 {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.11),
                                           .init(color: .clear, location: 0.25)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }

    private func rim(shape: NotchSilhouette) -> some View {
        let increased = contrast == .increased
        let weight = increased ? 1.9 : 1.4
        let light = increased ? 0.46 : 0.26
        let bottom: Color = ready ? active.opacity(increased ? 0.68 : 0.38) : .white.opacity(increased ? 0.38 : 0.23)
        let stops: [Gradient.Stop] = continuous ? [
            .init(color: neck > 0 ? .clear : .white.opacity(light), location: 0),
            .init(color: neck > 0 ? .clear : .white.opacity(light), location: 0.010),
            .init(color: .white.opacity(light), location: 0.06),
            .init(color: .white.opacity(light * 0.33), location: 0.39),
            .init(color: .white.opacity(light * 0.38), location: 0.76),
            .init(color: bottom, location: 1)
        ] : [
            .init(color: neck > 0 ? .clear : .white.opacity(increased ? 0.62 : 0.22), location: 0),
            .init(color: neck > 0 ? .clear : .white.opacity(increased ? 0.31 : 0.11), location: 0.11),
            .init(color: .white.opacity(increased ? 0.34 : 0.12), location: 0.26),
            .init(color: active.opacity(ready ? 0.78 : 0.27), location: 1)
        ]
        return GeometryReader { proxy in
            shape.stroke(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom),
                         lineWidth: continuous ? weight : (ready ? 2.8 : 1.6))
                .frame(height: shape.panelHeight(in: proxy.size.height))
        }
    }
}

/// Keep settings and tools reachable in compact mode with the status icon hidden.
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
        Button("All Tools", systemImage: "square.grid.2x2") {
            if !model.notch.isOpen { model.notch.show(takeFocus: true) }
            model.notch.select(.more)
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
    @State private var chosenVideo: UUID?
    @Environment(\.redactionReasons) private var redaction
    private var home: [String] { NotchController.homeTools(arrangement) }
    private var tray: NotchController.Tray { model.notch.tray }
    private var page: NotchController.Page { state.page }
    private var model: AppModel { .shared }
    private var expanded: Bool { preview ? state.open : state.expanded }

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width, height: state.contentHeight ?? proxy.size.height)
            let layout = NotchLayout.Content(size: size, compact: compact, attached: neck > 0,
                                             home: page == .home, section: state.entry == nil ? sectionName : "Entry")
            let side = min(neck > 0 ? 8 : 12, layout.inset / 2, max(0, (size.width - neck) / 2 - abs(neckOffset)))
            let lowerEdge = min(12, layout.bottom / 2)
            let workspaceDrag = layout.homeTray != nil && state.entry == nil && state.acceptsDrop == true
            VStack(spacing: 0) {
                NotchTabs(state: state, labeled: size.width - 2 * layout.inset >= 530, fileCount: preview ? 0 : tray.items.files.count)
                    .frame(height: layout.tabs)
                ZStack(alignment: .top) {
                    if let entry = state.entry {
                        Group {
                            if entry == .task || entry == .note {
                                NotchComposer(state: state, note: entry == .note)
                            } else {
                                NotchEntry(kind: entry, narrow: size.width < 350)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: layout.body)
                        .id(state.entryID)
                        .transition(.opacity)
                    } else {
                        VStack(spacing: 0) {
                            if page != .home {
                                if layout.header > 0 { header.frame(height: layout.header) }
                                if layout.timeline > 0 { activityLine.frame(height: layout.timeline) }
                            }
                            pageBody(layout: layout).frame(height: layout.body)
                        }
                        .frame(maxWidth: .infinity)
                        .id(page)
                        .transition(.opacity)
                    }
                }
                .frame(height: layout.header + layout.timeline + layout.body, alignment: .top)
            }
            .padding(.horizontal, layout.inset - side)
            .padding(.top, layout.top)
            .padding(.bottom, layout.bottom - lowerEdge)
            .opacity(state.acceptsDrop == nil || workspaceDrag ? 1 : 0)
            .overlay {
                if let accepted = state.acceptsDrop, !workspaceDrag {
                    NotchDropLabel(accepted: accepted, park: state.trayDrop).padding(.horizontal, 22)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .modifier(NotchSurface(neck: neck, expanded: expanded, ready: state.acceptsDrop == true,
                                   fromIsland: fromIsland, neckOffset: neckOffset, continuous: true,
                                   height: size.height - lowerEdge))
            .padding(.horizontal, side)
            .padding(.bottom, lowerEdge)
        }
        .environment(\.colorScheme, .dark)
        .animation(Motion.press, value: state.acceptsDrop)
        // Transfer observation explicitly. A reused SwiftUI background can keep the
        // previous player's lifecycle callbacks when only its identity changes.
        .onChange(of: expanded ? visiblePlayback : nil, initial: true) { previous, current in
            if previous !== current { previous?.watchFromNotch(false) }
            current?.watchFromNotch(true)
        }
        .onDisappear { visiblePlayback?.watchFromNotch(false) }
        .onChange(of: visibleVideos.map(\.state.id)) { before, after in
            if let chosenVideo, !after.contains(chosenVideo) { self.chosenVideo = nil }
            if !preview, (before.count > 1) != (after.count > 1) {
                model.notch.resizeMediaIfNeeded()
            }
        }
    }

    private var activityLine: some View {
        Group {
            if let player = visiblePlayback, player.video.duration != nil, !player.video.ad {
                VideoTimeline(c: player, compact: true).id(player.state.id)
            } else {
                Rectangle().fill(.white.opacity(0.115)).frame(height: 1)
            }
        }
    }

    @ViewBuilder private func pageBody(layout: NotchLayout.Content) -> some View {
        switch page {
        case .home:
            let primaryHeight: CGFloat = compact ? 66 : 84
            let gap: CGFloat = layout.homeTray != nil ? 10 : (compact ? 6 : 8)
            VStack(spacing: gap) {
                Group {
                    if activeTimer != nil || activeVideo != nil {
                        VStack(spacing: 2) {
                            header.frame(height: compact ? 44 : 54)
                            activityLine.frame(height: compact ? 18 : 22)
                        }
                    } else {
                        NotchGlance(state: state, compact: compact, preview: preview, hasWorkspace: layout.homeTray != nil)
                    }
                }
                .frame(height: primaryHeight)
                .overlay {
                    if layout.homeTray != nil && state.acceptsDrop == true && !state.trayDrop {
                        Label("Open in Float", systemImage: "rectangle.on.rectangle")
                            .font(.headline).foregroundStyle(.mint)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black, in: .rect(cornerRadius: 16))
                            .allowsHitTesting(false)
                    }
                }

                if layout.homeTray != nil {
                    NotchWorkspace(state: state, preview: preview)
                        .frame(height: 86)
                        .overlay(alignment: .trailing) {
                            if let well = layout.homeTray, state.trayDrop && state.acceptsDrop == true {
                                RoundedRectangle(cornerRadius: 16).strokeBorder(.cyan, lineWidth: 2)
                                    .frame(width: well.width, height: well.height)
                                    .padding(.trailing, 4).allowsHitTesting(false)
                            }
                        }
                }
                HStack(spacing: 4) {
                    ForEach(home, id: \.self) { id in
                        if id == "folder" && !preview {
                            shortcut(id, showsDetail: false)
                                .contextMenu { NotchAccessMenu() }
                        } else {
                            shortcut(id, showsDetail: false)
                        }
                    }
                }
                .frame(height: layout.shortcutHeight)
            }
        case .more:
            let results = NotchController.directory(matching: state.search)
            if results.isEmpty {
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
                                        let name = current == "folder" ? "Search" : NotchController.shortcutName(current)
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
        case .today, .media, .tray:
            sectionBody
        }
    }

    @ViewBuilder private var sectionBody: some View {
        switch page {
        case .today: NotchToday()
        case .tray: NotchTray(tray: tray, dropEnabled: edgeDrop)
        case .media:
            let videos = visibleVideos
            VStack(spacing: 0) {
                if videos.count > 1 {
                    NotchVideoPicker(videos: videos, selected: source == nil ? floatVideo?.state.id : nil,
                                     titles: showMediaTitles) { id in
                        guard state.open, page == .media, state.entry == nil,
                              visibleVideos.contains(where: { $0.state.id == id }) else { return }
                        chosenVideo = id
                        source = nil
                    }
                    .frame(height: NotchLayout.pickerHeight(compact: compact))
                }
                NotchSources(source: $source, video: floatVideo, showFloat: showFloat)
                    .frame(maxHeight: .infinity)
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func shortcut(_ id: String, showsDetail: Bool) -> some View {
        if id == "folder" {
            shortcut(id, "Search", "magnifyingglass", .white, "Search all tools  ⌘F", showsDetail: showsDetail)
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
        return Button { model.notch.activate(id, keyboard: NSApp.currentEvent?.type == .keyDown) } label: {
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
                } else if id == "book", !preview, let book = model.tool(id) as? BookTool {
                    NotchBookLabel(book: book, compact: compact, tint: tint, lit: lit)
                } else {
                    VStack(spacing: 4) {
                        glyph(id, icon: icon, size: compact ? 16 : 20, tint: tint)
                            .opacity(lit ? 1 : 0.8)
                        Text(name)
                            .font(.system(size: compact ? 10.5 : 12, weight: .medium))
                            .opacity(lit ? 1 : 0.76)
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.74)
            .foregroundStyle(.white.opacity(lit ? 1 : 0.9))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if lit && showsDetail {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(.white.opacity(0.085))
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.26)) }
                } else if lit {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(tint.opacity(0.09))
                        .overlay {
                            if state.highlighted == id && state.hovered == nil {
                                RoundedRectangle(cornerRadius: 13).strokeBorder(tint.opacity(0.42))
                            }
                        }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .overlay {
            if id == "book", !showsDetail, !preview, let book = model.tool(id) as? BookTool {
                TileCatcher(id: id, onPress: { _ in }, onClick: { rect in
                    if let rect, book.swipesOnTile {
                        let point = NSApp.currentEvent.flatMap { event in event.window?.convertPoint(toScreen: event.locationInWindow) }
                        if let point, point.y > rect.midY, abs(point.x - rect.midX) > 13 {
                            book.step(point.x < rect.midX ? -1 : 1)
                            return
                        }
                    }
                    model.notch.activate(id)
                },
                            menu: book.menu, drag: { _ in nil }, acceptsDrop: book.acceptsDrop,
                            drop: { urls in model.notch.hide(); book.drop(urls) },
                            dragFromPoint: { book.swipesOnTile ? ShelfDrag(book, start: $0) : nil })
                    .accessibilityHidden(true)
            } else if id == "timer", !showsDetail, !preview, let timer = model.tool(id) as? TimerTool {
                TileCatcher(id: id, onPress: { pullingTimer = $0 }, onClick: { _ in model.notch.activate(id) },
                            menu: timer.menu, drag: { model.notch.startTimerDrag(timer, from: $0) },
                            acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                            dragEnded: model.notch.endTimerDrag)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(id == "timer" && pullingTimer && Motion.moves ? 0.9 : 1)
        .animation(Motion.press, value: pullingTimer)
        .onHover { inside in
            if inside { state.hovered = id } else if state.hovered == id { state.hovered = nil }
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
        .foregroundStyle(tint)
        .frame(height: size + 3)
        .accessibilityHidden(true)
    }

    private var sectionName: String {
        page == .media && visibleVideos.count > 1 ? NotchLayout.mediaWithPicker : page.rawValue
    }

    private var visibleVideos: [FloatController] {
        guard !preview, showFloat else { return [] }
        return (model.tool("float") as? FloatTool)?.visibleVideos ?? []
    }

    private var floatVideo: FloatController? {
        let videos = visibleVideos
        if let chosenVideo, let selected = videos.first(where: { $0.state.id == chosenVideo }) { return selected }
        return videos.last
    }

    private var showMediaTitles: Bool { titles && !redaction.contains(.privacy) }

    private var activeVideo: FloatController? {
        guard state.entry == nil, page == .home || (page == .media && source == nil) else { return nil }
        return floatVideo
    }

    private var activeTimer: NookTimer? {
        guard page == .home, state.entry == nil else { return nil }
        return preview ? previewTimer : (model.tool("timer") as? TimerTool)?.soonest
    }

    private var visiblePlayback: FloatController? {
        activeTimer == nil || preferPlayer ? activeVideo : nil
    }

    private var header: some View {
        let timerTool = model.tool("timer") as? TimerTool
        let timer = activeTimer
        let video = activeVideo
        return HStack(spacing: 10) {
            if let notice = state.notice {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.mint)
                headline(notice, detail: page == .tray ? "Originals stay in place" : "Saved in Plan")
            } else if page == .today {
                NotchTodayHeader()
            } else if page == .tray {
                NotchTrayHeader(tray: tray)
            } else if page == .more {
                if state.search != nil {
                    NotchToolSearch(state: state)
                } else {
                    NotchHeading(icon: "square.grid.2x2", tint: .orange, title: "All Tools", detail: "Type to search · Return to open")
                    smallButton("magnifyingglass", "Find a tool  ⌘F") { model.notch.findTools() }
                }
            } else if page == .media && video == nil {
                MusicControls(app: source ?? MusicApp.preferred, titles: showMediaTitles)
                    .id(source ?? MusicApp.preferred)
            } else if let timer, let timerTool, visiblePlayback == nil {
                timerStatus(timer, tool: timerTool)
            } else if let video = visiblePlayback {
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
            if timer.owner == nil && !timer.repeats {
                Button { tool.extend(timer.id, by: 300) } label: {
                    Text("+5m").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange).frame(width: 44, height: 34)
                        .background(.orange.opacity(0.13), in: .capsule)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Add five minutes").help("Add five minutes")
                smallButton("stop.fill", "End timer") { tool.stop(timer.id) }
            }
            smallButton(paused ? "play.fill" : "pause.fill", paused ? "Resume timer" : "Pause timer") {
                if paused { tool.resume(timer.id) } else { tool.pause(timer.id) }
            }
        }
    }

    private func videoStatus(_ controller: FloatController) -> some View {
        let video = controller.video
        let title = showMediaTitles ? controller.displayName : (video.paused ? "Video paused" : "Now playing")
        let time = VideoTime.format(video.time) + (video.duration.map { "  /  " + VideoTime.format($0) } ?? "")
        return Group {
            Button { model.notch.hide(); controller.bringForward() } label: {
                headline(title, detail: time).monospacedDigit()
            }
            .buttonStyle(PressableStyle())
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
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                Button { model.notch.back() } label: {
                    Image(systemName: "chevron.backward").font(.system(size: 14, weight: .semibold))
                        .frame(width: 30, height: 36)
                }
                .help("Back to quick actions (Esc)").accessibilityLabel("Back to quick actions")
                input.layoutPriority(1)
                Button { submit(query) } label: {
                    Image(systemName: timer ? "play.fill" : "arrow.up.right").font(.system(size: 14, weight: .bold))
                        .frame(width: 36, height: 36)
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
                        .frame(width: 30, height: 36)
                }
                .help("More options").accessibilityLabel("More options")
            }
            HStack(spacing: 6) {
                if !timer && query.isEmpty {
                    Button(action: openCopiedLink) {
                        HStack(spacing: 4) {
                            Image(systemName: "clipboard")
                            if !narrow || error == nil { Text(narrow ? "Copied Link" : "Open Copied Link").lineLimit(1) }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 30)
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
                                    .foregroundStyle(.orange).frame(width: 46, height: 30)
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
                        .padding(.horizontal, 8).frame(height: 30)
                        .background(.white.opacity(0.095), in: .capsule)
                    }
                    .help("Play media or preview a document").accessibilityLabel("Float File")
                }
            }
            .frame(height: 30)
            .padding(.leading, 38)
            .padding(.trailing, narrow ? 0 : 38)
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
                .textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).focused($focused)
                .accessibilityLabel(timer ? "Timer duration or end time" : "Link or YouTube search")
                .accessibilityHint(error ?? "Press Return to confirm")
                .onSubmit { submit(query) }
                .onAppear { focused = true }
        }
        .padding(.horizontal, 13).frame(height: 36)
        .background(.white.opacity(0.09), in: .capsule)
        .overlay { Capsule().strokeBorder(error == nil ? Color.white.opacity(focused ? 0.44 : 0.2) : .orange) }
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

private struct NotchBookLabel: View {
    let book: BookTool
    let compact: Bool
    let tint: Color
    let lit: Bool
    @AppStorage(Pref.bookTileTitle) private var titles = true

    var body: some View {
        let multiple = book.swipesOnTile
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if multiple { Image(systemName: "chevron.left") }
                Image(systemName: book.symbol)
                    .font(.system(size: compact ? 16 : 20, weight: .medium))
                    .foregroundStyle(tint)
                    .offset(x: Motion.moves ? tanh(book.drag / 60) * 10 : 0)
                if multiple { Image(systemName: "chevron.right") }
            }
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(tint)
            .opacity(lit ? 1 : 0.8)
            Text(multiple && titles ? book.state.current?.title ?? "Book" : "Book")
                .font(.system(size: compact ? 10.5 : 12, weight: .medium))
                .opacity(lit ? 1 : 0.76)
                .lineLimit(1).truncationMode(.tail)
                .privacySensitive()
                .id(book.state.currentID)
        }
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
    @AppStorage(Pref.notchTaskTitle) private var taskTitle = false
    @AppStorage(Pref.notchHoverDelay) private var hoverDelay = 0.11
    @AppStorage(Pref.hideNookIcon) private var hideIcon = true
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage(Pref.preferIsland) private var preferIsland = false
    @AppStorage(Pref.notchActivity) private var activity = true
    @AppStorage(Pref.quickTools) private var arrangement = QuickLayout.defaults
    @AppStorage(Pref.notchCompact) private var compact = false
    @AppStorage(Pref.notchTitles) private var titles = false
    @AppStorage(Pref.menuBarClick) private var action = NookClick.quick.rawValue
    @AppStorage(Pref.menuBarHide) private var hideIcons = false
    @AppStorage("float.edgeDrop") private var drop = true
    @State private var rectangular = NSScreen.main?.nookCutout == nil
    private var floating: Bool { rectangular || preferIsland }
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
                    Note("Move straight up for a faster open. Swipe down over the camera or island to open, or up on the top controls to close.")
                }
                Toggle("Use the notch only", isOn: $hideIcon).disabled(mode == "off")
                Note("Swipe sideways with two fingers to change sections. Right-click the camera for settings. Notch only hides the launcher, pins and Stats readout. The launcher returns if no notch or permanent island is available.")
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
                    Toggle(hideIcon ? "Show activity below the camera" : "Show activity in the menu bar", isOn: $activity).disabled(mode == "off")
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
                    Note(hideIcon ? "Timers and Float appear under the camera. Click to expand, or use the right button to pause and resume." : "Timers and Float appear in the menu bar. Click to expand, or use the right button to pause and resume.")
                } else if island != "never" {
                    Note("Click the island to expand. During a timer or video, use the button on the right to pause or resume.")
                }
                Picker("Layout", selection: $compact) {
                    Text("Roomy").tag(false)
                    Text("Compact").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Show timer, video and track titles", isOn: $titles)
                Toggle("Show the next task’s title on Home", isOn: $taskTitle)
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
                        Label("Search", systemImage: "magnifyingglass").tag("folder")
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
                Button("Restore shortcuts") { arrangement = QuickLayout.defaults }
                    .disabled(arrangement == QuickLayout.defaults)
                Note("Choose a section, quick action, tool or saved app. Choosing an item already on Home swaps its position.")
                Note("⌘1–5 switches sections. ⌘L opens Float, ⌘T adds a task and ⌘N writes a note.")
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
            withAnimation(sample.open ? Motion.exit : Motion.notchOpen) {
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
