import AppKit
import NookCore

/// Words in a picture, read by Windows on this PC. Nothing leaves it.
enum PictureText { static func read(_ file: URL) async -> String? { await Windows.ask("words.read", ["file": file.path]) as? String } }

/// Words and colours, straight off the screen onto the clipboard.
enum ScreenPick {
    private static var busy = false
    static func text() {
        guard !busy else { return }
        busy = true
        AppModel.shared.notch.hide()
        Task {
            defer { busy = false }
            try? await Task.sleep(for: .milliseconds(350))
            // Esc gives nothing back: nothing to say.
            guard let words = await Windows.ask("words.pick") as? String else { return }
            if !words.isEmpty { give(words) }
            say(words.isEmpty ? "No words found there" : "Words copied", words.isEmpty ? "text.viewfinder" : "checkmark")
        }
    }
    static func allow() { text() }
    static func colour() {
        AppModel.shared.notch.hide()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard let code = await Windows.ask("colour.pick") as? String, !code.isEmpty else { return }
            give(code); say(code + " copied", "eyedropper.halffull")
        }
    }
    private static func give(_ text: String) {
        if let tool = AppModel.shared.tool("clipboard") as? ClipboardTool { tool.put(text: text) } else { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    }
    private static func say(_ text: String, _ symbol: String) { AppModel.shared.notch.tell(text, symbol: symbol) }
}
