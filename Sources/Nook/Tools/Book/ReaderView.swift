import AppKit
import NookCore
import PDFKit
import SwiftUI

/// The reader's contents: the PDF edge to edge, with glass controls that appear on hover.
struct ReaderView: View {
    let model: ReaderModel
    let controller: ReaderController
    @AppStorage(Pref.bookTimeLeft) private var showTimeLeft = true
    @AppStorage(Pref.bookPageLook) private var look = PageLook.original.rawValue
    @AppStorage(Pref.bookLayout) private var layout = PageLayout.continuous.rawValue
    @State private var pageText = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    enum Field { case find, page, password }

    var body: some View {
        ZStack {
            PDFHost(view: controller.pdfView)
                .clipShape(.rect(cornerRadius: ReaderController.radius, style: .continuous))
            if model.needsPassword { passwordCard }
        }
        .overlay(alignment: .top) { chrome(topBar) }
        .overlay(alignment: .bottom) { chrome(pagePill) }
        .overlay {
            if model.kept {
                Label("Kept as wisdom", systemImage: "quote.opening")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .nookSurface(radius: ReaderController.radius)
        .animation(.easeOut(duration: 0.15), value: model.showChrome)
        .animation(Motion.layout, value: model.finding)
        .animation(Motion.layout, value: model.goingTo)
        .onChange(of: model.finding) { if model.finding { focus = .find } }
        .onChange(of: model.goingTo) {
            if model.goingTo {
                pageText = "\(model.page + 1)"
                focus = .page
            }
        }
        .onChange(of: model.documentRevision, initial: true) {
            password = ""
            if model.needsPassword { focus = .password }
        }
    }

    private func chrome(_ content: some View) -> some View {
        content
            .padding(8)
            .opacity(model.showChrome ? 1 : 0)
            .allowsHitTesting(model.showChrome)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 2) {
            icon("xmark", "Close (Esc)") { controller.close(animated: true) }
            if model.finding {
                findField
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "circle.grid.2x2.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(model.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .overlay { ReaderWindowGrip().frame(maxWidth: .infinity, maxHeight: .infinity) }
                .help("Drag to move the reader")
                icon("magnifyingglass", "Find (⌘F)") { model.finding = true }
            }
            icon(model.bookmarked ? "bookmark.fill" : "bookmark", model.bookmarked ? "Remove bookmark (⌘D)" : "Bookmark this page (⌘D)") {
                controller.toggleBookmark()
            }
            .symbolEffect(.bounce, value: model.bookmarked)
            bookmarksMenu
            lookMenu
            icon(model.expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                 model.expanded ? "Shrink (⌃⌘F)" : "Expand (⌃⌘F)") { controller.toggleExpanded() }
            icon(model.locked ? "lock.fill" : "lock.open", model.locked ? "Unlock: close on outside click (⌘L)"
                                                                         : "Lock open while you work (⌘L)") {
                controller.setLocked(!model.locked)
            }
            .contentTransition(.symbolEffect(.replace))
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
    }

    private var findField: some View {
        HStack(spacing: 4) {
            TextField("Find in book", text: Bindable(model).findText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focus, equals: .find)
                .onSubmit { controller.find(backwards: NSEvent.modifierFlags.contains(.shift)) }
                .onChange(of: model.findText) { model.findMiss = false }
            if model.findMiss {
                Text("Not found").font(.caption).foregroundStyle(.secondary).transition(.opacity)
            }
            icon("chevron.up", "Previous (⇧⌘G)") { controller.find(backwards: true) }
            icon("chevron.down", "Next (⌘G)") { controller.find() }
        }
        .padding(.leading, 6)
        .frame(maxWidth: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .leading)))
    }

    private var bookmarksMenu: some View {
        Menu {
            if model.bookmarks.isEmpty {
                Text("No bookmarks yet. Press ⌘D on a page.")
            }
            Divider()
            Button("Keep selected text as wisdom  ⌘K") { controller.keepSelection() }
            ForEach(model.bookmarks, id: \.self) { p in
                Button("Page \(p + 1)") { controller.go(toPage: p) }
            }
        } label: {
            Image(systemName: "list.bullet").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Bookmarks")
    }

    private var lookMenu: some View {
        Menu {
            Picker("Page", selection: $look) {
                ForEach(PageLook.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
            Picker("Layout", selection: $layout) {
                ForEach(PageLayout.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Fit to window  ⌘0") { controller.zoom(0) }
            Button("Zoom in  ⌘+") { controller.zoom(1) }
            Button("Zoom out  ⌘−") { controller.zoom(-1) }
            Text("Pinch or ⌘-scroll to zoom")
        } label: {
            Image(systemName: "textformat.size").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Page look and layout")
    }

    // MARK: Page pill

    private var pagePill: some View {
        HStack(spacing: 6) {
            if model.goingTo {
                Text("Page").foregroundStyle(.secondary)
                TextField("", text: $pageText)
                    .textFieldStyle(.plain)
                    .frame(width: 44)
                    .multilineTextAlignment(.center)
                    .focused($focus, equals: .page)
                    .onSubmit { if let n = Int(pageText) { controller.go(toPage: n - 1) } }
                Text("of \(model.pageCount)").foregroundStyle(.secondary)
            } else {
                icon("chevron.left", "Previous page (⌥←)") { controller.turnPage(-1) }
                    .disabled(model.page == 0 || model.needsPassword)
                Button {
                    model.goingTo = true
                } label: {
                    Text("\(model.page + 1) of \(model.pageCount)")
                        .contentTransition(.numericText())
                        .animation(Motion.tick, value: model.page)
                }
                .buttonStyle(PressableStyle())
                .help("Go to page (⌥⌘G)")
                if model.pageCount > 0 {
                    Text("·").foregroundStyle(.tertiary)
                    Text("\(Int((Double(model.page + 1) / Double(model.pageCount) * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                }
                if showTimeLeft, let left = model.timeLeft, left > 0 {
                    Text("·").foregroundStyle(.tertiary)
                    Text("~\(Fmt.minutes(left)) left").foregroundStyle(.secondary)
                }
                icon("chevron.right", "Next page (⌥→)") { controller.turnPage(1) }
                    .disabled(model.page + 1 >= model.pageCount || model.needsPassword)
            }
        }
        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .glassEffect(.regular, in: .capsule)
    }

    // MARK: Password

    private var passwordCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.doc").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("This PDF is protected").font(.headline)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .focused($focus, equals: .password)
                .onSubmit(unlock)
                .modifier(Shake(amount: model.passwordFailed ? 1 : 0))
                .animation(.linear(duration: 0.32), value: model.passwordFailed)
            Button("Unlock", action: unlock).buttonStyle(.glassProminent)
        }
        .padding(24)
        .nookSurface(radius: 20)
    }

    private func unlock() {
        model.passwordFailed = false
        controller.unlock(password)
        password = ""
    }

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(PressableStyle(scale: 0.88))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Keeps the title's click in AppKit so a nonactivating reader can drag from the first click.
private struct ReaderWindowGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ nsView: GripView, context: Context) {}

    final class GripView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

private struct PDFHost: NSViewRepresentable {
    let view: PDFView
    func makeNSView(context: Context) -> PDFView { view }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}
