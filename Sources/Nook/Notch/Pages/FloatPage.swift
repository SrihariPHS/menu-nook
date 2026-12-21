import AppKit
import NookCore
import SwiftUI

/// Say what to open, pick something you saved, and look after the windows already out.
struct FloatPage: View {
    let tool: FloatTool
    @State private var text = ""
    @State private var copied: String?
    @State private var invalid = false
    @FocusState private var focused: Bool

    /// Sites and saved pages live in Quick View while it is on.
    private var bookmarks: [FloatBookmark] {
        tool.state.bookmarks.filter { b in !Pref.bool(Pref.feedsShow) || URL(string: b.url).map(FloatURL.looksLikeVideo) == true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                WellField(prompt: "Paste a link, or search YouTube", symbol: "link", text: $text, focus: $focused, submit: go)
                HoodButton(title: "File", symbol: "folder.fill", label: true) { AppModel.shared.notch.hide(); tool.chooseFile() }
                HoodButton(title: "Open", symbol: "pip.enter", filled: true, label: true, action: go)
                    .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
            }
            if invalid {
                Text("That isn’t a link Nook can open.").font(.system(size: 12, weight: .medium)).foregroundStyle(.orange).transition(.blurFade)
            }
            if let copied, text.isEmpty, let host = URL(string: copied)?.host() {
                BigTile(title: "Open the link you copied", detail: host) { open(copied) } icon: { Image(systemName: "doc.on.clipboard.fill").font(.system(size: 18, weight: .semibold)) }
                    .transition(.blurFade)
            }
            if !bookmarks.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(bookmarks, id: \.self) { b in
                            HoodButton(title: b.title, symbol: FloatURL.symbol(for: b.url), label: true) { open(b.url) }
                                .contextMenu {
                                    Button("Open as a page") { tool.open(b.url, kind: .web) }
                                    Button("Open as a video") { tool.open(b.url, kind: .video) }
                                    Button("Remove", role: .destructive) { tool.removeBookmark(b) }
                                }
                        }
                    }
                }
                .scrollIndicators(.hidden).frame(height: 32)
            }
            if tool.floatWindows.isEmpty, tool.previews.windows.isEmpty {
                Text("Drag a video onto the notch to play it in its own window.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            } else if !tool.floatWindows.isEmpty { FloatRows(tool: tool, windows: tool.floatWindows) }
        }
        .frame(width: 560)
        .animation(Motion.page, value: tool.floatWindows.map(\.id))
        .animation(Motion.page, value: invalid)
        .onAppear { copied = FloatTool.clipboardLink(); if AppModel.shared.notch.state.focus > 0 { focused = true } }
        .onChange(of: text) { invalid = false }
    }

    private func go() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { focused = true; return }
        if tool.submit(query, from: AppModel.shared.notch.anchor) { AppModel.shared.notch.hide() } else { invalid = true }
    }

    private func open(_ url: String) {
        if tool.open(url, from: AppModel.shared.notch.anchor) { AppModel.shared.notch.hide() } else { invalid = true }
    }
}

struct FloatRows: View {
    let tool: FloatTool
    let windows: [FloatWindowState]
    var body: some View {
        ScrollView {
            VStack(spacing: 6) { ForEach(windows) { FloatRow(tool: tool, w: $0) } }
        }
        .frame(height: min(176, CGFloat(windows.count) * 50 - 6))
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).rounded(15)
    }
}

extension FloatURL {
    static func symbol(for url: String) -> String {
        let host = URL(string: url)?.host() ?? ""
        if host.contains("youtube") || host.contains("vimeo") { return "play.rectangle.fill" }
        if host.contains("twitch") { return "dot.radiowaves.left.and.right" }
        return "globe"
    }
}

private struct FloatRow: View {
    let tool: FloatTool
    let w: FloatWindowState
    @State private var over = false

    var body: some View {
        let c = tool.controller(w.id)
        HStack(spacing: 10) {
            Glyph(w.kind == .video ? "play.rectangle.fill" : "macwindow").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(w.title.isEmpty ? w.url : w.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).privacySensitive()
                Text(w.hidden ? "Hidden" : c?.ghost == true ? "Clicks go through" : (URL(string: w.url)?.host() ?? "On screen")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if c?.ghost == true { HoodButton(title: "Take clicks again", symbol: "cursorarrow.rays") { c?.setGhost(false) } }
            if w.kind == .video, let c, !w.hidden {
                HoodButton(title: c.video.paused ? "Play" : "Pause", symbol: c.video.paused ? "play.fill" : "pause.fill") { c.togglePlay() }
            }
            HoodButton(title: w.pinned ? "Stop keeping on top" : "Keep on top", symbol: w.pinned ? "pin.fill" : "pin") { c?.setPinned(!w.pinned) }
            HoodButton(title: w.hidden ? "Show" : "Hide", symbol: w.hidden ? "eye.fill" : "eye.slash") { tool.setHidden(w.id, !w.hidden, from: AppModel.shared.notch.anchor) }
            HoodButton(title: "Close", symbol: "xmark") { tool.close(w.id) }
        }
        .padding(.leading, 10).padding(.trailing, 7).frame(height: 44)
        .well(radius: 15, lit: over)
        .contentShape(.rect)
        .onTapGesture { tool.setHidden(w.id, false); tool.controller(w.id)?.bringForward(); AppModel.shared.notch.hide() }
        .notchHover { over = $0 }
    }
}

// MARK: Media

struct MediaPage: View {
    @State private var model = MusicModel()
    @AppStorage(Pref.mediaApp) private var requested = ""
    @AppStorage(Pref.musicPlayer) private var player = MusicPlayer.either.rawValue
    @AppStorage(Pref.musicVolume) private var volume = true
    private var float: FloatTool? { AppModel.shared.tool("float") as? FloatTool }

    var body: some View {
        VStack(spacing: 12) {
            MusicDeck(model: model)
            if volume { VolumeRow() }
            // Only one, when only one is ever used.
            if player == MusicPlayer.either.rawValue { LensPicker(options: MusicApp.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { model.app }, set: { if let new = $0 { model.app = new } })) }
            if let video = float?.activeVideo { VideoDeck(video: video) }
        }
        .frame(width: 480)
        .modifier(FollowsMusic(model: model))
        .onChange(of: requested) {
            if let app = MusicApp(rawValue: requested), MusicApp.used.contains(app), app != model.app { model.app = app }
        }
        .onChange(of: player, initial: true) { if !MusicApp.used.contains(model.app) { model.app = MusicApp.preferred } }
        .animation(Motion.layout, value: volume)
        .animation(Motion.layout, value: player)
    }
}

private struct VolumeRow: View {
    @State private var sound = SoundLevel()
    var body: some View {
        HStack(spacing: 12) {
            HoodButton(title: sound.muted ? "Unmute" : "Mute", symbol: LevelWatch.symbol(sound.muted ? .muted : .volume, sound.level ?? 0)) { sound.toggleMute() }
            if let level = sound.level {
                LineSlider(name: "Volume", value: Binding(get: { sound.muted ? 0 : level }, set: { sound.set($0) }), range: 0...1, detents: 16)
                Text(sound.muted ? "Off" : "\(Int((level * 100).rounded()))%").font(.system(size: 12.5, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).frame(width: 42, alignment: .trailing)
            } else { Text("Change the volume on your speakers").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)); Spacer(minLength: 0) }
            let now = Sound.describe(sound.device)
            Menu {
                // Read as it opens, so whatever has just connected is there.
                ForEach(Output.all, id: \.self) { id in
                    let (name, symbol) = Sound.describe(id)
                    Toggle(isOn: Binding(get: { id == sound.device }, set: { _ in Output.use(id) })) { Label(name, systemImage: symbol) }
                }
            } label: {
                Glyph(now.symbol).font(.system(size: 14, weight: .semibold)).contentTransition(.opacity).frame(width: 34, height: 34).background(.white.opacity(0.12), in: .circle)
            }
            .menuStyle(.button).buttonStyle(SoftPress()).menuIndicator(.hidden).fixedSize()
            .help("Sound plays on \(now.name)").accessibilityLabel("Where sound plays").accessibilityValue(now.name)
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: 50).well(radius: 20)
        .onAppear { sound.watch(true) }
        .onDisappear { sound.watch(false) }
    }
}

private struct MusicDeck: View {
    let model: MusicModel

    var body: some View {
        HStack(spacing: 14) {
            if let cover = model.artwork {
                AsyncImage(url: cover) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    MusicIcon(app: model.app, size: 66)
                }
                .frame(width: 66, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            } else {
                MusicIcon(app: model.app, size: 66)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.track ?? model.app.rawValue).font(.system(size: 16, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                Text(model.line).font(.system(size: 12.5, weight: .medium)).foregroundStyle(model.problem == nil ? .white.opacity(0.78) : .orange).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.starting { ProgressView().controlSize(.small).padding(.trailing, 12) }
            else if model.running {
                HoodButton(title: "Previous", symbol: "backward.fill") { model.send(.previous) }
                HoodButton(title: model.playing == true ? "Pause" : "Play", symbol: model.symbol, filled: true) { model.send(.play) }
                HoodButton(title: "Next", symbol: "forward.fill") { model.send(.next) }
            } else {
                if model.app.url == nil {
                    HoodButton(title: "Get the app", symbol: "arrow.down.circle", label: true) {
                        AppModel.shared.notch.hide()
                        NSWorkspace.shared.open(URL(string: "https://www.spotify.com/download/mac/")!)
                    }
                }
                HoodButton(title: model.opens, symbol: "arrow.up.right", filled: model.app.url == nil, label: model.app.url == nil) { model.open() }
                if model.app.url != nil { HoodButton(title: "Play", symbol: "play.fill", filled: true, label: true) { model.playQuietly() }.help("Plays without opening its window") }
            }
        }
        .padding(12).well(radius: 24)
        .animation(Motion.page, value: model.track)
        .animation(Motion.page, value: model.app)
    }
}

private struct VideoDeck: View {
    let video: FloatController
    var body: some View {
        VStack(spacing: 4) {
            controls
            // Follows the film only while this page is on screen.
            VideoTimeline(c: video).frame(height: 28)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).well(radius: 18)
        .onAppear { video.watchFromNotch(true) }
        .onDisappear { video.watchFromNotch(false) }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Image(systemName: "pip.fill").font(.system(size: 17, weight: .semibold)).frame(width: 30)
            Text(video.state.title.isEmpty ? "Floating video" : video.state.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).privacySensitive()
            Spacer(minLength: 0)
            HoodButton(title: video.video.muted ? "Unmute" : "Mute", symbol: video.video.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { video.toggleMute() }
            HoodButton(title: video.video.paused ? "Play" : "Pause", symbol: video.video.paused ? "play.fill" : "pause.fill", filled: true) { video.togglePlay() }
        }
        .frame(height: 34)
    }
}
