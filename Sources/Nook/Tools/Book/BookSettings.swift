import NookCore
import SwiftUI

struct BookSettingsPage: View {
    @AppStorage(Pref.bookStyle) private var style = ReaderStyle.quickLook.rawValue
    @AppStorage(Pref.bookGhost) private var ghost = true
    @AppStorage(Pref.bookGhostOpacity) private var ghostOpacity = 0.35
    @AppStorage(Pref.bookTimeLeft) private var timeLeft = true
    @AppStorage(Pref.bookAnimateShortcut) private var animateShortcut = false

    private var tool: BookTool? { AppModel.shared.tool("book") as? BookTool }

    var body: some View {
        Form {
            Section("Reader") {
                ChoicePicker("Opens as", key: Pref.bookStyle, ReaderStyle.self)
                Note(styleNote)
                ChoicePicker("Pages", key: Pref.bookPageLook, PageLook.self)
                ChoicePicker("Layout", key: Pref.bookLayout, PageLayout.self, segmented: false)
                Toggle("Show reading time left", isOn: $timeLeft)
                Note("Learned from your own pace once you've read a few pages. Skims and breaks don't count.")
            }

            Section {
                Toggle("Fade when the pointer leaves", isOn: $ghost)
                if ghost {
                    LabeledContent("Faded to") {
                        HStack {
                            Slider(value: $ghostOpacity, in: 0.15...0.8).frame(width: 160)
                            Text("\(Int(ghostOpacity * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 36)
                        }
                    }
                }
            } header: {
                Text("When locked open")
            } footer: {
                Note("Locked (⌘L or the lock button), the book stays up while you click other apps, so you can read and work side by side. Unlocked, clicking anywhere else puts it away.")
            }

            Section("Shortcut") {
                LabeledContent("Open or close the book") { ShortcutRecorder(key: Pref.shortcutBook) }
                Toggle("Animate when opened from the keyboard", isOn: $animateShortcut)
                Note("Off by default: something you summon many times a day should appear instantly. Clicking the tile, Esc and ⌘W always zoom.")
            }

            Section("Library") {
                if let tool, !tool.state.records.isEmpty {
                    ForEach(tool.state.recent) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).lineLimit(1)
                                Text("Page \(r.pageIndex + 1) of \(r.pageCount) · \(Int((r.progress * 100).rounded()))%\(r.bookmarks.isEmpty ? "" : " · \(r.bookmarks.count) bookmarks")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Read") { tool.open(url: URL(fileURLWithPath: r.path)) }
                            Button("Remove", role: .destructive) { tool.remove(r.id) }
                                .help("Forget this book and its place. The file isn't touched.")
                        }
                    }
                } else {
                    Note("No books yet. Drop a PDF on the Book tile, or use the button below.")
                }
                Button("Open PDF…") { tool?.chooseFile() }
            }
        }
    }

    private var styleNote: String {
        switch ReaderStyle(rawValue: style) ?? .quickLook {
        case .quickLook: "Zooms out of the tile like pressing Space in Finder. Drag the title to move it, any edge to resize; both are remembered."
        case .drawer: "Slides in along the right edge at full height. Good next to a document you're writing."
        case .focus: "Tall and centred, with the rest of the screen dimmed."
        }
    }
}
