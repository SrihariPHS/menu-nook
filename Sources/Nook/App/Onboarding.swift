import AppKit
import SwiftUI

/// The first-run tour: a guide cursor glides to each part of Nook (clicking the folder open on
/// the way) while a caption card follows it. Runs once; again from Settings or `nook tour`.
///
/// One click-through window covers the screen and draws the cursor and the card. It takes clicks
/// only while the pointer is over the card, so the rest of the Mac stays usable. Its mouse
/// monitors exist only during the tour.
final class Onboarding {
    private var window: FloatingPanel?
    private var model: TourModel?
    private var monitors: [Any] = []
    private var steps: [TourStep] = []
    /// Guards deferred work: a step's delayed click is dropped if you've moved on.
    private var token = 0

    func startIfFirstRun() {
        guard !Pref.bool(Pref.onboarded) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.start() }
    }

    func start() {
        finish(markDone: false)
        AppModel.shared.folder.close()
        let anchor = AppModel.shared.status.buttonRect
        guard let screen = NSScreen.screens.first(where: { anchor.map($0.frame.intersects) ?? false }) ?? NSScreen.main else { return }
        steps = TourStep.all()
        let model = TourModel(screen: screen.frame)
        let w = FloatingPanel()
        w.level = .popUpMenu // above the folder
        w.ignoresMouseEvents = true
        w.onEscape = { [weak self] in self?.finish() }
        w.host(TourView(model: model, next: { [weak self] in self?.next() }, skip: { [weak self] in self?.finish() }))
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
        self.model = model
        model.cursor = CGPoint(x: screen.frame.width / 2, y: screen.frame.height * 0.42)
        model.cardAnchor = model.cursor // starts where it appears, rather than flying in from a corner
        installMonitors()
        DispatchQueue.main.async {
            withAnimation(Motion.pop) { model.visible = true }
            self.go(to: 0)
        }
    }

    private func next() {
        guard let model else { return }
        model.step + 1 < steps.count ? go(to: model.step + 1) : finish()
    }

    private func go(to index: Int) {
        guard let model, let screen = window?.frame else { return }
        token += 1
        let mine = token
        let step = steps[index]
        withAnimation(Motion.pop) {
            model.step = index
            model.count = steps.count
            model.title = step.title
            model.text = step.text
            model.toggles = step.toggles
            model.button = index == steps.count - 1 ? "Done" : index == 0 ? "Show me" : "Next"
        }
        let target = step.target.rect()
        let point = target.map { CGPoint(x: $0.midX - screen.minX, y: screen.maxY - $0.midY) }
        // The card sits under what's being shown (below the folder for tiles), or in the middle.
        withAnimation(Motion.pop) { model.cardAnchor = cardAnchor(for: step, target: target, in: screen) }
        guard let point else {
            withAnimation(Motion.exit) { model.cursorShown = false }
            return
        }
        // A real pointer travels: a slower, softer spring than UI pops, so it reads as a hand moving.
        let travel: Animation = Motion.moves ? .spring(duration: 0.75, bounce: 0.12) : .easeOut(duration: 0.15)
        withAnimation(travel) {
            model.cursorShown = true
            model.cursor = point
        }
        guard step.clicks else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, mine == token else { return }
            withAnimation(Motion.press) { model.pressing = true }
            model.ripple += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                withAnimation(Motion.press) { model.pressing = false }
                guard mine == self.token else { return }
                step.click?()
                // Tiles appear only once the folder has opened: point at the next thing after.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if mine == self.token { self.next() }
                }
            }
        }
    }

    private func cardAnchor(for step: TourStep, target: NSRect?, in screen: NSRect) -> CGPoint {
        let center = CGPoint(x: screen.width / 2, y: screen.height * 0.42)
        guard let target else { return center }
        var below = target.minY
        if case .tile = step.target, let folder = AppModel.shared.folder.frame { below = folder.minY + 10 }
        let x = min(max(target.midX - screen.minX, 190), screen.width - 190)
        return CGPoint(x: x, y: screen.maxY - below + 16)
    }

    func finish(markDone: Bool = true) {
        token += 1
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        AppModel.shared.folder.holdOpen = false
        if markDone { UserDefaults.standard.set(true, forKey: Pref.onboarded) }
        guard let window, let model else { return }
        withAnimation(Motion.exit) { model.visible = false }
        self.window = nil
        self.model = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { window.orderOut(nil) }
        if markDone { AppModel.shared.folder.close() }
    }

    /// The overlay takes the mouse only over the card.
    private func installMonitors() {
        let update: () -> Void = { [weak self] in
            guard let self, let window, let model else { return }
            let p = NSEvent.mouseLocation, f = window.frame
            let local = CGPoint(x: p.x - f.minX, y: f.maxY - p.y)
            let over = model.cardFrame.insetBy(dx: -4, dy: -4).contains(local)
            if window.ignoresMouseEvents == over {
                window.ignoresMouseEvents = !over
                if over { window.makeKey() }
            }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { _ in
            MainActor.assumeIsolated { update() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { e in
            MainActor.assumeIsolated { update() }
            return e
        }) { monitors.append(m) }
    }
}

// MARK: - Steps

struct TourStep {
    enum Target {
        case center, statusItem, tile(String)

        func rect() -> NSRect? {
            switch self {
            case .center: nil
            case .statusItem: AppModel.shared.status.buttonRect
            case .tile(let id): AppModel.shared.folder.tileRect(id)
            }
        }
    }

    var title: String
    var text: String
    var target: Target
    /// Opt-in switches shown on the card (pref keys), all off until turned on.
    var toggles: [TourToggle] = []
    var clicks = false
    var click: (() -> Void)?

    static func all() -> [TourStep] {
        let shown = Set(AppModel.shared.folderItems.map(\.id))
        let tiles: [(String, String, String)] = [
            ("timer", "Timer", "Press on the tile and drag down to pick a time. Let go to start it."),
            ("book", "Book", "Drop a PDF on this tile. It opens where you left off. Reading a few? Swipe two fingers across the tile to switch between up to six."),
            ("plan", "Plan", "Type a to-do with a time, like “call mum 4pm”, and Nook reminds you."),
            ("speak", "Speak", "Now and then, a big question to answer out loud. A coach polishes your answer."),
            ("wisdom", "Wisdom", "A quiet line every so often, from the classics and your books. Keep the ones you like."),
            ("mirror", "Mirror", "A quick look at yourself before a call. The camera runs only while it shows."),
            ("menubar", "Menu Bar", "Your other menu bar apps in one place. You can tuck their icons away to declutter."),
        ]
        return [
            TourStep(title: "Welcome to Nook", text: "A folder of small tools that lives in your menu bar. Here's a quick look round.", target: .center),
            TourStep(title: "Your folder", text: "Click the folder icon any time. Right-click it for every tool and Settings.",
                     target: .statusItem, clicks: true) {
                AppModel.shared.folder.holdOpen = true
                AppModel.shared.folder.open()
            },
        ]
        + tiles.filter { shown.contains($0.0) }.flatMap { tile -> [TourStep] in
            let step = TourStep(title: tile.1, text: tile.2, target: .tile(tile.0))
            guard tile.0 == "plan" else { return [step] }
            return [step, TourStep(title: "Connect Plan", text: "Optional. Keep to-dos in Apple Reminders, so they're on your phone, and put timed ones on your calendar. Nook only wakes when something changes, so it costs no battery. Change it any time in Settings › Plan.",
                                   target: .tile(tile.0), toggles: [
                                       TourToggle(label: "Sync to-dos with Reminders", key: Pref.planReminders),
                                       TourToggle(label: "Timed to-dos on the calendar", key: Pref.planCalendar),
                                       TourToggle(label: "Today's calendar in Plan", key: Pref.planAgenda),
                                   ])]
        }
        + [TourStep(title: "The notch", text: "Click the camera and everything here opens out of it. Type “25m tea” or a link, drag files up to it, or press the sliders button to change how it looks. Weather asks which city is yours the first time you open Home.",
                    target: .center, toggles: [
                        TourToggle(label: "Volume and brightness by the camera", key: Pref.notchLevels),
                    ])]
        + [TourStep(title: "Extras", text: "Choose which tools to keep in the folder. Clipboard history saves copies on this Mac. Stats shows CPU, GPU, memory, disk, network, battery and temperatures. Change them any time in Settings.",
                    target: .center, toggles: [
                        TourToggle(label: "Stats", key: Pref.statsShow),
                        TourToggle(label: "Stats in the menu bar", key: Pref.statsBar),
                        TourToggle(label: "Clipboard history", key: Pref.clipboardShow),
                    ])]
        + [TourStep(title: "Float and Awake", text: "Open Float and paste a link to keep a page or video in view. Awake can keep your Mac awake for a session. The companion shortcuts below use separate apps. Showing them leaves sharing and remote access unchanged.",
                    target: .center, toggles: [
                        TourToggle(label: "Float", key: Pref.floatShow),
                        TourToggle(label: "Awake", key: Pref.awakeShow),
                        TourToggle(label: "ClipSync controls in Clipboard", key: Pref.clipSyncControls),
                        TourToggle(label: "Tandem", key: Pref.miniCastShow),
                    ])]
        + [TourStep(title: "You're set", text: "Looks, shortcuts and every option are in Settings (⌘,). You can take this tour again from there.", target: .center)]
    }
}

struct TourToggle: Hashable {
    var label: String
    var key: String
}

/// One opt-in switch, live: @AppStorage redraws it the moment it (or Settings) changes it.
private struct TourToggleRow: View {
    let toggle: TourToggle
    @AppStorage private var on: Bool

    init(toggle: TourToggle) {
        self.toggle = toggle
        _on = AppStorage(wrappedValue: false, toggle.key)
    }

    var body: some View {
        Toggle(toggle.label, isOn: $on.animation(Motion.tick))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.callout)
    }
}

// MARK: - Views

@Observable
final class TourModel {
    let screen: NSRect
    var visible = false
    var step = 0
    var count = 1
    var title = ""
    var text = ""
    var button = "Next"
    var toggles: [TourToggle] = []
    var cursor = CGPoint.zero
    var cursorShown = false
    var pressing = false
    var ripple = 0
    var cardAnchor = CGPoint.zero
    /// Where the card is drawn, in the overlay's coordinates (for the mouse hit test).
    var cardFrame = CGRect.zero

    init(screen: NSRect) { self.screen = screen }
}

private struct TourView: View {
    let model: TourModel
    var next: () -> Void
    var skip: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            card
                .fixedSize()
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { model.cardFrame = $0 }
                .position(x: model.cardAnchor.x, y: model.cardAnchor.y + 80)
            // Ripple where the cursor clicks.
            if model.ripple > 0 {
                Ripple().id(model.ripple).position(model.cursor)
            }
            GuideCursor()
                .scaleEffect(model.pressing ? 0.82 : 1, anchor: .topLeading)
                .offset(x: model.cursor.x - 3, y: model.cursor.y - 2)
                .opacity(model.cursorShown ? 1 : 0)
        }
        .frame(width: model.screen.width, height: model.screen.height)
        .opacity(model.visible ? 1 : 0)
        .scaleEffect(model.visible || !Motion.moves ? 1 : 0.98)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(model.step + 1) of \(model.count)")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 6) {
                Text(model.title).font(.system(size: 17, weight: .semibold))
                Text(model.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(model.toggles, id: \.self) { TourToggleRow(toggle: $0) }
                    .padding(.top, 2)
            }
            .id(model.step)
            .transition(.blurFade)
            HStack {
                if model.step < model.count - 1 {
                    Button("Skip tour", action: skip).buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.button, action: next)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 320, alignment: .leading)
        .nookSurface(radius: 22)
    }
}

/// A Mac pointer, drawn: white with a dark edge and a soft shadow, so it reads on any wallpaper.
private struct GuideCursor: View {
    var body: some View {
        ZStack {
            Arrow().fill(.white)
            Arrow().stroke(.black.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        }
        .frame(width: 20, height: 28)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
        .allowsHitTesting(false)
    }

    nonisolated private struct Arrow: Shape {
        func path(in r: CGRect) -> Path {
            let w = r.width, h = r.height
            var p = Path()
            p.move(to: CGPoint(x: 1, y: 1))
            p.addLine(to: CGPoint(x: 1, y: h * 0.8))
            p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.63))
            p.addLine(to: CGPoint(x: w * 0.48, y: h - 1))
            p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.92))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.57))
            p.addLine(to: CGPoint(x: w - 1, y: h * 0.57))
            p.closeSubpath()
            return p
        }
    }
}

private struct Ripple: View {
    @State private var grown = false
    var body: some View {
        Circle()
            .strokeBorder(Accent.current, lineWidth: 2.5)
            .frame(width: 44, height: 44)
            .scaleEffect(grown ? 1.5 : 0.4)
            .opacity(grown ? 0 : 0.9)
            .onAppear { withAnimation(.easeOut(duration: 0.6)) { grown = true } }
            .allowsHitTesting(false)
    }
}
