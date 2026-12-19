import AppKit
import NookCore
import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Floating windows, like picture in picture: a page (X, say) you scroll while you work, or just
/// a video (YouTube, a file) with subtitles you place and style. Resize, move, keep on top or
/// not; they stay when the notch closes and come back after a restart.
///
/// Battery: a hidden window pauses its media; WebKit throttles pages you can't see; ads and
/// trackers are blocked; video files play through AVPlayer on the media engine. With no windows,
/// Float costs nothing: no web process exists until you open one.
@Observable
final class FloatTool: NookTool {
    static let cornerKeys = ["top-left", "top-right", "bottom-left", "bottom-right"]
    static let cornerNames = ["Top left", "Top right", "Bottom left", "Bottom right"]
    let id = "float"
    let name = "Videos"
    var symbol: String { "pip" }
    var tint: Color { .indigo }
    var showsTile: Bool { Pref.bool(Pref.floatShow) }
    let previews = FloatPreviews()
    var badge: String? {
        let count = floatWindows.count + previews.windows.count
        return count > 0 ? String(count) : nil
    }
    // Keep every window reachable if Feeds is switched off.
    var floatWindows: [FloatWindowState] {
        guard Pref.bool(Pref.feedsShow) else { return state.windows }
        return state.windows.filter { $0.kind == .video || $0.site == nil || $0.site == .youtube }
    }
    /// Pages of your own, beside the sites Quick View knows.
    var sitePages: [FloatBookmark] {
        state.bookmarks.filter { b in URL(string: b.url).map { FeedSite.match($0) == nil && !FloatURL.looksLikeVideo($0) } ?? false }
    }

    var activeVideo: FloatController? {
        guard let w = state.windows.last(where: { $0.kind == .video && !$0.hidden }) else { return nil }
        return controllers[w.id]
    }

    var visibleVideos: [FloatController] {
        state.windows.compactMap { window in
            guard window.kind == .video, !window.hidden else { return nil }
            return controllers[window.id]
        }
    }

    private(set) var state = FloatState()
    @ObservationIgnored private var controllers: [UUID: FloatController] = [:]
    @ObservationIgnored private let store = JSONStore<FloatState>.appSupport("float")
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    @ObservationIgnored private(set) var edge: FloatDrop?

    func start() {
        edge = FloatDrop(tool: self)
        state = store.load().value ?? FloatState()
        var recovered = Set<UUID>()
        for i in state.windows.indices where state.windows[i].kind == .web {
            if state.windows[i].recoverXSignIn() { recovered.insert(state.windows[i].id) }
            state.windows[i].site = URL(string: state.windows[i].url).flatMap(FeedSite.match)
        }
        if !recovered.isEmpty { save() }
        if !Pref.bool("float.pinterestAdded") {
            if let pin = FloatBookmark.defaults.first(where: { $0.title == "Pinterest" }),
               !state.bookmarks.contains(where: { $0.url == pin.url }) {
                state.bookmarks.insert(pin, at: min(1, state.bookmarks.count))
                save()
            }
            UserDefaults.standard.set(true, forKey: "float.pinterestAdded")
        }
        guard Pref.bool(Pref.floatRestore) else {
            state.windows = []
            return save()
        }
        // Hidden windows wait until you show them (no page loads for them now).
        for w in state.windows where !w.hidden {
            make(w)
            if recovered.contains(w.id) { controllers[w.id]?.showXHelp() }
        }
    }

    func willTerminate() {
        edge?.stop()
        previews.closeAll()
        saveWork?.cancel()
        try? store.save(state)
    }

    // MARK: Windows

    /// Opens a link, a site, words to search for, or a file. `kind` nil: a video link floats as
    /// just the video, anything else as a page.
    @discardableResult
    func open(_ raw: String, kind: FloatKind? = nil, from origin: NSRect? = nil) -> Bool {
        guard let url = FloatURL.normalize(raw) else { return false }
        let kind = kind ?? (FloatURL.looksLikeVideo(url) ? .video : .web)
        let site = kind == .web ? FeedSite.match(url) : nil
        let size: (Double, Double) = kind == .video ? (520, 292.5) : site?.size ?? (396, 700)
        let screen = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var (x, y) = FloatURL.corner(Int(Pref.string(Pref.floatCorner)) ?? 3, size: size,
                                     screen: (screen.minX, screen.minY, screen.width, screen.height))
        // Don't stack exactly on top of another window.
        let step = Double(state.windows.count % 5) * 28
        x += x > screen.midX ? -step : step
        y += y > screen.midY ? -step : step
        var w = FloatWindowState(kind: kind, url: url.absoluteString, title: url.isFileURL ? url.lastPathComponent : (url.host ?? ""),
                                 x: x, y: y, width: size.0, height: size.1, pinned: Pref.bool(Pref.floatPinNew),
                                 mobile: Pref.bool(Pref.floatMobile) && site?.desktop != true)
        w.site = site
        if let site, let rect = state.savedFrames?[site.rawValue] {
            w.x = rect.minX
            w.y = rect.minY
            w.width = rect.width
            w.height = rect.height
        }
        state.windows.append(w)
        save()
        make(w, from: origin)
        return true
    }

    func showFeed(_ site: FeedSite, from origin: NSRect? = nil) {
        if let saved = state.windows.last(where: { $0.kind == .web && ($0.site == site || URL(string: $0.url).flatMap(FeedSite.match) == site) }) {
            setHidden(saved.id, false, from: origin)
        } else { open(site.home, kind: .web, from: origin) }
    }

    /// A page on a site, in the window that site already has.
    func visit(_ site: FeedSite, _ url: URL, from origin: NSRect? = nil) {
        guard let saved = state.windows.last(where: { $0.kind == .web && $0.site == site }) else { open(url.absoluteString, kind: .web, from: origin); return }
        setHidden(saved.id, false, from: origin)
        controllers[saved.id]?.go(url.absoluteString)
    }

    func toggleFeed(_ site: FeedSite, from origin: NSRect? = nil) {
        AppModel.shared.notch.putAway()
        if let visible = state.windows.last(where: { $0.kind == .web && $0.site == site && !$0.hidden }) {
            setHidden(visible.id, true)
        } else {
            showFeed(site, from: origin)
        }
    }

    func openXLogin() {
        AppModel.shared.notch.putAway()
        if let saved = state.windows.last(where: { $0.kind == .web && $0.site == .x }) {
            setHidden(saved.id, false)
            controllers[saved.id]?.openXLogin()
            controllers[saved.id]?.bringForward()
        } else {
            open(XSignIn.login, kind: .web)
            if let id = state.windows.last?.id { controllers[id]?.bringForward() }
        }
    }

    private func make(_ w: FloatWindowState, from origin: NSRect? = nil) {
        controllers[w.id] = FloatController(state: w, origin: origin, onChange: { [weak self] in self?.update($0) }, onClose: { [weak self] in self?.removed($0) })
    }

    private func update(_ w: FloatWindowState) {
        guard let i = state.windows.firstIndex(where: { $0.id == w.id }) else { return }
        let was = state.windows[i].hidden
        state.windows[i] = w
        if was != w.hidden { releaseLater(w.id) }
        // Login redirects can carry short-lived parameters. Restore only the public entry point.
        if w.site == .x, let path = URL(string: w.url)?.path,
           path.hasPrefix("/i/jf/") || path.hasPrefix("/i/flow/login") || path == "/login" {
            state.windows[i].url = XSignIn.login
            state.windows[i].title = "X"
        }
        if let site = w.site, w.kind == .web {
            state.remember(site, frame: CGRect(x: w.x, y: w.y, width: w.width, height: w.height))
        }
        save()
    }

    private func removed(_ id: UUID) {
        releases.removeValue(forKey: id)?.cancel()
        controllers[id] = nil
        state.windows.removeAll { $0.id == id }
        save()
    }

    func controller(_ id: UUID) -> FloatController? { controllers[id] }

    /// A website put away for a good while gives back its memory, and everything it was doing stops.
    /// It opens again at the same address. One with something half-written, a call going, or sound
    /// you kept playing is left alone.
    @ObservationIgnored private var releases: [UUID: DispatchWorkItem] = [:]
    private func releaseLater(_ id: UUID) {
        releases.removeValue(forKey: id)?.cancel()
        guard let window = state.windows.first(where: { $0.id == id }), window.hidden, window.kind == .web, Pref.bool(Pref.floatPauseHidden) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            releases[id] = nil
            Task {
                guard let c = self.controllers[id], c.state.hidden else { return }
                if await c.isBusy() { return self.releaseLater(id) }
                guard c.state.hidden, self.controllers[id] === c else { return }
                c.release()
                self.controllers[id] = nil
            }
        }
        releases[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (ProcessInfo.processInfo.isLowPowerModeEnabled ? 180 : 600), execute: work)
    }

    func setHidden(_ id: UUID, _ hidden: Bool, from origin: NSRect? = nil) {
        if let c = controllers[id] { return c.setHidden(hidden, from: origin) }
        guard !hidden, var w = state.windows.first(where: { $0.id == id }) else { return }
        w.hidden = false
        update(w)
        make(w, from: origin)
    }

    func close(_ id: UUID) {
        if let c = controllers[id] { c.close() } else { removed(id) }
    }

    func closeAll() {
        previews.closeAll()
        state.windows.map(\.id).forEach(close)
    }

    var anyVisible: Bool { previews.visible || state.windows.contains { !$0.hidden } }

    /// The shortcut: hide every window, or bring them all back.
    func toggleFloat() {
        let windows = floatWindows
        guard !windows.isEmpty || !previews.windows.isEmpty else {
            AppModel.shared.notch.reveal(id, typing: true)
            return
        }
        let hide = previews.visible || windows.contains { !$0.hidden }
        previews.setHidden(hide)
        for w in windows { setHidden(w.id, hide) }
    }

    func toggleAll() {
        let hide = anyVisible
        if state.windows.isEmpty && previews.windows.isEmpty { AppModel.shared.notch.reveal(id, typing: true); return }
        previews.setHidden(hide)
        for w in state.windows { setHidden(w.id, hide) }
    }

    func addBookmark(title: String, url: String) {
        guard !state.bookmarks.contains(where: { $0.url == url }) else { return }
        let name = title.isEmpty ? (URL(string: url)?.host ?? url) : String(title.prefix(24))
        state.bookmarks.append(FloatBookmark(title: name, url: url))
        save()
    }

    func removeBookmark(_ b: FloatBookmark) {
        state.bookmarks.removeAll { $0 == b }
        save()
    }

    private func save() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            try? self.store.save(self.state)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Windows by number (1 is the first opened), title or link words, or "all".
    private func find(_ query: String) -> [FloatWindowState] {
        let q = query.lowercased()
        if q.isEmpty || q == "all" { return state.windows }
        if let n = Int(q), n >= 1, n <= state.windows.count { return [state.windows[n - 1]] }
        return state.windows.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }
    }

    // MARK: Tile

    func click(from origin: NSRect?) {
        if origin != nil, NSEvent.modifierFlags.contains(.option), let link = Self.clipboardLink(), open(link, from: origin) {
            AppModel.shared.notch.putAway()
            return
        }
        if let w = floatWindows.last(where: { $0.hidden }) {
            AppModel.shared.notch.putAway()
            setHidden(w.id, false, from: origin)
        } else {
            AppModel.shared.notch.reveal(id, typing: true)
        }
    }

    func submit(_ text: String, from origin: NSRect? = nil) -> Bool {
        guard let url = FloatURL.entry(text) else { return false }
        if url.isFileURL {
            guard Self.supports(url), FileManager.default.isReadableFile(atPath: url.path),
                  !["srt", "vtt"].contains(url.pathExtension.lowercased()) else { return false }
            return open(url.absoluteString, kind: .video, from: origin)
        }
        return open(url.absoluteString, from: origin)
    }

    static func supports(_ url: URL) -> Bool {
        if !url.isFileURL { return FloatURL.pastedLink(url.absoluteString) != nil }
        let ext = url.pathExtension.lowercased()
        if ["srt", "vtt"].contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audio)
    }

    func acceptsDrop(_ urls: [URL]) -> Bool { urls.contains(where: Self.supports) }

    func drop(_ urls: [URL]) { drop(urls, from: nil) }
    func drop(_ urls: [URL], from origin: NSRect?) {
        for u in urls where Self.supports(u) {
            if u.isFileURL, ["srt", "vtt"].contains(u.pathExtension.lowercased()) {
                // Subtitles for the newest video file window.
                if let w = state.windows.last(where: { $0.kind == .video && URL(string: $0.url)?.isFileURL == true }) {
                    if let c = controllers[w.id] { c.attachSubtitles(u); continue }
                    var s = w
                    s.subtitles = u.path
                    update(s)
                }
            } else {
                AppModel.shared.notch.putAway()
                open(u.absoluteString, kind: u.isFileURL ? .video : nil, from: origin)
            }
        }
    }

    /// Only explicit intent (picker or Tray) previews a non-media file.
    func floatFile(_ url: URL) {
        guard url.isFileURL else { return }
        AppModel.shared.notch.hide()
        AppModel.shared.notch.putAway()
        if Self.supports(url) && !["srt", "vtt"].contains(url.pathExtension.lowercased()) {
            open(url.absoluteString, kind: .video)
        } else {
            previews.open(url)
        }
    }

    func chooseFile() {
        let picker = NSOpenPanel()
        picker.prompt = "Float"
        picker.message = "Play a video or audio file, or preview a document with Quick Look."
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        NSApp.activate()
        picker.begin { [weak self] result in
            if result == .OK, let file = picker.url { self?.floatFile(file) }
        }
    }

    func menu() -> NSMenu? {
        var items: [NSMenuItem] = [ClosureMenuItem("Open a link…", symbol: "plus") { AppModel.shared.notch.reveal(self.id, typing: true) }] + state.bookmarks.map { b in ClosureMenuItem("Float \(b.title)", symbol: "pip.enter") { self.open(b.url) } }
        if let link = Self.clipboardLink() {
            items.append(ClosureMenuItem("Play the link I copied", symbol: "doc.on.clipboard") { self.open(link) })
        }
        items.insert(ClosureMenuItem("Open a video file…", symbol: "doc.viewfinder") { self.chooseFile() }, at: 1)
        if !state.windows.isEmpty || !previews.windows.isEmpty {
            items += [
                .separator(),
                ClosureMenuItem(anyVisible ? "Hide All" : "Show All", symbol: anyVisible ? "eye.slash" : "eye") { self.toggleAll() },
                ClosureMenuItem("Close All", symbol: "xmark") { self.closeAll() },
            ]
        }
        return NSMenu(items: items)
    }

    func settings() -> AnyView { AnyView(FloatSettingsPage(tool: self)) }

    /// A link on the clipboard, if there is one (read only when asked).
    static func clipboardLink() -> String? {
        let board = NSPasteboard.general
        guard !(board.types ?? []).contains(where: { $0.rawValue == "org.nspasteboard.ConcealedType" }),
              let value = board.string(forType: .URL) ?? board.string(forType: .string) else { return nil }
        return FloatURL.pastedLink(value)?.absoluteString
    }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        let rest = cmd.args.filter { !$0.hasPrefix("--") }.joined(separator: " ")
        let kind: FloatKind? = cmd.args.contains("--video") ? .video : cmd.args.contains("--page") ? .web : nil
        switch cmd.action.lowercased() {
        case "open": open(rest, kind: kind)
        case "video": open(rest, kind: .video)
        case "close": find(rest).forEach { close($0.id) }
        case "hide": find(rest).forEach { setHidden($0.id, true) }
        case "show": find(rest).forEach { setHidden($0.id, false); controllers[$0.id]?.bringForward() }
        case "toggle": toggleAll()
        case "subtitles": if let f = cmd.args.first { drop([URL(fileURLWithPath: f)]) }
        case "corner":
            guard let name = cmd.args.first, let index = Self.cornerKeys.firstIndex(of: name) else { return }
            let query = cmd.args.dropFirst().joined(separator: " ")
            let windows = find(query).filter { !$0.hidden }
            (query.isEmpty ? Array(windows.suffix(1)) : windows).forEach { controllers[$0.id]?.moveToCorner(index) }
        case "pin", "unpin":
            find(cmd.args.dropFirst().joined(separator: " ")).forEach { w in
                controllers[w.id]?.setPinned(cmd.action == "pin" ? cmd.args.first != "off" : false)
            }
        case "ghost":
            let on = cmd.args.first != "off"
            find(cmd.args.dropFirst().joined(separator: " ")).forEach { controllers[$0.id]?.setGhost(on) }
        case "", "folder": AppModel.shared.notch.reveal(id)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let usage = "Usage: nook float open <link> [--video|--page] | video <link|file> | subtitles <file> | list [--json] | hide|show|close [n|all] | toggle | corner top-left|top-right|bottom-left|bottom-right [n] | pin on|off [n] | ghost on|off [n]"
        let rest = cmd.args.filter { !$0.hasPrefix("--") }.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "list", "status":
            let s = store.load().value ?? FloatState()
            if cmd.json {
                let rows = s.windows.enumerated().map { i, w in
                    ["n": "\(i + 1)", "kind": w.kind.rawValue, "title": w.title, "url": w.url, "hidden": "\(w.hidden)", "pinned": "\(w.pinned)"]
                }
                let data = (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
                return .output(String(decoding: data, as: UTF8.self))
            }
            if s.windows.isEmpty { return .output("No floating windows.") }
            return .output(s.windows.enumerated().map { i, w in
                "\(i + 1). \(w.kind == .video ? "▶︎" : "◻︎") \(w.title.isEmpty ? w.url : w.title)\(w.hidden ? " (hidden)" : "")\(w.pinned ? " (on top)" : "")"
            }.joined(separator: "\n"))
        case "open", "video":
            guard !rest.isEmpty, var url = FloatURL.normalize(rest) else { return .failure(usage) }
            if url.isFileURL {
                guard FileManager.default.fileExists(atPath: url.path) else { return .failure("No such file: \(url.path)") }
                url = url.standardizedFileURL
                var args = [url.path]
                if cmd.action == "open", cmd.args.contains("--page") { args.append("--page") }
                return .forward("Floating \(url.lastPathComponent).", NookCommand(tool: id, action: "video", args: args))
            }
            return .forward("Floating \(url.host ?? url.absoluteString).")
        case "close", "hide", "show", "toggle", "": return .forward("Done.")
        case "subtitles":
            let path = (rest as NSString).expandingTildeInPath
            guard ["srt", "vtt"].contains((path as NSString).pathExtension.lowercased()), FileManager.default.fileExists(atPath: path) else {
                return .failure("Usage: nook float subtitles <file.srt|file.vtt> (for the newest video file window)")
            }
            return .forward("Subtitles loaded.", NookCommand(tool: id, action: "subtitles", args: [URL(fileURLWithPath: path).standardizedFileURL.path]))
        case "corner":
            guard let name = cmd.args.first, Self.cornerKeys.contains(name),
                  cmd.args.count == 1 || (cmd.args.count == 2 && (Int(cmd.args[1]) ?? 0) > 0) else { return .failure(usage) }
            return .forward("Requested " + name + " placement.")
        case "pin", "ghost":
            guard ["on", "off"].contains(cmd.args.first ?? "") else { return .failure(usage) }
            return .forward("Done.")
        default: return .failure(usage)
        }
    }

    var cliUsage: [String] {
        [
            "nook float open x.com [--video|--page]   float a page (a video link floats as just the video)",
            "nook float video ~/Movies/talk.mp4       float a video file or stream (subtitles: nook float subtitles)",
            "nook float subtitles ~/talk.srt          subtitles (.srt or .vtt) for the newest video file window",
            "nook float list [--json]                 floating windows, numbered",
            "nook float hide|show|close [n|all]       by number, title or link words",
            "nook float toggle                        hide them all, or bring them back",
            "nook float corner top-right [n]          move a visible window to one of the four corners",
            "nook float pin on|off [n]                keep on top, or let other windows cover it",
            "nook float ghost on|off [n]              click through a window (it stays visible)",
        ]
    }
}


// MARK: - Settings

struct FloatSettingsPage: View {
    let tool: FloatTool
    @AppStorage("float.autoVideo") private var autoVideo = true
    @AppStorage("float.edgeDrop") private var edgeDrop = true
    @AppStorage(Pref.floatShow) private var show = true
    @AppStorage(Pref.floatCorner) private var corner = "3"
    @AppStorage(Pref.floatPinNew) private var pinNew = true
    @AppStorage(Pref.floatMobile) private var mobile = true
    @AppStorage(Pref.floatRestore) private var restore = true
    @AppStorage(Pref.floatSnap) private var snap = true
    @AppStorage(Pref.floatBlockAds) private var blockAds = true
    @AppStorage(Pref.floatHoldAutoplay) private var holdAutoplay = true
    @AppStorage(Pref.floatPauseHidden) private var pauseHidden = true
    @AppStorage(Pref.floatSubSize) private var size = 18.0
    @AppStorage(Pref.floatSubBackground) private var background = 0.55
    @AppStorage(Pref.floatSubBold) private var bold = true
    @AppStorage(Pref.floatSubColor) private var color = "white"
    @State private var newTitle = ""
    @State private var newURL = ""
    @State private var cleared = false
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            Section {
                Toggle("Accept links and videos on the notch, island and Nook icon", isOn: $edgeDrop)
                Choose("New windows open", selection: $corner, menu: true, options: FloatTool.cornerNames.enumerated().map { (String($0.offset), $0.element) })
                Toggle("New windows stay on top of other windows", isOn: $pinNew)
                Toggle("Snap near corners", isOn: $snap)
                Note("While dragging a video or page, hold ⌥ to move freely or ⌘ to snap to the nearest corner. Press Esc to undo a drag.")
                Toggle("Reopen windows when Nook starts", isOn: $restore)
            }

            Section("Pages") {
                Toggle("Phone layout (narrow windows read better)", isOn: $mobile)
                Toggle("Block ads and trackers", isOn: $blockAds)
                Toggle("Play sound and video only after a click", isOn: $holdAutoplay)
                Toggle("Pause videos when a window is hidden", isOn: $pauseHidden)
                Toggle("Switch to the player when I choose a YouTube video", isOn: $autoVideo)
                Note("Every window shares one private browser, so you sign in to X once. It is separate from Safari.")
                Button(cleared ? "Website Data Cleared" : "Clear Nook Website Data…") { confirmSignOut = true }
                    .disabled(cleared)
                    .confirmationDialog("Sign out of every website in Nook?", isPresented: $confirmSignOut) {
                        Button("Sign Out and Clear Data", role: .destructive) {
                            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                                cleared = true
                            }
                        }
                    } message: {
                        Text("This removes cookies and website storage for all of Nook’s pages, including X and Pinterest. Safari stays signed in.")
                    }
            }

            Section("Subtitles") {
                ChoicePicker("Subtitles", key: Pref.floatSubSource, FloatSubSource.self, segmented: false)
                ChoicePicker("Show them", key: Pref.floatSubPlace, FloatSubPlace.self, segmented: false)
                ChoicePicker("Font", key: Pref.floatSubFont, FloatSubFont.self)
                LabeledContent("Colour") {
                    HStack(spacing: 8) {
                        ForEach(FloatSubColor.allCases) { c in
                            Button { color = c.rawValue } label: {
                                Circle().fill(c.color).frame(width: 18, height: 18)
                                    .overlay { Circle().strokeBorder(.primary.opacity(color == c.rawValue ? 0.9 : 0.15), lineWidth: 2).padding(-3) }
                            }
                            .buttonStyle(PressableStyle(scale: 0.88))
                            .help(c.label)
                            .accessibilityLabel(c.label)
                        }
                    }
                }
                LabeledContent("Size") { LineSlider(name: "Subtitle size", value: $size, range: 11...36, detents: 25).frame(width: 220) }
                LabeledContent("Box behind the words") { LineSlider(name: "Box behind the words", value: $background, range: 0...1).frame(width: 220) }
                Toggle("Bold", isOn: $bold)
                HStack {
                    Spacer()
                    SubtitleText(text: "Subtitles look like this.\nA second line, too.")
                    Spacer()
                }
                .padding(.vertical, 14)
                .background(LinearGradient(colors: [Color(white: 0.46), Color(white: 0.22)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 14, style: .continuous))
                .padding(.vertical, 8)
                Note("Nook's subtitles come from the video (YouTube's captions, a video's own tracks, or a .srt or .vtt file you choose from its menu). On the video, drag them up or down; set to Anywhere, drag them where you like on screen.")
            }

            Section("Favourites") {
                ForEach(tool.state.bookmarks, id: \.self) { b in
                    LabeledContent(b.title) {
                        HStack {
                            Text(b.url).foregroundStyle(.secondary).lineLimit(1)
                            Button { tool.removeBookmark(b) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove \(b.title)")
                        }
                    }
                }
                HStack {
                    TextField("Name", text: $newTitle).frame(width: 110)
                    TextField("Link", text: $newURL)
                    Button("Add") {
                        guard let u = FloatURL.normalize(newURL) else { return }
                        tool.addBookmark(title: newTitle, url: u.absoluteString)
                        newTitle = ""
                        newURL = ""
                    }
                    .disabled(newURL.isEmpty)
                }
            }
        }
    }
}
