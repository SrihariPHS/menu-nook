import AppKit
import NookCore
import SwiftUI

/// Float and X share a page shape: say what to open, pick something you saved, and look after
/// the windows already out.
struct FloatPage: View {
    let tool: FloatTool
    let feeds: Bool
    @State private var text = ""
    @State private var copied: String?
    @State private var invalid = false
    @FocusState private var focused: Bool
    @AppStorage("feeds.filter") private var filter = false

    private var bookmarks: [FloatBookmark] {
        tool.state.bookmarks.filter { b in
            let site = URL(string: b.url).flatMap(FeedSite.match)
            return feeds ? site != nil && b.url != FeedSite.x.home && b.url != FeedSite.pinterest.home : !Pref.bool(Pref.feedsShow) || site == nil
        }
    }
    private var windows: [FloatWindowState] { feeds ? tool.state.windows.filter { $0.kind == .web && $0.site != nil } : tool.floatWindows }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if feeds {
                HStack(spacing: 10) {
                    feed(.x, "X")
                    feed(.pinterest, "Pinterest")
                }
            }
            HStack(spacing: 8) {
                WellField(prompt: feeds ? "Search X, or paste a link" : "Paste a link, or search YouTube", symbol: feeds ? "magnifyingglass" : "link", text: $text, focus: $focused, submit: go)
                if !feeds { HoodButton(title: "File", symbol: "folder.fill", label: true) { AppModel.shared.notch.hide(); tool.chooseFile() } }
                HoodButton(title: "Open", symbol: feeds ? "arrow.up.right" : "pip.enter", filled: true, label: true, action: go)
                    .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
            }
            if invalid {
                Text("That isn’t a link Nook can open.").font(.system(size: 12, weight: .medium)).foregroundStyle(.orange).transition(.blurFade)
            }
            if !feeds, let copied, text.isEmpty, let host = URL(string: copied)?.host() {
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
            if windows.isEmpty, !feeds, tool.previews.windows.isEmpty {
                Text("Links and videos open in a small window that stays on top.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            } else if !windows.isEmpty {
                ScrollView {
                    VStack(spacing: 6) { ForEach(windows) { FloatRow(tool: tool, w: $0) } }
                }
                .frame(height: min(176, CGFloat(windows.count) * 50 - 6))
                .scrollBounceBehavior(.basedOnSize)
            }
            if feeds {
                HStack(spacing: 8) {
                    HoodButton(title: filter ? "Filter on" : "Filter off", symbol: "line.3.horizontal.decrease", label: true) { filter.toggle() }
                    HoodButton(title: "Sign in to X", symbol: "person.crop.circle", label: true) { AppModel.shared.notch.hide(); tool.openXLogin() }
                    Spacer()
                    HoodButton(title: "Words to hide", symbol: "gearshape.fill", label: true) { AppModel.shared.notch.hide(); AppModel.shared.settings.show("feeds") }
                }
            }
        }
        .frame(width: 560)
        .animation(Motion.page, value: windows.map(\.id))
        .animation(Motion.page, value: invalid)
        .onAppear { copied = FloatTool.clipboardLink(); if AppModel.shared.notch.state.focus > 0, !feeds { focused = true } }
        .onChange(of: text) { invalid = false }
    }

    private func go() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { focused = true; return }
        if feeds {
            let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            open(FloatURL.pastedLink(query)?.absoluteString ?? "https://x.com/search?q=\(escaped)&f=live")
        } else if tool.submit(query, from: AppModel.shared.notch.anchor) {
            AppModel.shared.notch.hide()
        } else { invalid = true }
    }

    private func open(_ url: String) {
        if tool.open(url, kind: feeds ? .web : nil, from: AppModel.shared.notch.anchor) { AppModel.shared.notch.hide() } else { invalid = true }
    }

    private func feed(_ site: FeedSite, _ title: String) -> some View {
        let w = tool.state.windows.first { $0.site == site && $0.kind == .web }
        return BigTile(title: title, detail: w == nil ? (site == .x ? "Your timeline" : "Ideas for you") : w!.hidden ? "Hidden, click to show" : "Open now") {
            let from = AppModel.shared.notch.anchor
            AppModel.shared.notch.hide()
            tool.showFeed(site, from: from)
        } icon: {
            if site == .x { Image(nsImage: FeedMark.x).resizable().frame(width: 21, height: 21) } else { Image(systemName: "pin.fill").font(.system(size: 20, weight: .semibold)) }
        }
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
            Image(systemName: w.kind == .video ? "play.rectangle.fill" : "macwindow").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).frame(width: 24)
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
    @State private var app = MusicApp.preferred
    private var float: FloatTool? { AppModel.shared.tool("float") as? FloatTool }

    var body: some View {
        VStack(spacing: 12) {
            MusicDeck(app: app).id(app)
            if MusicApp.spotify.url != nil {
                LensPicker(options: MusicApp.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { app }, set: { if let new = $0 { app = new } }))
            }
            if let video = float?.activeVideo { VideoDeck(video: video) }
        }
        .frame(width: 480)
    }
}

private struct MusicDeck: View {
    let app: MusicApp
    @State private var track: String?
    @State private var artist: String?
    @State private var playing: Bool?
    @State private var running = false
    @State private var busy = false
    @State private var problem: String?
    private let events = NSWorkspace.shared.notificationCenter

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: app.symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                .symbolEffect(.bounce, value: track)
                .frame(width: 66, height: 66)
                .background(app.tint.mix(with: .black, by: 0.1), in: .rect(cornerRadius: 17, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(track ?? app.rawValue).font(.system(size: 16, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                Text(problem ?? artist ?? (running ? "Nothing playing" : "Not open")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(problem == nil ? .white.opacity(0.78) : .orange).lineLimit(1)
            }
            Spacer(minLength: 0)
            if running {
                HoodButton(title: "Previous", symbol: "backward.fill") { send(.previous) }
                HoodButton(title: playing == true ? "Pause" : "Play", symbol: playing == true ? "pause.fill" : playing == false ? "play.fill" : "playpause.fill", filled: true) { send(.play) }
                HoodButton(title: "Next", symbol: "forward.fill") { send(.next) }
            } else {
                HoodButton(title: "Open", symbol: "arrow.up.right", filled: true, label: true) {
                    if let url = app.url { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
                }
            }
        }
        .padding(12).well(radius: 24)
        .animation(Motion.page, value: track)
        .onAppear { running = app.process != nil }
        .onReceive(events.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in running = app.process != nil }
        .onReceive(events.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in running = app.process != nil }
        .onReceive(DistributedNotificationCenter.default().publisher(for: app.notification)) { note in
            guard let state = note.userInfo?["Player State"] as? String else { return }
            playing = state == "Playing"
            track = state == "Stopped" ? nil : note.userInfo?["Name"] as? String
            artist = state == "Stopped" ? nil : note.userInfo?["Artist"] as? String
        }
    }

    private func send(_ action: MusicApp.Transport) {
        guard !busy, let process = app.process, let url = process.bundleURL else { return }
        let pid = process.processIdentifier
        (busy, problem) = (true, nil)
        Task {
            let result = await Task.detached(priority: .userInitiated) { MusicApp.send(action, url: url, pid: pid) }.value
            busy = false
            switch result {
            case .ok: break
            case .denied: problem = "Allow Nook under Privacy → Automation"
            case .unavailable: problem = "\(app.rawValue) didn’t answer"
            }
        }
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
