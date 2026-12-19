import AppKit
import NookCore
import SwiftUI
import Vision

/// Words in a picture, read by macOS on this Mac. Nothing leaves it.
enum PictureText {
    @concurrent static func read(_ file: URL) async -> String? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        guard let found = try? await request.perform(on: file) else { return nil }
        return found.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// Words and colours, straight off the screen onto the clipboard.
enum ScreenPick {
    private static var busy = false

    static func text() {
        let notch = AppModel.shared.notch
        guard !busy else { return }
        guard CGPreflightScreenCaptureAccess() else { return allow() }
        busy = true
        notch.hide()
        let file = FileManager.default.temporaryDirectory.appending(path: "nook-text-\(UUID().uuidString).png")
        Task {
            defer { busy = false; try? FileManager.default.removeItem(at: file) }
            // Out of the picture first.
            try? await Task.sleep(for: .milliseconds(350))
            await drag(to: file)
            // Esc leaves no file: nothing to say.
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            // macOS gets its reader ready the first time an app asks, which can take a minute. After that it's instant.
            let slow = DispatchWorkItem { say("Getting ready to read. The first time takes up to a minute", "text.viewfinder") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: slow)
            let words = await PictureText.read(file) ?? ""
            slow.cancel()
            if !words.isEmpty { give(words) }
            say(words.isEmpty ? "No words found there" : "Words copied", words.isEmpty ? "text.viewfinder" : "checkmark")
        }
    }

    /// macOS asks in a window of its own, once. After that only System Settings can change it, so go there. The notch
    /// gets out of the way of both first, and macOS lets Nook look only once Nook has been opened again.
    private static func allow() {
        let notch = AppModel.shared.notch
        notch.hide()
        Alerts.clear("screen")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let asked = UserDefaults.standard.bool(forKey: Pref.screenAsked)
            UserDefaults.standard.set(true, forKey: Pref.screenAsked)
            if CGRequestScreenCaptureAccess() { return text() }
            if asked { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
            waitForAccess()
        }
    }
    /// Offers to open Nook again when you come back from System Settings.
    private static var waiting: NSObjectProtocol?
    private static func waitForAccess() {
        let space = NSWorkspace.shared.notificationCenter
        waiting.map(space.removeObserver)
        waiting = space.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { note in
            guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" else { return }
            MainActor.assumeIsolated {
                waiting.map(space.removeObserver)
                waiting = nil
                guard !CGPreflightScreenCaptureAccess() else { return AppModel.shared.notch.tell("Ready. Click the button again to copy words", symbol: "text.viewfinder") }
                Alerts.card(.init(symbol: "text.viewfinder", tint: .white, title: "Turned Nook on?", subtitle: "macOS needs Nook to open again before it can read the screen",
                                  actions: [.init(id: "later", title: "Not now"), .init(id: "again", title: "Open again", prominent: true)], tag: "screen")) { if $0 == "again" { AppModel.shared.updater.restart() } }
            }
        }
    }

    /// macOS’s own crosshair.
    @concurrent private static func drag(to file: URL) async {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-o", file.path]
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }

    /// macOS’s own magnifier. It needs no permission.
    static func colour() {
        AppModel.shared.notch.hide()
        NSColorSampler().show { colour in
            MainActor.assumeIsolated {
                guard let c = colour?.usingColorSpace(.sRGB) else { return }
                let code = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                give(code)
                say(code + " copied", "eyedropper.halffull")
            }
        }
    }

    private static func give(_ text: String) {
        if let tool = AppModel.shared.tool("clipboard") as? ClipboardTool { tool.put(text: text) }
        else { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    }
    private static func say(_ text: String, _ symbol: String) { AppModel.shared.notch.tell(text, symbol: symbol) }
}

/// What a right-click on something you copied offers, wherever it is shown.
struct ClipMenu: View {
    let clip: Clip
    let tool: ClipboardTool
    private var notch: NotchController { AppModel.shared.notch }

    var body: some View {
        let words = clip.text ?? clip.words.flatMap { $0.isEmpty ? nil : $0 }
        Button("Copy") { tool.copy(clip); said("Copied") }
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier, let name = app.localizedName {
            Button("Paste into \(name)") { tool.paste(clip) }
        }
        if clip.image != nil, let words { Button("Copy the words in it") { tool.put(text: words); said("Words copied") } }
        if let text = clip.text {
            Menu("Copy as") { ForEach(TextStyle.allCases, id: \.self) { style in Button(style.label) { tool.put(text: style.apply(text)); said("Copied") } } }
        }
        Divider()
        if clip.isLink, let text = clip.text {
            Button("Open in Nook") { if (AppModel.shared.tool("float") as? FloatTool)?.open(text, from: notch.anchor) == true { notch.hide() } }
            Button("Open in \(AppArt.browserName)") { if let url = FloatURL.pastedLink(text) { notch.hide(); NSWorkspace.shared.open(url) } }
        }
        if let files = clip.files, files.count == 1 { Button("Show in Finder") { notch.hide(); NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: files[0])]) } }
        if clip.files != nil || clip.image != nil {
            Button("Quick Look") { if let file = urls.first { QuickLook.toggle(file) } }
            Button("Keep in the tray") { notch.receiveFiles(urls, on: nil) }
        }
        SendMenu(text: clip.text ?? "", files: clip.text == nil ? urls : [])
        if let text = clip.text { Button("Add to Plan as a note") { if (AppModel.shared.tool("plan") as? PlanTool)?.add(text, kind: .note, parse: false) != nil { said("Note saved") } } }
        Button("Remind me about this…") { Remind.about(Remind.clip(clip)) }
        Divider()
        Button(clip.pinned ? "Unpin" : "Pin") { tool.togglePin(clip.id) }
        Button("Delete", role: .destructive) { tool.delete(clip.id) }
    }
    private var urls: [URL] { clip.files?.map { URL(fileURLWithPath: $0) } ?? clip.image.map { [ClipboardTool.imageFolder.appendingPathComponent($0)] } ?? [] }
    private func said(_ text: String) { if notch.isOpen { notch.confirm(text) } }
}

/// Your people, to write to with this already in the message.
struct SendMenu: View {
    var text = "", files: [URL] = []
    var body: some View {
        let people = Chats.shared.favourites
        if !people.isEmpty, !text.isEmpty || !files.isEmpty {
            Menu("Send to") { ForEach(people) { p in Button("\(p.name), \(Chats.place(p))") { Chats.shared.write(to: p.id, text, files: files) } } }
        }
    }
}
