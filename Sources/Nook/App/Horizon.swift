import SwiftUI
import NookCore

enum Sky: String, CaseIterable, Identifiable {
    case automatic = "Daylight", apricot = "Ember", twilight = "Iris", lunar = "Moonrise"
    var id: Self { self }
    func resolved(at date: Date) -> Self {
        guard self == .automatic else { return self }
        switch Calendar.current.component(.hour, from: date) {
        case 6..<17: return .apricot
        case 17..<21: return .twilight
        default: return .lunar
        }
    }
    var glow: Color {
        switch self {
        case .automatic, .apricot: Color(red: 1, green: 0.52, blue: 0.24)
        case .twilight: Color(red: 1, green: 0.46, blue: 0.47)
        case .lunar: Color(red: 0.38, green: 0.74, blue: 1)
        }
    }
    var sky: Color {
        switch self {
        case .automatic, .apricot: Color(red: 0.53, green: 0.21, blue: 0.12)
        case .twilight: Color(red: 0.32, green: 0.21, blue: 0.58)
        case .lunar: Color(red: 0.07, green: 0.21, blue: 0.44)
        }
    }
    var light: Color { glow.mix(with: .white, by: 0.44) }
}

/// Normalized drawing coordinates keep the sun and drag target aligned at every width.
struct HorizonScene: View, Animatable {
    var sky: Sky
    var position: Double
    var depth: Double
    var drift: Double
    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(position, .init(depth, drift)) }
        set { position = newValue.first; depth = newValue.second.first; drift = newValue.second.second }
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let ground = Color(red: 0.032, green: 0.034, blue: 0.052)
            let sun = CGPoint(x: w * (0.48 + 0.41 * position) + drift * 2,
                              y: h * (0.46 - 0.094 * sin(position * .pi) + depth * 0.18))
            let radius = min(h * 0.106, w * 0.06)
            let full = Path(CGRect(origin: .zero, size: size))
            context.fill(full, with: .linearGradient(Gradient(colors: [.black, sky.sky.opacity(0.72), sky.glow, ground]),
                                                    startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.91)))
            context.fill(full, with: .radialGradient(Gradient(colors: [sky.light, sky.glow.opacity(0.85), .clear]),
                                                     center: sun, startRadius: 1, endRadius: w * 0.34))
            for i in 1...49 {
                let x = (Double(i * 271 % 503) / 503) * w
                let y = (Double(i * i * 13 % 179) / 179) * h * 0.43
                let dot = CGRect(x: x, y: y, width: i % 7 == 0 ? 1.5 : 0.85, height: i % 7 == 0 ? 1.5 : 0.85)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.18 + Double(i % 5) * 0.085)))
            }
            let disc = CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)
            for inset in [7.0, 17, 30] {
                context.stroke(Path(ellipseIn: disc.insetBy(dx: -inset, dy: -inset)),
                               with: .color(.white.opacity(0.18 - inset * 0.004)), lineWidth: 0.65)
            }
            let globe = Path(ellipseIn: disc)
            let highlight = CGPoint(x: sun.x - radius * 0.33 + drift * 4, y: sun.y - radius * 0.53)
            context.fill(globe, with: .radialGradient(Gradient(stops: [
                .init(color: .white, location: 0), .init(color: sky.light, location: 0.41),
                .init(color: sky.glow, location: 0.68), .init(color: sky.light, location: 0.91),
                .init(color: .white, location: 1)]), center: highlight, startRadius: 0, endRadius: radius * 1.6))
            context.stroke(globe, with: .linearGradient(Gradient(colors: [.white, .white.opacity(0.2), .white]),
                                                       startPoint: highlight, endPoint: CGPoint(x: sun.x, y: disc.maxY)), lineWidth: 1)
            let glint = CGRect(x: highlight.x - radius * 0.23, y: highlight.y - radius * 0.12,
                               width: radius * 0.49, height: radius * 0.2)
            context.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.57)))
            // Peaks change parallax at different rates. The nearest foothills flow into the controls.
            for layer in 0..<5 {
                let z = Double(layer)
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for i in 0...168 {
                    let u = Double(i) / 168
                    let x = u + drift * (0.004 + z * 0.004) + z * 0.31
                    let roll = sin(11 * x + z) * 0.047 + cos(23 * x) * 0.024 + sin(52 * x) * 0.011
                    let rock = cos(x * 109) * sin(87 * x) * 0.008 + sin(x * 231) * 0.004
                    let y = 0.494 + z * 0.058 + roll + rock + depth * 0.14
                    ridge.addLine(to: CGPoint(x: u * w, y: h * y))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                let ink = sky.sky.mix(with: ground, by: 0.18 + z * 0.2)
                context.fill(ridge, with: .linearGradient(Gradient(colors: [ink.mix(with: sky.glow, by: 0.27 - z * 0.055), ink]),
                    startPoint: CGPoint(x: sun.x, y: h * 0.38), endPoint: CGPoint(x: w, y: h * 0.72)))
            }
            context.fill(full, with: .linearGradient(Gradient(stops: [.init(color: ground.opacity(0.94), location: 0),
                .init(color: ground.opacity(0.64), location: 0.32), .init(color: .clear, location: 0.76)]),
                startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
            context.fill(full, with: .linearGradient(Gradient(stops: [
                .init(color: .black, location: 0), .init(color: .black.opacity(0.52), location: 0.18),
                .init(color: .clear, location: 0.38), .init(color: .clear, location: 0.58),
                .init(color: ground, location: 0.79)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SoftPress: ButtonStyle {
    var tint: Color = .white
    var radius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, down: configuration.isPressed, tint: tint, radius: radius)
    }
    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let down: Bool
        let tint: Color
        let radius: CGFloat
        @State private var over = false
        var body: some View {
            label.contentShape(.rect)
                .background(tint.opacity(down ? 0.21 : over ? 0.12 : 0), in: .rect(cornerRadius: radius))
                .scaleEffect(Motion.moves ? (down ? 0.935 : over ? 1.035 : 1) : 1)
                .offset(y: Motion.moves && over && !down ? -1 : 0)
                .onHover { over = $0 }
                .animation(Motion.press, value: down)
                .animation(Motion.spring(0.23, bounce: 0.08), value: over)
        }
    }
}

extension NotchController.Page {
    var symbol: String {
        switch self {
        case .home: "sun.horizon.fill"
        case .today: "checklist"
        case .media: "waveform"
        case .tray: "tray"
        case .more: "magnifyingglass"
        case .focus: "scope"
        }
    }
}

struct HorizonBar: View {
    let state: NotchController.Presentation
    let sky: Sky
    let files: Bool
    let gap: CGFloat
    let offset: CGFloat
    @Namespace private var lens
    @State private var hover: NotchController.Page?
    private var notch: NotchController { AppModel.shared.notch }

    var body: some View {
        GeometryReader { proxy in
            if gap > 0 {
                let side = (proxy.size.width - gap) / 2
                HStack(spacing: 0) {
                    HStack(spacing: 2) {
                        if side + offset >= 120 { menu }
                        ForEach([NotchController.Page.home, .today, .media]) { tab($0) }
                    }
                    .frame(width: side + offset, alignment: .center)
                    Color.clear.frame(width: gap).contentShape(.rect)
                        .onTapGesture { notch.clickTopEdge(on: notch.screen, modifiers: NSEvent.modifierFlags) }
                    HStack(spacing: 2) {
                        ForEach([NotchController.Page.tray, .more, .focus]) { tab($0) }
                        if side - offset >= 117 { close }
                    }
                    .frame(width: side - offset, alignment: .center)
                }
                .frame(height: proxy.size.height)
                .contextMenu { NotchAccessMenu() }
            } else {
                HStack(spacing: 3) {
                    ForEach(NotchController.Page.allCases) { tab($0) }
                    Spacer(minLength: 1)
                    menu
                    close
                }.frame(height: proxy.size.height)
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .animation(Motion.layout, value: state.page)
    }

    @ViewBuilder private func tab(_ item: NotchController.Page) -> some View {
        let chosen = item == state.page
        Button {
            if item == .more { notch.findTools() }
            else { notch.select(item) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.symbol).font(.system(size: 14, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        if item == .tray && files {
                            Circle().fill(Color.cyan).frame(width: 5, height: 5).offset(x: 3, y: -2)
                        }
                    }
                if chosen && gap == 0 {
                    Text(item == .more ? "Tools" : item.rawValue)
                        .font(.system(size: 12, weight: .semibold)).transition(.opacity)
                }
            }
            .lineLimit(1).foregroundStyle(chosen ? sky.light : .white.opacity(hover == item ? 1 : 0.7))
            .padding(.horizontal, chosen && gap == 0 ? 10 : 0)
            .frame(minWidth: gap > 0 ? 25 : 31, minHeight: 27)
            .background {
                if chosen {
                    let pill = GlassLens(tint: sky.light, lit: false)
                    if Motion.moves { pill.matchedGeometryEffect(id: "nav", in: lens) } else { pill }
                }
            }
        }
        .buttonStyle(SoftPress(radius: 16))
        .onHover { hover = $0 ? item : (hover == item ? nil : hover) }
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(item.rawValue + "  ⌘" + String((NotchController.Page.allCases.firstIndex(of: item) ?? 0) + 1))
    }

    private var menu: some View {
        Menu {
            NotchAccessMenu()
        } label: {
            Image(systemName: "ellipsis").frame(width: 26, height: 28).contentShape(.rect)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Nook menu")
    }

    private var close: some View {
        Button { notch.hide() } label: {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26)
        }.buttonStyle(SoftPress(radius: 13)).accessibilityLabel("Close Nook").help("Close Nook")
    }
}

/// Drag across the skyline to compose a session. Releasing only opens the review step.
struct HorizonClock: View {
    let sky: Sky
    let compact: Bool
    @Binding var dial: Int?
    @State private var over = false
    private var notch: NotchController { AppModel.shared.notch }
    var body: some View {
        GeometryReader { proxy in
            TimelineView(.everyMinute) { tick in
                let now = tick.date
                let time = now.formatted(date: .omitted, time: .shortened)
                let day = now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
                VStack(alignment: .leading, spacing: 3) {
                    Text(dial.map { "\($0) min" } ?? time)
                        .font(.system(size: compact ? 35 : 46, weight: .medium, design: .rounded))
                        .tracking(-1.9).monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
                        .contentTransition(Motion.moves ? .numericText() : .opacity)
                    Text(dial.map { "Until " + now.addingTimeInterval(Double($0 * 60)).formatted(date: .omitted, time: .shortened) } ?? day)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(sky.light)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(width: proxy.size.width * 0.53, height: proxy.size.height, alignment: .leading)
                .shadow(color: .black.opacity(0.35), radius: 6)
            }
            HStack(spacing: 3) {
                ForEach(Horizon.stops, id: \.self) { value in
                    Capsule().fill(value == dial ? .white : .white.opacity(0.52))
                        .frame(width: 2, height: value == dial ? 14 : value % 15 == 0 ? 8 : 4)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomTrailing)
            .padding(.trailing, 12).offset(x: -24, y: -3)
            .opacity(over || dial != nil ? 1 : 0)
        }
        .foregroundStyle(.white).contentShape(.rect)
        .onHover { over = $0 }
        .animation(Motion.press, value: over)
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard abs(value.translation.width) > 3 || dial != nil else { return }
            let fraction = (value.location.x / max(1, width) - 0.48) / 0.45
            let step = Horizon.minutes(at: fraction)
            if step != dial {
                if dial != nil && step % 15 == 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                withAnimation(Motion.moves ? Motion.tick : nil) { dial = step }
            }
        }.onEnded { value in
            defer { dial = nil }
            if let dial {
                if value.location.y > -12 && value.location.y < height + 12 { notch.prepareFocus(dial) }
            } else if abs(value.translation.height) < 6 { notch.select(.focus) }
        })
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { width = $0.width; height = $0.height }
        .onDisappear { dial = nil }
        .help("Drag the sky to set minutes · Click for Focus")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Open Focus to set a timer")
        .accessibilityAction { notch.select(.focus) }
    }
    @State private var width: CGFloat = 1
    @State private var height: CGFloat = 1
}
