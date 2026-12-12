import AppKit
import NookCore
import SwiftUI

/// The middle of the picture is a single drag surface. Buttons and the timeline own
/// their own events, so scrubbing cannot accidentally pick up the window.
struct VideoChrome: View {
    @Bindable var c: FloatController
    @FocusState private var editing: Bool

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 345
            let visible = c.controlsShown || c.linkOpen || c.failure != nil
            ZStack {
                VideoSurface { [weak controller = c] in controller?.togglePlay() }
                    .accessibilityLabel("Video")
                    .accessibilityHint("Click to play or pause. Drag to move the window.")
                if let message = c.failure {
                    VStack(spacing: 6) {
                        Text(message).lineLimit(2).multilineTextAlignment(.center)
                            .font(.callout).foregroundStyle(.white)
                        HStack {
                            Button("Retry") { c.retry() }
                            if c.isWeb && c.isVideo { Button("Show page") { c.switchKind(.web) } }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 22)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        BarButton("xmark", "Close") { c.close() }
                        if c.linkOpen {
                            TextField("Paste a link", text: $c.address)
                                .focused($editing)
                                .textFieldStyle(.roundedBorder)
                                .onAppear { editing = true }
                                .onSubmit { c.go(c.address) }
                                .onExitCommand { c.linkOpen = false }
                                .onChange(of: editing) { if !editing { c.linkOpen = false } }
                        } else {
                            Text(c.displayName)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .allowsHitTesting(false)
                            if !compact {
                                BarButton("link", "Change link (⌘L)") { c.editLink() }
                                BarButton(c.state.pinned ? "pin.fill" : "pin", c.state.pinned ? "Unpin" : "Keep on top") {
                                    c.setPinned(!c.state.pinned)
                                }
                            }
                        }
                        options
                    }
                    .padding(.horizontal, 9).frame(height: 38)
                    .background(fade(edge: .top))
                    Spacer(minLength: 0)
                    if c.failure == nil {
                        transport(compact: compact)
                            .padding(.horizontal, 11).padding(.bottom, 5)
                            .background(fade(edge: .bottom))
                    }
                }
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .animation(visible ? Motion.tick : Motion.exit, value: visible)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
    }

    private func fade(edge: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(0.82), .black.opacity(0.48), .clear],
                       startPoint: edge, endPoint: edge == .top ? .bottom : .top)
            .allowsHitTesting(false)
    }

    private var options: some View {
        Menu {
            Button("Change Link…") { c.editLink() }
            if c.isWeb { Button("Show Full Page") { c.switchKind(.web) } }
            Menu("Speed") { speeds }
            Menu("Subtitles") { captions }
            Divider()
            WindowMenuItems(c: c)
        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("More video options")
    }

    private var speeds: some View {
        Picker("Playback speed", selection: Binding(get: { c.video.rate }, set: { c.setRate($0) })) {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                Text(VideoTime.rate(rate)).tag(rate)
            }
        }.pickerStyle(.inline)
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
        VStack(spacing: 0) {
            if c.video.duration != nil { VideoTimeline(c: c).frame(height: 19) }
            HStack(spacing: compact ? 4 : 8) {
                BarButton(c.video.paused ? "play.fill" : "pause.fill", c.video.paused ? "Play (Space)" : "Pause (Space)") {
                    c.togglePlay()
                }
                if !compact && c.video.duration != nil {
                    BarButton("gobackward.10", "Back 10 seconds (J)") { c.skip(-10) }
                    BarButton("goforward.10", "Forward 10 seconds (L)") { c.skip(10) }
                }
                Text(timeLabel(compact: compact))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                Spacer(minLength: 1)
                if !compact {
                    Menu { speeds } label: { Text(VideoTime.rate(c.video.rate)).font(.caption.bold()) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Playback speed")
                }
                BarButton(c.video.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", c.video.muted ? "Unmute (M)" : "Mute (M)") {
                    c.toggleMute()
                }
                Menu { captions } label: { Image(systemName: "captions.bubble").font(.system(size: 15)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Subtitles")
            }.frame(height: 26)
        }
    }

    private func timeLabel(compact: Bool) -> String {
        if c.video.ad { return "Ad" }
        let t = VideoTime.format(c.video.time)
        guard !compact, let d = c.video.duration else { return t }
        return t + " / " + VideoTime.format(d)
    }
}

private struct VideoTimeline: View {
    let c: FloatController
    @State private var preview: Double?
    @State private var over = false

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let progress = c.video.progress(at: preview)
            let expanded = over || c.scrubbing
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35))
                Capsule().fill(.white).frame(width: width * progress)
                Circle().fill(.white).frame(width: expanded ? 11 : 7, height: expanded ? 11 : 7)
                    .offset(x: (width - (expanded ? 11 : 7)) * progress)
            }
            .frame(height: expanded ? 5 : 3)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard let time = c.video.seekTime(fraction: value.location.x / width) else { return }
                    c.scrubbing = true
                    preview = time
                    c.seek(to: time, final: false)
                }
                .onEnded { value in
                    if let time = c.video.seekTime(fraction: value.location.x / width) { c.seek(to: time, final: true) }
                    preview = nil
                    c.scrubbing = false
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(VideoTime.format(preview ?? c.video.time))
        .accessibilityAdjustableAction { direction in c.skip(direction == .increment ? 5 : -5) }
        .onDisappear { preview = nil; c.scrubbing = false }
    }
}

private struct VideoSurface: NSViewRepresentable {
    let click: () -> Void
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.click = click }

    final class Surface: NSView {
        var click: (() -> Void)?
        private var down: NSEvent?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            window?.makeFirstResponder(nil)
            down = event
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start = down, hypot(event.locationInWindow.x - start.locationInWindow.x,
                                          event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
            down = nil
            window?.performDrag(with: start)
        }
        override func mouseUp(with event: NSEvent) {
            if down != nil { click?() }
            down = nil
        }
    }
}
