import NookCore
import SwiftUI

struct BookSettingsPage: View {
    /// Up to six books; drag to reorder. A two-finger swipe on the tile moves along them.
    @ViewBuilder private func shelf(_ tool: BookTool) -> some View {
        let books = tool.shelf
        let others = tool.state.recent.filter { r in !books.contains { $0.id == r.id } }
        Section {
            if books.isEmpty {
                Note("Drop PDFs here to add them to your shelf.")
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .dropDestination(for: URL.self) { urls, _ in addPDFs(urls, to: tool) }
            } else {
                VStack(spacing: 2) {
                    ForEach(books) { book in
                        BookShelfRow(tool: tool, book: book)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in addPDFs(urls, to: tool) }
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
            Note("Swipe left or right with two fingers over the Book tile to choose a book. In the reader, use ⌥⌘← or ⌥⌘→. Drag the grip to change the shelf order, or use the row’s menu.")
        }
    }

    private func addPDFs(_ urls: [URL], to tool: BookTool) -> Bool {
        guard tool.acceptsDrop(urls) else { return false }
        tool.importDroppedPDFs(urls)
        return true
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
                            Button("Read") { tool.read(r.id) }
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

private struct BookShelfRow: View {
    private static let dragType = "app.nook.book-shelf-item"
    let tool: BookTool
    let book: BookRecord
    @State private var dropTarget = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 30)
                .contentShape(.rect)
                .onDrag { dragItem() }
                .help("Drag to reorder \(book.title)")
                .accessibilityHidden(true)
            Button { tool.read(book.id) } label: {
                Text(book.title).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Read \(book.title)")
            if book.id == tool.state.currentID {
                Text("Selected").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text("\(Int((book.progress * 100).rounded()))%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            actions
        }
        .padding(.trailing, 4)
        .background(dropTarget ? Color.accentColor.opacity(0.14) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onDrop(of: [Self.dragType], isTargeted: $dropTarget, perform: reorder)
    }

    private var actions: some View {
        let ids = tool.state.shelfIDs
        let index = ids.firstIndex(of: book.id) ?? 0
        return Menu {
            Button("Move Up") { tool.moveOnShelf(book.id, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { tool.moveOnShelf(book.id, to: index + 1) }.disabled(index + 1 >= ids.count)
            Divider()
            Button("Remove from Shelf") { tool.setShelved(book.id, false) }
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel("Shelf actions for \(book.title)")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func dragItem() -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Data(book.id.uuidString.utf8)
        provider.suggestedName = book.title
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType, visibility: .ownProcess) { completion in
            completion(payload, nil)
            return nil
        }
        return provider
    }

    private func reorder(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let target = book.id
        _ = provider.loadDataRepresentation(forTypeIdentifier: Self.dragType) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)), id != target else { return }
            DispatchQueue.main.async {
                guard let index = tool.state.shelfIDs.firstIndex(of: target) else { return }
                tool.moveOnShelf(id, to: index)
            }
        }
        return true
    }
}
