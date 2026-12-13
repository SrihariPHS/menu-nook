import AppKit
import NookCore
import SwiftUI

/// The middle of the picture is a single drag surface. Buttons and the timeline own
/// their own events, so scrubbing cannot accidentally pick up the window.
struct VideoChrome: View {
    @Bindable var c: FloatController
    @FocusState private var editing: Bool
    @Namespace private var speedSelection

    var body: some View {
        if c.isVideo {
            player.background(c.failure == nil ? Color.clear : Color(white: 0.08))
        } else if let message = c.failure {
            pageError(message)
        }
    }

    private func pageError(_ message: String) -> some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 10) {
                    if geo.size.height > 190 {
                        Image(systemName: "globe.badge.chevron.backward")
                            .font(.system(size: 30)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text("Couldn’t load this page").font(.headline)
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        if c.web?.hasDocument == true {
                            Button("Show page") { c.setWebFailure(nil) }
                        }
                        Button("Try again") { c.retry() }.buttonStyle(.borderedProminent)
                    }
                    if c.state.site == .x {
                        Button("Open X in browser") { c.openXBrowser() }.buttonStyle(.link)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 290).padding(12)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .background(Color(white: 0.08))
        .environment(\.colorScheme, .dark)
    }

    private var player: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 345
            let visible = c.controlsShown || c.linkOpen || c.optionsOpen || c.failure != nil || c.webVideoLoading
            ZStack {
                FloatDragArea(controller: c, playsOnClick: true)
                    .accessibilityLabel("Video")
                    .accessibilityHint("Click to play or pause. Drag to move. Hold Option to move freely or Command to snap to a corner.")
                VStack(spacing: 0) {
                    HStack(spacing: 7) {
                        playerButton("xmark", "Close", action: c.close)
                            .modifier(PlayerGlass())
                        if c.linkOpen {
                            TextField("Paste a link", text: $c.address)
                                .focused($editing).textFieldStyle(.roundedBorder)
                                .onAppear { editing = true }
                                .onSubmit { c.go(c.address) }
                                .onExitCommand { c.linkOpen = false }
                                .onChange(of: editing) { if !editing { c.linkOpen = false } }
                        } else {
                            Text(c.displayName)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                                .shadow(color: .black.opacity(0.8), radius: 2, y: 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .allowsHitTesting(false)
                            HStack(spacing: 1) {
                                playerButton(c.state.pinned ? "pin.fill" : "pin", c.state.pinned ? "Unpin" : "Keep on top") {
                                    c.setPinned(!c.state.pinned)
                                }
                                playerButton("ellipsis", "Playback, subtitles and window options") { c.optionsOpen.toggle() }
                                    .background(.white.opacity(c.optionsOpen ? 0.18 : 0), in: .circle)
                                    .animation(Motion.tick, value: c.optionsOpen)
                                    .popover(isPresented: $c.optionsOpen) { options }
                            }
                            .modifier(PlayerGlass())
                        }
                    }
                    .padding(.horizontal, 11).padding(.top, 9)
                    .background(LinearGradient(colors: [.black.opacity(0.54), .clear], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false))
                    .offset(y: Motion.moves && !visible ? -7 : 0)
                    if let message = c.failure {
                        VStack(spacing: 6) {
                            Text(message)
                                .font(.callout).multilineTextAlignment(.center).lineLimit(3)
                            HStack(spacing: 8) {
                                Button("Retry") { c.retry() }
                                if c.isWeb { Button("Full page") { c.switchKind(.web) } }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if c.webVideoLoading {
                        Text("Loading video…")
                            .font(.callout)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .modifier(PlayerGlass())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    } else {
                        Spacer(minLength: 0)
                        transport(compact: compact)
                            .padding(.horizontal, compact ? 8 : 12).padding(.bottom, compact ? 8 : 11)
                            .offset(y: Motion.moves && !visible ? 9 : 0)
                    }
                }
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .animation(visible ? Motion.pop : Motion.exit, value: visible)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
    }

    private func playerButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                .frame(width: 30, height: 30).contentShape(.circle)
        }
        .buttonStyle(PressableStyle(scale: 0.90))
        .help(label).accessibilityLabel(label)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Playback speed", systemImage: "speedometer").font(.headline)
            // Equal-width buttons keep all seven rates inside the popover’s glass bezel.
            HStack(spacing: 0) {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                    let selected = c.video.rate == rate
                    Button { c.setRate(rate) } label: {
                        Text(VideoTime.rate(rate))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.9)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .contentShape(Rectangle())
                            .foregroundStyle(selected ? .black : .white)
                            .background {
                                if selected {
                                    Capsule().fill(.white)
                                        .matchedGeometryEffect(id: "speed", in: speedSelection)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                    .buttonStyle(PressableStyle(scale: 0.94))
                    .accessibilityLabel(rate == 1 ? "Normal speed" : VideoTime.rate(rate) + " speed")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.white.opacity(0.1), in: .capsule)
            .disabled(!c.canChangeSpeed)
            .opacity(c.canChangeSpeed ? 1 : 0.5)
            .animation(Motion.moves ? Motion.pop : nil, value: c.video.rate)
            if c.video.duration != nil {
                HStack(spacing: 8) {
                    Button { c.skip(-10) } label: {
                        Label("Back 10s", systemImage: "gobackward.10").frame(maxWidth: .infinity)
                    }
                    Button { c.skip(10) } label: {
                        Label("Forward 10s", systemImage: "goforward.10").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(PlaybackActionStyle())
            }
            Divider()
            Menu { captions } label: { Label("Subtitles and position", systemImage: "captions.bubble") }
            Menu { WindowMenuItems(c: c) } label: { Label("Window and sharing", systemImage: "macwindow") }
            Divider()
            Button { c.optionsOpen = false; c.editLink() } label: {
                Label("Change link…", systemImage: "link").frame(maxWidth: .infinity, alignment: .leading)
            }
            if c.isWeb {
                Button { c.optionsOpen = false; c.switchKind(.web) } label: {
                    Label("Show full page", systemImage: "globe").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .menuStyle(.borderlessButton)
        .frame(width: 306)
        .padding(15)
        .tint(.accentColor)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var captions: some View {
        Picker("Subtitles", selection: Binding(get: { FloatSubSource.current(Pref.floatSubSource) },
                                             set: { UserDefaults.standard.set($0.rawValue, forKey: Pref.floatSubSource) })) {
            ForEach(FloatSubSource.allCases) { Text($0.label).tag($0) }
        }.pickerStyle(.inline)
        Divider()
        Picker("Position", selection: Binding(get: { FloatSubPlace.current(Pref.floatSubPlace) },
                                             set: { UserDefaults.standard.set($0.rawValue, forKey: Pref.floatSubPlace) })) {
            ForEach(FloatSubPlace.allCases) { Text($0.label).tag($0) }
        }.pickerStyle(.inline)
        if c.player != nil { Button("Load SRT or VTT…") { c.loadSubtitles() } }
        Button("Subtitle Settings…") { AppModel.shared.settings.show("float") }
    }

    private func transport(compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 9) {
            playerButton(c.video.paused ? "play.fill" : "pause.fill", c.video.paused ? "Play (Space)" : "Pause (Space)") {
                c.togglePlay()
            }
            .foregroundStyle(.black).background(.white, in: .circle)
            if c.video.duration != nil {
                VideoTimeline(c: c).frame(height: 28)
            } else { Spacer(minLength: 2) }
            Text(timeLabel(compact: compact))
                .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                .lineLimit(1).fixedSize()
            playerButton(c.video.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                         c.video.muted ? "Unmute (M)" : "Mute (M)") { c.toggleMute() }
        }
        .padding(.horizontal, 5).padding(.vertical, 4)
        .modifier(PlayerGlass())
        .frame(maxWidth: 560)
    }

    private func timeLabel(compact: Bool) -> String {
        if c.video.ad { return "Ad" }
        let t = VideoTime.format(c.video.time)
        guard !compact, let d = c.video.duration else { return t }
        return t + " / " + VideoTime.format(d)
    }
}

// Keep the contrast layer in the video surface so the zoom transition can capture it.
private struct PlayerGlass: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.black.opacity(0.58), in: .capsule)
            .background(.ultraThinMaterial, in: .capsule)
            .overlay {
                Capsule().strokeBorder(.linearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

private struct PlaybackActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .frame(height: 30)
            .background(.white.opacity(configuration.isPressed ? 0.22 : 0.1), in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && Motion.moves ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct VideoTimeline: View {
    let c: FloatController
    var compact = false
    @State private var preview: Double?
    @State private var over = false

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let progress = c.video.progress(at: preview)
            let expanded = over || preview != nil
            let diameter: CGFloat = expanded ? 11 : (compact ? 5 : 7)
            let tint = compact ? Color(red: 0.65, green: 0.73, blue: 1) : .white
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(compact ? 0.18 : 0.35))
                Capsule().fill(tint).frame(width: width * progress)
                Circle().fill(tint).frame(width: diameter, height: diameter)
                    .offset(x: (width - diameter) * progress)
            }
            .frame(height: expanded ? 5 : (compact ? 2 : 3))
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .overlay(alignment: .leading) {
                if let preview {
                    Text(VideoTime.format(preview))
                        .font(.caption.bold().monospacedDigit())
                        .frame(width: 68, height: 24)
                        .background(.black.opacity(0.88), in: .capsule)
                        .offset(x: max(0, min(width - 68, width * progress - 34)), y: -29)
                        .allowsHitTesting(false)
                }
            }
            .animation(Motion.tick, value: expanded)
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard let time = c.video.seekTime(fraction: value.location.x / width) else { return }
                    if !compact {
                        c.scrubbing = true
                        c.videoPreview(time)
                    }
                    preview = time
                }
                .onEnded { value in
                    if let time = c.video.seekTime(fraction: value.location.x / width) { c.seek(to: time, final: true) }
                    preview = nil
                    if !compact { c.scrubbing = false }
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(VideoTime.format(preview ?? c.video.time))
        .accessibilityAdjustableAction { direction in c.skip(direction == .increment ? 5 : -5) }
        .onDisappear {
            preview = nil
            if !compact { c.scrubbing = false }
        }
    }
}
