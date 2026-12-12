import NookCore
import SwiftUI

struct BookSettingsPage: View {
    /// Up to six books; drag to reorder. A two-finger swipe on the tile moves along them.
    @ViewBuilder private func shelf(_ tool: BookTool) -> some View {
        let books = tool.shelf
        let others = tool.state.recent.filter { r in !books.contains { $0.id == r.id } }
        Section {
            if books.isEmpty {
                Note("Drop PDFs on the Book tile, or open them from its menu, and they go on the shelf.")
            } else {
                List {
                    ForEach(books) { r in
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                            Text(r.title).lineLimit(1)
                            if r.id == tool.state.currentID { Text("Reading").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text("\(Int((r.progress * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                            Button { tool.setShelved(r.id, false) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("Take off the shelf (it stays in your library)")
                        }
                    }
                    .onMove { from, to in
                        guard let i = from.first else { return }
                        tool.moveOnShelf(books[i].id, to: to > i ? to - 1 : to)
                    }
                }
                .frame(height: CGFloat(books.count) * 30 + 10)
            }
            if !others.isEmpty {
                Menu("Put a book on the shelf") {
                    ForEach(others) { r in Button(r.title) { tool.setShelved(r.id, true) } }
                }
                .disabled(books.count >= BookState.shelfSize)
            }
            Toggle("The Book tile shows the book's title", isOn: $tileTitle)
        } header: {
            Text("Shelf")
        } footer: {
            Note("Swipe two fingers left or right across the Book tile to switch between these books (\(BookState.shelfSize) at most). Drag to put them in your order. A new book takes the place of the one you've gone longest without opening.")
        }
    }


    @AppStorage(Pref.bookStyle) private var style = ReaderStyle.quickLook.rawValue
    @AppStorage(Pref.bookGhost) private var ghost = true
    @AppStorage(Pref.bookGhostOpacity) private var ghostOpacity = 0.35
    @AppStorage(Pref.bookTimeLeft) private var timeLeft = true
    @AppStorage(Pref.bookAnimateShortcut) private var animateShortcut = true
    @AppStorage(Pref.bookTileTitle) private var tileTitle = true

    private var tool: BookTool? { AppModel.shared.tool("book") as? BookTool }

    var body: some View {
        Form {
            if let tool {
                Section("Quick read") {
                    HStack(spacing: 12) {
                        Image(systemName: tool.readerOpen ? "book.fill" : "book.closed.fill")
                            .font(.title2).foregroundStyle(.indigo)
                            .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                            .frame(width: 40, height: 46).background(.indigo.opacity(0.13), in: .rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tool.state.current?.title ?? "Choose your first PDF").font(.headline).lineLimit(1)
                            if let r = tool.state.current {
                                Text("Page \(r.pageIndex + 1) of \(r.pageCount)").font(.caption).foregroundStyle(.secondary)
                            } else { Note("Nook remembers your place automatically.") }
                        }
                        Spacer(minLength: 4)
                        if tool.state.current != nil {
                            Button(tool.readerOpen ? "Close" : "Try shortcut") { tool.toggleFromKeyboard() }
                                .buttonStyle(.borderedProminent)
                        }
                        Button(tool.state.current == nil ? "Choose PDF…" : "Open PDF…") { tool.chooseFile() }
                    }.animation(Motion.layout, value: tool.readerOpen)
                    LabeledContent("Open or close Book") { ShortcutRecorder(key: Pref.shortcutBook) }
                    Toggle("Animate the keyboard shortcut", isOn: $animateShortcut)
                    Note("Press the same shortcut again to put the book away. Use ⌘L to keep it open while switching apps.")
                }
                shelf(tool)
            }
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
