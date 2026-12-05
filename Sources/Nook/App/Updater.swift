import AppKit
import NookCore

/// Keeps Nook current from the GitHub releases of `repo`.
///
/// Battery: one wall-clock check a day (and a minute after launch if a day has passed), a
/// one-shot timer with an hour of leeway. Nothing else runs. A release is a zipped `Nook.app`
/// (`scripts/release.sh`); installing swaps the bundle in place and relaunches.
@Observable
final class Updater {
    static let repo = "SrihariPHS/menu-nook"
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    private(set) var status = ""
    private(set) var busy = false
    /// A newer version found while set to "Tell me".
    private(set) var available: String?
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private static let lastCheck = "updates.lastCheck"

    func start() { schedule() }

    private func schedule() {
        timer?.cancel()
        guard UpdateMode.current(Pref.updates) != .off else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheck)
        let wait = max(60, last + 86_400 - Date().timeIntervalSince1970)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + wait, leeway: .seconds(3600))
        t.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.check(userAsked: false) }
            }
        }
        t.resume()
        timer = t
    }

    /// Looks for a newer release. Installs it when set to Automatic or when you asked.
    func check(userAsked: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false; schedule() }
        status = "Checking…"
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheck)
        do {
            let release = try await latest()
            guard AppVersion.isNewer(release.version, than: Self.current) else {
                available = nil
                status = "Nook \(Self.current) is the latest version."
                return
            }
            if userAsked || UpdateMode.current(Pref.updates) == .automatic {
                status = "Downloading Nook \(release.version)…"
                do { try await install(release) } catch {
                    status = "Couldn't install Nook \(release.version): \(error.localizedDescription)"
                    return
                }
            } else {
                available = release.version
                status = "Nook \(release.version) is available."
            }
        } catch {
            status = "Couldn't check for updates: \(error.localizedDescription)"
        }
    }

    private struct Release { var version: String; var zip: URL }

    private func latest() async throws -> Release {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable { let tag_name: String; let assets: [Asset] }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("no release published yet") }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let zip = payload.assets.first(where: { $0.name == "Nook.zip" }) else { throw Failure("the release has no Nook.zip") }
        return Release(version: payload.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v")), zip: zip.browser_download_url)
    }

    /// Download, unzip, check it's really Nook and the version promised, swap the bundle, relaunch.
    private func install(_ release: Release) async throws {
        let (file, _) = try await URLSession.shared.download(from: release.zip)
        let dir = FileManager.default.temporaryDirectory.appending(path: "nook-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path])
        let app = dir.appending(path: "Nook.app")
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == release.version
        else { throw Failure("the download wasn't the expected Nook") }
        let here = Self.destination
        if FileManager.default.fileExists(atPath: here.path) {
            _ = try FileManager.default.replaceItemAt(here, withItemAt: app)
        } else {
            try FileManager.default.createDirectory(at: here.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: app, to: here)
        }
        status = "Updated to \(release.version). Restarting…"
        relaunch(here)
    }

    /// Where the new copy goes: over this one, unless its folder is read-only. A downloaded app
    /// opened where it landed runs from a read-only copy macOS makes (App Translocation, a folder
    /// named "d"), and a disk image is read-only too; then the update installs into Applications.
    static var destination: URL {
        let here = Bundle.main.bundleURL
        let fm = FileManager.default
        if fm.isWritableFile(atPath: here.deletingLastPathComponent().path), !here.path.contains("/AppTranslocation/") { return here }
        let name = here.lastPathComponent
        let system = URL(fileURLWithPath: "/Applications")
        if fm.isWritableFile(atPath: system.path) { return system.appending(path: name) }
        return fm.homeDirectoryForCurrentUser.appending(path: "Applications/\(name)")
    }

    /// A tiny shell waits for this process to quit, then opens the new copy.
    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func run(_ tool: String, _ args: [String]) async throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { p.waitUntilExit(); done.resume() }
        }
        guard p.terminationStatus == 0 else { throw Failure("couldn't unpack the update") }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}

nonisolated enum UpdateMode: String, Choice {
    case automatic, notify, off
    var label: String { ["Automatically", "Tell me", "Off"][Self.allCases.firstIndex(of: self)!] }
}
