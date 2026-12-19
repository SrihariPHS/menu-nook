import NookCore
import ServiceManagement
import SwiftUI

/// First run: what Nook is, your tools, a go at it, and a few choices. `nook tour` shows it again.
enum Welcome {
    static func startIfFirstRun() {
        guard !Pref.bool(Pref.onboarded) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { start() }
    }
    static func start() {
        let notch = AppModel.shared.notch
        AppModel.shared.settings.close()
        (notch.state.step, notch.state.touring, notch.state.tried) = (0, true, [])
        notch.select("welcome")
    }
    static func finish() {
        UserDefaults.standard.set(true, forKey: Pref.onboarded)
        AppModel.shared.notch.state.touring = false
        AppModel.shared.notch.back()
    }
}

struct WelcomePage: View {
    let state: NotchController.State
    static let steps = 4
    @AppStorage(Pref.notchLevels) private var levels = false
    @AppStorage(Pref.planReminders) private var reminders = false
    @AppStorage(Pref.weather) private var weather = false
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginFailed = false

    private var camera: String { state.floating ? "island" : "camera" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topLeading) {
                switch state.step {
                case 0: hello.transition(.blurFade)
                case 1: tools.transition(.blurFade)
                case 2: practice.transition(.blurFade)
                default: choices.transition(.blurFade)
                }
            }
            .frame(width: 600, height: 252, alignment: .topLeading)
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(0..<Self.steps, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == state.step ? 0.95 : 0.3)).frame(width: i == state.step ? 20 : 7, height: 7)
                    }
                }
                .accessibilityElement().accessibilityLabel("Step \(state.step + 1) of \(Self.steps)")
                Spacer()
                if state.step < Self.steps - 1 { HoodButton(title: "Skip", symbol: "forward.end.fill", label: true, action: Welcome.finish) }
                if state.step > 0 { HoodButton(title: "Back", symbol: "chevron.left", label: true) { turn(-1) } }
                HoodButton(title: state.step == Self.steps - 1 ? "Start using Nook" : "Next", symbol: state.step == Self.steps - 1 ? "checkmark" : "chevron.right", filled: true, label: true) {
                    state.step == Self.steps - 1 ? Welcome.finish() : turn(1)
                }
            }
        }
        .frame(width: 600)
        .animation(Motion.page, value: state.step)
        .pageKeys("welcome", move: { by in turn(by) }, enter: { state.step == Self.steps - 1 ? Welcome.finish() : turn(1); return true })
    }

    private func turn(_ by: Int) { withAnimation(Motion.page) { state.step = min(Self.steps - 1, max(0, state.step + by)) } }

    private func title(_ words: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(words).titled(26).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 14)
    }

    private var hello: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("Welcome to Nook", "Timers, reading, to-dos and more, behind the \(camera) whenever you need them.")
            HStack(spacing: 10) {
                way("cursorarrow.rays", "Point to open", "Move to the \(camera) from any app. Click it to keep Nook open.")
                way("arrow.down.to.line", "Pull for a timer", "Press the \(camera), pull down to a time and let go.")
                way("play.rectangle.on.rectangle.fill", "Drop to play", "Drag a video, link or file onto the \(camera).")
            }
        }
    }
    private func way(_ symbol: String, _ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).frame(height: 46, alignment: .leading)
            Text(name).font(.system(size: 14.5, weight: .semibold))
            Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 166, alignment: .topLeading).well(radius: 22)
        .accessibilityElement(children: .combine)
    }

    private var tools: some View {
        // The ones that need another app are left for Settings.
        let offered = Strip.all.filter { !["minicast", "flick"].contains($0) }, _ = state.arranged
        return VStack(alignment: .leading, spacing: 0) {
            title("Choose your tools", "Click to turn each one on or off, and watch the strip below. You can change this any time in Settings.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(offered, id: \.self) { id in
                    if let place = NotchController.made(id) {
                        let on = Strip.isOn(id)
                        Button { Haptic.tick(major: false); withAnimation(Motion.layout) { Strip.set(id, !on) } } label: {
                            HStack(spacing: 7) {
                                Image(systemName: place.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 19)
                                Text(place.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(on ? .black : .white)
                            .padding(.horizontal, 10).frame(height: 50)
                            .background(.white.opacity(on ? 0.92 : 0.10), in: .rect(cornerRadius: 15, style: .continuous))
                        }
                        .buttonStyle(SoftPress(scale: 0.95)).help(Strip.blurb(id))
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
    }

    private var practice: some View {
        let timers = AppModel.shared.tool("timer") as? TimerTool
        return VStack(alignment: .leading, spacing: 0) {
            title("Try it", "Two things worth knowing. Each one ticks when you’ve done it.")
            VStack(spacing: 10) {
                lesson("pull", "arrow.down.to.line", "Press the \(camera) and pull down", "The time grows as you pull. Let go to start.")
                lesson("type", "keyboard", "Type 25m tea, then press Return", "Links, to-dos and tool names work the same way.")
            }
            if !state.tried.isEmpty, let timers, !timers.timers.isEmpty {
                HoodButton(title: timers.timers.count == 1 ? "Stop the timer" : "Stop the timers", symbol: "stop.fill", label: true) { timers.timers.forEach { timers.stop($0.id) } }
                    .padding(.top, 10).transition(.blurFade)
            }
        }
        .animation(Motion.page, value: state.tried)
    }
    private func lesson(_ id: String, _ symbol: String, _ name: String, _ detail: String) -> some View {
        let done = state.tried.contains(id)
        return HStack(spacing: 13) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
            Spacer()
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 21, weight: .medium)).foregroundStyle(.white.opacity(done ? 1 : 0.4))
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity).symbolEffect(.bounce, value: done)
        }
        .padding(.horizontal, 16).frame(height: 64).well(radius: 20, lit: done)
        .accessibilityElement(children: .combine).accessibilityValue(done ? "Done" : "Not done yet")
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("A few choices", "All optional. Everything else is behind the gear at the top right.")
            VStack(alignment: .leading, spacing: 12) {
                Toggle(loginFailed ? "macOS didn’t allow that. Try System Settings, Login Items." : "Open Nook when I log in", isOn: Binding(get: { login }, set: setLogin))
                Toggle("Show volume and brightness changes by the \(camera)", isOn: $levels)
                Toggle("Keep to-dos in Apple Reminders too, so they’re on my phone", isOn: $reminders)
                HStack(spacing: 10) {
                    HoodButton(title: weather ? WeatherStore.shared.place?.name ?? "Choose your city" : "Choose your city", symbol: "location.fill", label: true) { AppModel.shared.notch.select("sky") }
                    Text("for the weather on Home").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                }
                HStack(spacing: 10) {
                    HoodRecorder(key: Pref.shortcutNotch)
                    Text("to open Nook from the keyboard").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .toggleStyle(HoodSwitch())
        }
    }

    private func setLogin(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.loginItem)
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginFailed = false
        } catch { loginFailed = true }
        login = SMAppService.mainApp.status == .enabled
    }
}
