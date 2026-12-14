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
        HStack(spacing: 7) {
            Button(action: open) {
                HStack(spacing: 11) {
                    ZStack {
                        Circle().fill(AngularGradient(colors: [.black, .gray, .black, .black, .gray, .black],
                                                      center: .center))
                        ForEach(0..<6) { index in
                            Circle().stroke(.black.opacity(0.6), lineWidth: 0.8).padding(CGFloat(index * 2 + 1))
                        }
                        Circle().fill(app.tint.gradient).padding(13)
                        Image(systemName: app.symbol).font(.system(size: 10, weight: .bold))
                    }
                    .frame(width: 47, height: 47)
                    .rotationEffect(.degrees(Motion.moves && playing == true ? 30 : 0))
                    .animation(Motion.pop, value: playing)
                    VStack(alignment: .leading, spacing: 3) {
                        Text((titles ? track : nil) ?? app.rawValue)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                        Text(error ?? (running ? (titles ? artist : nil) ?? "Playback controls" : "Open player"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .help("Open " + app.rawValue)
            if running {
                transport(.previous, "backward.fill", "Previous track")
                transport(.play, playing.map { $0 ? "pause.fill" : "play.fill" } ?? "playpause.fill", "Play or pause")
                transport(.next, "forward.fill", "Next track")
            } else {
                Button("Open", action: open)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 55, height: 30).background(app.tint.opacity(0.2), in: .capsule)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(SoftPress())
        .onAppear { running = app.process != nil }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            running = app.process != nil
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            running = app.process != nil
            if !running { track = nil; artist = nil; playing = nil }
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
                .frame(width: 30, height: 30)
                .background(action == .play ? .white : .clear, in: .circle)
                .contentShape(.circle)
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
        HStack(spacing: 3) {
            if showFloat {
                NotchAction(label: video == nil ? "Float" : "Video", icon: "pip", tint: .indigo, selected: video != nil && source == nil) {
                    if video == nil { AppModel.shared.notch.activate("float") }
                    else { withAnimation(Motion.layout) { source = nil } }
                }
                .accessibilityAddTraits(video != nil && source == nil ? .isSelected : [])
            }
            ForEach(MusicApp.allCases) { app in
                if app == .music || spotify {
                    NotchAction(label: app.rawValue, icon: app.symbol, tint: app.tint, selected: (source ?? (video == nil ? MusicApp.preferred : nil)) == app) {
                        withAnimation(Motion.layout) { source = app }
                    }
                    .accessibilityAddTraits((source ?? (video == nil ? MusicApp.preferred : nil)) == app ? .isSelected : [])
                }
            }
            if let video, source == nil {
                NotchAction(label: video.video.muted ? "Unmute" : "Mute",
                            icon: video.video.muted ? "speaker.slash" : "speaker.wave.2", tint: .cyan) {
                    video.toggleMute()
                }
                NotchAction(label: "Options", icon: "slider.horizontal.3", tint: .orange) {
                    AppModel.shared.notch.hide()
                    video.bringForward()
                    video.optionsOpen = true
                }
            } else if showFloat {
                NotchAction(label: "YouTube", icon: "play.rectangle.fill", tint: .red) {
                    guard let tool = AppModel.shared.tool("float") as? FloatTool else { return }
                    let origin = AppModel.shared.notch.anchor
                    if tool.open("https://www.youtube.com/", from: origin) { AppModel.shared.notch.hide() }
                }
            }
        }
        .onAppear { spotify = MusicApp.spotify.url != nil }
    }
}
