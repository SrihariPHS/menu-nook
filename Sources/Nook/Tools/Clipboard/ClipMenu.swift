import AppKit
import NookCore
import SwiftUI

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
