import AppKit

// What is playing, from Windows' own media controls: the Mac asks the players themselves (`Notch/MusicApp.swift`).

extension MusicApp {
    nonisolated static func send(_ action: Transport, url: URL, pid: pid_t) -> Response {
        let key = switch action { case .previous: "back"; case .play: "play"; case .next: "next" }
        return nook { Windows.values("music.do", ["id": Int(pid), "what": key]).yes("ok") } ? .ok : .unavailable
    }
    /// Asks on the main thread, from wherever this is.
    private nonisolated static func nook(_ f: @MainActor () -> Bool) -> Bool { Thread.isMainThread ? MainActor.assumeIsolated(f) : DispatchQueue.main.sync { MainActor.assumeIsolated(f) } }

    /// The cover comes as a file the host keeps while the track plays.
    nonisolated static func spotifyCover(_ value: String?) -> URL? { value.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } }

    static func playing(_ bundleID: String, pid: pid_t) async -> (state: String, track: String, artist: String, cover: URL?)? {
        guard let v = await Windows.ask("music.now", ["app": bundleID]) as? Windows.Values, let state = v.text("state") else { return nil }
        return (state, v.text("name") ?? "", v.text("artist") ?? "", spotifyCover(v.text("cover")))
    }
}

/// Where the Mac's players announce a new track. Here Windows does, for both of them.
enum DistributedNotificationCenter {
    private static let center = NotificationCenter()
    private static var ear: Windows.Ear?
    static func `default`() -> NotificationCenter {
        if ear == nil {
            ear = Windows.on("music") { v in
                guard let app = MusicApp.allCases.first(where: { $0.bundleID == v.text("app") }) else { return }
                center.post(name: app.notification, object: nil, userInfo: ["Player State": v.text("state") ?? "Stopped", "Name": v.text("name") ?? "", "Artist": v.text("artist") ?? "", "Album Art URL": v.text("cover") ?? ""])
            }
            Windows.call("music.follow")
        }
        return center
    }
}
