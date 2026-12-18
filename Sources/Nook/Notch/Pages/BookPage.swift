import NookCore
import SwiftUI

/// The shelf. Click a book to read from where you stopped.
struct BookPage: View {
    let tool: BookTool
    /// The book the arrows are on.
    @State private var picked: UUID?
    private let columns = Array(repeating: GridItem(.fixed(158), spacing: 10), count: 3)

    var body: some View {
        let books = tool.shelf
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(books) { book in
                ShelfBook(tool: tool, book: book, current: book.id == tool.state.currentID, picked: book.id == picked).transition(.blurFade)
            }
            if books.count < 6 {
                ShelfTile(action: { AppModel.shared.notch.hide(); tool.chooseFile() }) { BookWords(record: nil) }
                    .accessibilityLabel("Add a PDF")
            }
        }
        .fixedSize()
        .animation(Motion.page, value: books.map(\.id))
        .pageKeys("book", move: { by in
            let ids = tool.shelf.map(\.id)
            guard !ids.isEmpty else { return }
            let now = (picked ?? tool.state.currentID).flatMap { ids.firstIndex(of: $0) } ?? 0
            picked = ids[min(max(now + (picked == nil ? 0 : by), 0), ids.count - 1)]
        }, enter: {
            guard let id = picked else { return false }
            AppModel.shared.notch.hide()
            tool.read(id)
            return true
        })
    }
}

private struct ShelfTile<Content: View>: View {
    let action: () -> Void
    var picked = false
    @ViewBuilder let content: Content
    @State private var over = false

    var body: some View {
        Button(action: action) {
            content.padding(14).frame(width: 158, height: 146).well(radius: 20, lit: over || picked)
        }
        .buttonStyle(SoftPress(scale: 0.96))
        .notchHover { over = $0 }
    }
}

private struct ShelfBook: View {
    let tool: BookTool
    let book: BookRecord
    let current: Bool
    let picked: Bool

    var body: some View {
        ShelfTile(action: {
            let from = AppModel.shared.notch.anchor
            AppModel.shared.notch.hide()
            if current { tool.openCurrent(from: from, animated: true, keyboard: false) } else { tool.read(book.id) }
        }, picked: picked) {
            BookWords(record: book, label: current ? "Reading now" : "Book")
        }
        .contextMenu {
            Button("Read") { tool.read(book.id) }
            Button("Remove from this list") { tool.setShelved(book.id, false) }
        }
        .accessibilityLabel("Read \(book.title), \(Int((book.progress * 100).rounded())) percent read")
    }
}
