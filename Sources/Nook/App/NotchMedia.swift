import AppKit
import NookCore
import SwiftUI

/// Transport commands go only to the chosen, already-running player, after a button press.
/// Resolve the four-character codes from that player's own scripting dictionary.
enum MusicApp: String, CaseIterable, Identifiable {
    case music = "Music", spotify = "Spotify"
    var id: Self { self }
    var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    var tint: Color { self == .music ? .pink : .green }
    var symbol: String { self == .music ? "music.note" : "waveform" }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var process: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
    var notification: Notification.Name {
        .init(self == .music ? "com.apple.Music.playerInfo" : "com.spotify.client.PlaybackStateChanged")
    }
    static var preferred: Self { Self.music.process == nil && Self.spotify.process != nil ? .spotify : .music }

    enum Transport: String, Sendable {
        case previous = "previous track", play = "playpause", next = "next track"
    }
    enum Response: Sendable { case ok, unavailable, denied }

    nonisolated static func codes(for action: Transport, in url: URL) -> (UInt32, UInt32)? {
        guard let bundle = Bundle(url: url),
              let dictionary = bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String,
              let file = bundle.url(forResource: dictionary, withExtension: nil),
              let document = try? XMLDocument(contentsOf: file, options: .nodeLoadExternalEntitiesNever),
              let commands = try? document.nodes(forXPath: "//command[@name='\(action.rawValue)']/@code"),
              let value = commands.first?.stringValue, value.utf8.count == 8 else { return nil }
        let bytes = Array(value.utf8)
        func four(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { ($0 << 8) | UInt32($1) } }
        return (four(bytes.prefix(4)), four(bytes.suffix(4)))
    }

    nonisolated static func send(_ action: Transport, url: URL, pid: pid_t) -> Response {
        guard let (group, code) = codes(for: action, in: url) else { return .unavailable }
        let message = NSAppleEventDescriptor(eventClass: group, eventID: code,
                                             targetDescriptor: .init(processIdentifier: pid),
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do {
            let reply = try message.sendEvent(options: [.waitForReply, .canInteract], timeout: 6)
            let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
            return error == 0 ? .ok : error == -1743 ? .denied : .unavailable
        } catch {
            return (error as NSError).code == -1743 ? .denied : .unavailable
        }
    }
}

struct MusicControls: View {
    let app: MusicApp
    let titles: Bool
    @State private var track: String?
    @State private var artist: String?
    @State private var playing: Bool?
    @State private var error: String?
    @State private var busy = false
    @State private var running = false

    var body: some View {
        HStack(spacing: 6) {
            if running {
                Button(action: open) { heading }
                    .accessibilityHint("Opens " + app.rawValue)
                    .help("Open " + app.rawValue)
                transport(.previous, "backward.fill", "Previous track")
                transport(.play, playing.map { $0 ? "pause.fill" : "play.fill" } ?? "playpause.fill",
                          playing.map { $0 ? "Pause" : "Play" } ?? "Play or pause")
                transport(.next, "forward.fill", "Next track")
            } else {
                heading
                Button(action: open) {
                    Label("Open", systemImage: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(.white.opacity(0.1), in: .capsule)
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("Open " + app.rawValue)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle())
        .onAppear { running = app.process != nil }
        .onChange(of: titles) {
            track = nil
            artist = nil
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            running = app.process != nil
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            running = app.process != nil
            if !running {
                track = nil
                artist = nil
                playing = nil
            }
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: app.notification)) { note in
            guard running, let info = note.userInfo, let state = info["Player State"] as? String else { return }
            playing = state == "Playing"
            if titles {
                track = state == "Stopped" ? nil : info["Name"] as? String
                artist = state == "Stopped" ? nil : info["Artist"] as? String
            }
        }
    }

    private var heading: some View {
        NotchHeading(icon: app.symbol, tint: app.tint, title: (titles ? track : nil) ?? app.rawValue,
                     detail: error ?? (titles ? artist : nil) ?? (running ? "Playback controls" : "App is closed"))
            .frame(minHeight: 44)
    }

    private func open() {
        guard let url = app.url else { error = "App unavailable"; return }
        AppModel.shared.notch.hide()
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func transport(_ action: MusicApp.Transport, _ icon: String, _ label: String) -> some View {
        Button {
            guard !busy, let process = app.process, let url = process.bundleURL else { return }
            let pid = process.processIdentifier
            error = nil
            busy = true
            Task {
                let result = await Task.detached(priority: .userInitiated) { MusicApp.send(action, url: url, pid: pid) }.value
                busy = false
                switch result {
                case .ok: break
                case .denied: error = "Allow Automation in Settings"
                case .unavailable: error = "Check the player"
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(action == .play ? .black : .white)
                .frame(width: 34, height: 34)
                .background(action == .play ? .white : .clear, in: .circle)
                .frame(width: 44, height: 44)
        }
        .disabled(busy)
        .help(label + " in " + app.rawValue).accessibilityLabel(label)
    }
}

struct NotchSources: View {
    @Binding var source: MusicApp?
    let video: FloatController?
    let showFloat: Bool
    @State private var spotify = false

    var body: some View {
        GeometryReader { proxy in
            let expanded = proxy.size.width >= 480 && proxy.size.height >= 100
            Group {
                if expanded {
                    VStack(spacing: 8) {
                        sourceStrip(compact: false)
                        HStack(spacing: 6) {
                            if showFloat {
                                action("Open Link", icon: "link", compact: false) {
                                    AppModel.shared.notch.enterFloatLink()
                                }
                                action("Open File…", icon: "folder", compact: false) {
                                    guard let tool = AppModel.shared.tool("float") as? FloatTool else { return }
                                    AppModel.shared.notch.hide()
                                    tool.chooseFile()
                                }
                            }
                            Spacer(minLength: 0)
                            secondaryActions(compact: false)
                        }
                    }
                    .padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    HStack(spacing: 8) {
                        sourceStrip(compact: true)
                        HStack(spacing: 2) { secondaryActions(compact: true) }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .onAppear { spotify = MusicApp.spotify.url != nil }
    }

    private func sourceStrip(compact: Bool) -> some View {
        let selectedMusic = source ?? (video == nil ? MusicApp.preferred : nil)
        return HStack(spacing: 2) {
            if showFloat {
                MediaSourceButton(title: video == nil ? "Float" : "Video", icon: "pip", tint: .indigo,
                                  selected: video != nil && source == nil, compact: compact) {
                    if video == nil { AppModel.shared.notch.activate("float") }
                    else { source = nil }
                }
            }
            ForEach(MusicApp.allCases) { app in
                if app == .music || spotify {
                    MediaSourceButton(title: app.rawValue, icon: app.symbol, tint: app.tint,
                                      selected: selectedMusic == app, compact: compact) { source = app }
                }
            }
        }
        .padding(2)
        .background(.white.opacity(0.055), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.085))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback source")
    }

    @ViewBuilder private func secondaryActions(compact: Bool) -> some View {
        if let video, source == nil {
            let muteLabel = video.video.muted ? "Unmute" : "Mute"
            action(muteLabel, icon: video.video.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   compact: compact) { video.toggleMute() }
            speedMenu(video, compact: compact)
            action("Video Options", icon: "slider.horizontal.3", compact: compact) {
                AppModel.shared.notch.hide()
                video.bringForward()
                video.optionsOpen = true
            }
        } else if showFloat {
            action("YouTube", icon: "play.rectangle.fill", compact: compact, showsCompactTitle: true) {
                guard let tool = AppModel.shared.tool("float") as? FloatTool else { return }
                let origin = AppModel.shared.notch.anchor
                if tool.open("https://www.youtube.com/", from: origin) { AppModel.shared.notch.hide() }
            }
        }
    }

    private func action(_ title: String, icon: String, compact: Bool, showsCompactTitle: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            MediaActionLabel(title: title, icon: icon, compact: compact, showsCompactTitle: showsCompactTitle)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .accessibilityLabel(title)
        .help(title)
    }

    private func speedMenu(_ video: FloatController, compact: Bool) -> some View {
        let rate = VideoTime.rate(video.video.rate)
        return Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                let title = rate == 1 ? "1× (Normal)" : VideoTime.rate(rate)
                let selected = video.video.rate == rate
                Button {
                    video.setRate(rate)
                } label: {
                    if selected { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        } label: {
            MediaActionLabel(title: rate, icon: "speedometer", compact: compact, showsCompactTitle: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .fixedSize()
        .disabled(!video.canChangeSpeed)
        .opacity(video.canChangeSpeed ? 1 : 0.5)
        .accessibilityLabel("Playback speed")
        .accessibilityValue(rate)
        .help("Playback speed")
    }
}

private struct MediaSourceButton: View {
    let title: String
    let icon: String
    let tint: Color
    let selected: Bool
    let compact: Bool
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            let layout = compact ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 8))
            let accent = tint.mix(with: .white, by: 0.32)
            layout {
                Image(systemName: icon)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .foregroundStyle(selected ? accent : .white.opacity(0.65))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: compact ? 10.5 : 13, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.74))
            }
            .frame(minWidth: 44, maxWidth: .infinity)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.white.opacity(selected ? 0.15 : (hovered ? 0.065 : 0)))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(.white.opacity(contrast == .increased ? 0.5 : 0.20))
                        }
                    }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }
}

private struct MediaActionLabel: View {
    let title: String
    let icon: String
    let compact: Bool
    let showsCompactTitle: Bool
    @State private var hovered = false

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            if !compact || showsCompactTitle {
                Text(title)
                    .font(.system(size: compact ? 10 : 12, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, compact ? 5 : 11)
        .frame(minWidth: 44)
        .frame(height: 36)
        .background(.white.opacity(hovered ? 0.14 : 0.075), in: .rect(cornerRadius: 10))
        .frame(minHeight: 44)
        .contentShape(.rect)
        .onHover { hovered = $0 }
    }
}
