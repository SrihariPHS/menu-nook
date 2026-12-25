import AppKit
import NookCore

/// Keeps Nook current from the `dist` branch of `repo`.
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
    /// An update that arrived while Flick was doing something for you. It goes in once Flick is done.
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private static let lastCheck = "updates.lastCheck"

    func start() { schedule() }

    /// What comes inside this Nook, by name and version, and is updated along with it.
    static let parts: [(name: String, version: String)] = {
        var all: [(String, String)] = []
        if let flick = FlickLink.inside.flatMap({ Bundle(url: $0) }) { all.append(("Flick", flick.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")) }
        if SyncHost.inside != nil { all.append(("ClipSync", Bundle.main.object(forInfoDictionaryKey: "NookClipSync") as? String ?? "")) }
        if TandemService.inside != nil { all.append(("Tandem", Bundle.main.object(forInfoDictionaryKey: "NookTandem") as? String ?? "")) }
        return all
    }()

    /// Flick has finished, or was closed. A moment later, in case you ask it something else.
    func flickFinished() {
        guard waiting else { return }
        waiting = false
        schedule(in: 120)
    }

    private func schedule(in soon: Double? = nil) {
        timer?.cancel()
        guard soon != nil || UpdateMode.current(Pref.updates) != .off else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheck)
        let wait = soon ?? max(60, last + 86_400 - Date().timeIntervalSince1970)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + wait, leeway: .seconds(soon == nil ? 3600 : 30))
        t.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.check(userAsked: soon != nil) }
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
                // Both are replaced together, and Flick may be in the middle of something in your apps.
                guard !FlickLink.shared.busy else {
                    (waiting, available) = (true, release.version)
                    status = "Nook \(release.version) is ready. It goes in when Flick has finished."
                    return
                }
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

    /// The `dist` branch holds the newest build: `VERSION` and `Nook.zip` (see `scripts/release.sh`).
    private func latest() async throws -> Release {
        let base = "https://raw.githubusercontent.com/\(Self.repo)/dist/"
        let request = URLRequest(url: URL(string: base + "VERSION")!, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let version = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty
        else { throw Failure("no release published yet") }
        return Release(version: version, zip: URL(string: base + "Nook.zip")!)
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
        let here = Self.destination, flick = await FlickLink.shared.closeForUpdate()
        if flick { UserDefaults.standard.set(true, forKey: Pref.flickReopen) }
        do { try swap(app, into: here) } catch {
            if flick { UserDefaults.standard.removeObject(forKey: Pref.flickReopen); FlickLink.shared.reopen() }
            throw error
        }
        status = "Updated to \(release.version). Restarting…"
        relaunch(here, clearing: dir)
    }

    /// In one step, so nothing ever sees half a Nook. `replaceItemAt` lets macOS list the app while it is still taking the old one apart, and
    /// then it won't open what it listed. The old one is left where the new one was, to be cleared once this has quit.
    private func swap(_ app: URL, into here: URL) throws {
        if renamex_np(app.path, here.path, UInt32(RENAME_SWAP)) == 0 {
            // In place already.
        } else if FileManager.default.fileExists(atPath: here.path) {
            _ = try FileManager.default.replaceItemAt(here, withItemAt: app)
        } else {
            try FileManager.default.createDirectory(at: here.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: app, to: here)
        }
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

    /// Quits Nook and opens it again.
    func restart() { relaunch(Bundle.main.bundleURL) }

    /// A tiny shell waits for this process to quit, then opens the new copy. macOS is asked to list the app afresh first: it won't open one
    /// that isn't what it listed. And `open` says all is well even then, so it looks for itself, and tries again.
    private func relaunch(_ app: URL, clearing used: URL? = nil) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; [ -n \"$2\" ] && rm -rf \"$2\"; for i in 1 2 3 4 5; do \"$3\" -f \"$0\"; open \"$0\"; sleep 2; pgrep -qf \"$1\" && exit; done",
                       app.path, "^(/private)?" + NSRegularExpression.escapedPattern(for: app.path) + "/Contents/MacOS/", used?.path ?? "",
                       "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"]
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
