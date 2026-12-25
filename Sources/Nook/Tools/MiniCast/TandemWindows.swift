import AppKit
import NookCore

/// Tandem's windows, as Nook sees them. On a Mac they are in a program of their own (Sources/TandemWindow) that is started for the
/// first one and ends with the last, because a web view leaves memory and work behind in whatever opened it. On Windows the web
/// view is the system's and does go, so they are Nook's own.
final class TandemWindows {
    static let shared = TandemWindows()
    private var service: TandemService { .shared }

    static func show(_ device: TandemDevice?) { shared.show(device) }

    /// Whatever a window was waiting for: Tandem has started, or can't.
    func tell() {
        guard any else { return }
        if service.state == .on { ready(TandemService.home, service.key) } else if let problem = service.problem { trouble(problem) }
    }
    func need() {
        service.resume()
        tell()
    }
    func learned(_ id: String) { TandemDevice.learned(id); Task { await service.find() } }
    func forgot(_ id: String) { TandemDevice.forgot(id) }

    #if PORT
    var any: Bool { !TandemScreen.open.isEmpty }
    func closeAll() { TandemScreen.closeAll() }
    private func show(_ device: TandemDevice?) {
        TandemScreen.nook = self
        TandemScreen.show(device?.id ?? "", name: device?.name ?? "Tandem", phone: device?.phone ?? false)
        AppModel.shared.notch.hide()
    }
    private func ready(_ home: String, _ key: String) { TandemScreen.ready(home, key: key) }
    private func trouble(_ text: String) { TandemScreen.trouble(text) }
    #else
    private var process: Process?
    private var input: FileHandle?
    private var lines = LineReader()
    private var round = 0
    private var asked = 0
    private(set) var ids: [String] = []

    var any: Bool { process != nil || !next.isEmpty }
    /// Waiting for the last ones to have gone.
    private var next: [[String: Any]] = []

    private static let program: URL = {
        if let test = ProcessInfo.processInfo.environment["NOOK_TANDEM_WINDOW"] { return URL(filePath: test) }
        return Bundle.main.bundleURL.appending(path: "Contents/Helpers/Tandem.app/Contents/MacOS/Tandem")
    }()

    private func show(_ device: TandemDevice?) {
        AppModel.shared.notch.hide()
        // While the press still counts as yours, so the window may come to the front.
        NSApp.activate()
        next.append(["do": "show", "id": device?.id ?? "", "name": device?.name ?? "Tandem", "phone": device?.phone ?? false])
        if process != nil { return flush() }
        if Helpers.wait("tandem-window", then: { [weak self] in self?.start() }) { return }
        start()
    }
    private func flush() {
        asked += next.count
        next.forEach(say)
        next = []
        if let process { NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(from: .current) }
    }

    private func start() {
        guard process == nil, !next.isEmpty else { return }
        (lines, asked, ids) = (LineReader(), 0, [])
        round += 1
        let mine = round, p = Process(), to = Pipe(), from = Pipe()
        p.executableURL = Self.program
        (p.standardInput, p.standardOutput, p.standardError) = (to, from, FileHandle.nullDevice)
        _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        from.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in TandemWindows.shared.hear(data, mine) }
        }
        p.terminationHandler = { _ in Task { @MainActor in TandemWindows.shared.gone(mine) } }
        do { try p.run() } catch { next = []; return Alerts.card(.init(symbol: "macbook.and.iphone", tint: .white, title: "Tandem’s window couldn’t open", subtitle: error.localizedDescription, actions: [.init(id: "ok", title: "OK", prominent: true)], tag: "tandem")) { _ in } }
        (process, input) = (p, to.fileHandleForWriting)
        service.rest()
        flush()
    }

    func closeAll() {
        next = []
        Helpers.wait("tandem-window", then: nil)
        guard let process else { return }
        round += 1
        Helpers.leave("tandem-window", process, input)
        (self.process, input, ids) = (nil, nil, [])
    }
    /// It ended by itself, so there is nothing more to close.
    private func gone(_ mine: Int) {
        guard mine == round else { return }
        round += 1
        (process, input, ids) = (nil, nil, [])
        service.rest()
    }

    func say(_ d: [String: Any]) {
        guard let input, let data = try? JSONSerialization.data(withJSONObject: d) else { return }
        try? input.write(contentsOf: data + Data("\n".utf8))
    }
    private func ready(_ home: String, _ key: String) { say(["do": "ready", "home": home, "key": key]) }
    private func trouble(_ text: String) { say(["do": "trouble", "text": text]) }

    private func hear(_ data: Data, _ mine: Int) {
        guard mine == round else { return }
        for line in lines.add(data) ?? [] {
            guard mine == round, let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let event = d["event"] as? String else { continue }
            let id = d["id"] as? String ?? ""
            switch event {
            case "need": need()
            case "windows":
                let new = d["ids"] as? [String] ?? []
                if !Set(new).isSubset(of: ids), let process { NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(from: .current) }
                ids = new
                if ids.isEmpty, d["shown"] as? Int == asked, next.isEmpty { closeAll(); service.rest() }
            case "learned": learned(id)
            case "forgot": forgot(id)
            default: heard(d)
            }
        }
    }
    /// Only checks have more to say.
    var heard: ([String: Any]) -> Void = { _ in }
    #endif
}

#if PORT
extension TandemWindows: TandemScreens { func changed() { service.rest() } }
#endif
