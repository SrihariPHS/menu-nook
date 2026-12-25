import AppKit
import NookCore

/// Keeps Nook current from the `dist` branch, as on a Mac: one check a day, and nothing else runs.
@Observable
final class Updater {
    static let repo = "SrihariPHS/menu-nook"
    static var current: String { Windows.values("app.about").text("version") ?? "0" }

    private(set) var status = ""
    private(set) var busy = false
    private(set) var available: String?
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private static let lastCheck = "updates.lastCheck"

    /// What comes inside this Nook and is updated along with it.
    static let parts: [(name: String, version: String)] = (FlickLink.inside == nil ? [] : [("Flick", "")]) + (SyncHost.inside == nil ? [] : [("ClipSync", "")])
    func flickFinished() {}

    func start() { schedule() }

    private func schedule() {
        timer?.cancel()
        guard UpdateMode.current(Pref.updates) != .off else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheck)
        let wait = max(60, last + 86_400 - Date().timeIntervalSince1970)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + wait, leeway: .seconds(3600))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { guard let self else { return }; Task { await self.check(userAsked: false) } } }
        t.resume()
        timer = t
    }

    func check(userAsked: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false; schedule() }
        status = "Checking…"
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheck)
        let base = "https://raw.githubusercontent.com/\(Self.repo)/dist/"
        guard let found = await Windows.ask("web.get", ["url": base + "VERSION-windows"]) as? String, !found.isEmpty else { status = "Couldn't check for updates."; return }
        let version = found.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AppVersion.isNewer(version, than: Self.current) else { available = nil; status = "Nook \(Self.current) is the latest version."; return }
        guard userAsked || UpdateMode.current(Pref.updates) == .automatic else { available = version; status = "Nook \(version) is available."; return }
        status = "Downloading Nook \(version)…"
        // The host checks the download is Nook and the version promised, puts it in place and opens it again.
        let done = await Windows.ask("app.update", ["url": base + (Windows.values("app.about").text("arch") == "aarch64" ? "Nook-windows-arm64.zip" : "Nook-windows.zip"), "version": version]) as? [String: Any]
        if done?.yes("ok") == true { status = "Updated to \(version). Restarting…"; restart() } else { status = "Couldn't install Nook \(version): \(done?.text("why") ?? "the download didn’t finish")" }
    }

    func restart() { Windows.call("app.reopen"); NSApp.terminate(nil) }
}
