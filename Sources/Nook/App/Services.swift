#if !PORT
import AppKit
import NookCore

/// Right-click in any app, then Services: Nook gets the words, link or files you chose, and only when
/// you choose it. macOS finds these in Info.plist (`NSServices`); System Settings → Keyboard →
/// Keyboard Shortcuts → Services can turn each one off or give it a key.
final class Services: NSObject {
    static let shared = Services()

    private struct Chosen { var text = "", files: [URL] = []; var isEmpty: Bool { text.isEmpty && files.isEmpty } }
    private func chosen(_ board: NSPasteboard) -> Chosen {
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty { return Chosen(files: files) }
        let text = board.string(forType: .string) ?? board.string(forType: .URL) ?? ""
        return Chosen(text: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @objc func remind(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let it = chosen(board)
        if let file = it.files.first { return Remind.about(Remind.file(file)) }
        guard !it.text.isEmpty else { return }
        var about = Remind.inFront()
        about.title = String(it.text.replacingOccurrences(of: "\n", with: " ").prefix(120))
        if let link = FloatURL.pastedLink(it.text) { about.url = link.absoluteString }
        Remind.about(about)
    }
    @objc func plan(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let it = chosen(board), long = it.text.count > 140 || it.text.contains("\n")
        guard !it.text.isEmpty, (AppModel.shared.tool("plan") as? PlanTool)?.add(it.text, kind: long ? .note : .todo, parse: !long) != nil else { return }
        AppModel.shared.notch.tell(long ? "Note saved" : "Added to Plan", symbol: long ? "note.text" : "checklist")
    }
    @objc func send(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let it = chosen(board)
        if !it.isEmpty { Chats.shared.hold(it.text, it.files) }
    }
    @objc func tray(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = chosen(board).files
        if !files.isEmpty { AppModel.shared.notch.receiveFiles(files, on: nil) }
    }
}
#endif
