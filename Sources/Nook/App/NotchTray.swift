import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

struct NotchTrayHeader: View {
    let tray: NotchController.Tray

    var body: some View {
        let n = tray.items.files.count
        NotchHeading(icon: n > 0 ? "tray.full.fill" : "tray", tint: .cyan,
                     title: n == 0 ? "File tray" : n == 1 ? "1 file" : "\(n) files",
                     detail: n == 0 ? "Files stay here until you quit" : "Drag out to use • Originals stay put")
        if n > 0 {
            Button {
                tray.items.clear()
            } label: {
                Image(systemName: "xmark.circle").frame(width: 30, height: 30)
                    .background(.white.opacity(0.09), in: .circle)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Clear tray")
            .help("Clear all tray references. Original files stay in place.")
        }
    }
}

struct NotchTray: View {
    let tray: NotchController.Tray
    let dropEnabled: Bool
    @AppStorage(Pref.floatShow) private var showFloat = true
    @State private var fileMessage: (text: String, failed: Bool)?
    @State private var fileAction: Task<Void, Never>?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 6) {
                if geometry.size.height >= 140 && !tray.items.files.isEmpty {
                    fileShelf
                }
                selectionBar.frame(maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle())
        .onChange(of: tray.items.selected) { resetFileAction() }
        .onChange(of: fileMessage?.text) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onDisappear { resetFileAction() }
    }

    private var fileShelf: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(tray.items.files, id: \.self) { file in
                        let selected = file == tray.items.selected
                        Button { tray.items.select(file) } label: {
                            VStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
                                    .resizable().scaledToFit().frame(width: 34, height: 34)
                                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .padding(.horizontal, 8).frame(width: 112, height: 78)
                            .background(selected ? Color.cyan.opacity(0.14) : Color.white.opacity(0.06), in: .rect(cornerRadius: 14))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(.cyan.opacity(selected ? 0.55 : 0), lineWidth: 1)
                            }
                            .contentShape(.rect)
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(file.path).id(file)
                        .onDrag { NSItemProvider(object: file as NSURL) }
                    }
                }
            }
            .frame(height: 88)
            .onChange(of: tray.items.selected, initial: true) { _, url in
                if let url { reader.scrollTo(url) }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 6) {
            if let file = tray.items.selected {
                fileRow(file)
                if tray.items.canUndoRemoval {
                    action("arrow.uturn.backward", "Undo tray removal") { tray.items.undoRemoval() }
                        .foregroundStyle(.cyan)
                        .keyboardShortcut("z", modifiers: .command)
                }
            } else {
                emptyTray
            }
        }
    }

    private func fileRow(_ file: URL) -> some View {
        let files = tray.items.files
        return Group {
            if files.count > 1 {
                arrow("chevron.left", "Previous file", -1)
                    .keyboardShortcut(.leftArrow, modifiers: [])
            }
            HStack(spacing: 7) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
                    .resizable().scaledToFit().frame(width: 29, height: 32)
                    .accessibilityHidden(true)
                    .onDrag { NSItemProvider(object: file as NSURL) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.lastPathComponent)
                        .font(.system(size: 12.5, weight: .semibold))
                        .truncationMode(.middle).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .onDrag { NSItemProvider(object: file as NSURL) }
                        .help(file.path + "\nDrag to another app to use this file.")
                    HStack(spacing: 6) {
                        if files.count > 1 { filePicker(file, files: files) }
                        if let fileMessage {
                            Text(fileMessage.text)
                                .foregroundStyle(fileMessage.failed ? .orange : .cyan)
                                .help(fileMessage.text)
                        } else if files.count == 1 {
                            Text("Drag to another app").foregroundStyle(.white.opacity(0.68))
                        }
                    }
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                }
            }
            .frame(height: 44)
            .layoutPriority(1)
            if files.count > 1 {
                arrow("chevron.right", "Next file", 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            action("arrow.up.right", "Open file") { open(file) }
                .keyboardShortcut(.return, modifiers: [])
            action("document.on.document", "Copy file") { copy(file) }
                .keyboardShortcut("c", modifiers: .command)
            fileMenu(file)
            action("minus.circle", "Remove from tray") {
                // Holding Delete should not remove each new selection in turn.
                if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
                tray.items.remove(file)
            }
            .keyboardShortcut(.delete, modifiers: [])
        }
    }

    private func filePicker(_ file: URL, files: [URL]) -> some View {
        let index = files.firstIndex(of: file).map { $0 + 1 } ?? 1
        let position = "\(index) of \(files.count)"
        let names = Dictionary(grouping: files, by: \.lastPathComponent)
        return Menu {
            ForEach(files, id: \.self) { candidate in
                let name = candidate.lastPathComponent
                let label = (names[name]?.count ?? 0) > 1
                    ? "\(name) — \(candidate.deletingLastPathComponent().path)" : name
                Button {
                    tray.items.select(candidate)
                } label: {
                    if candidate == file { Label(label, systemImage: "checkmark") }
                    else { Text(label) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(position)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.cyan)
            .lineLimit(1)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).menuOrder(.fixed)
        .fixedSize()
        .accessibilityLabel("Choose a parked file")
        .accessibilityValue(position)
        .help("Choose any parked file")
    }

    private func fileMenu(_ file: URL) -> some View {
        Menu {
            Button("Show in Finder", systemImage: "magnifyingglass") {
                withFile(file) {
                    AppModel.shared.notch.hide()
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            }
            if showFloat {
                Button("Float File", systemImage: "pip.enter") {
                    withFile(file, requiresRegularFile: true) {
                        (AppModel.shared.tool("float") as? FloatTool)?.floatFile(file)
                    }
                }
            }
            Button("Share via AirDrop", systemImage: "square.and.arrow.up") {
                withFile(file) {
                    guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: [file]) else {
                        fileMessage = ("AirDrop unavailable", true)
                        return
                    }
                    AppModel.shared.notch.hide()
                    service.perform(withItems: [file])
                }
            }
            Divider()
            Button("Clear Tray", systemImage: "xmark.circle") { tray.items.clear() }
        } label: {
            icon("ellipsis.circle")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel("More file actions").help("More file actions")
    }

    private var emptyTray: some View {
        HStack(spacing: 9) {
            if tray.items.canUndoRemoval {
                Button {
                    tray.items.undoRemoval()
                } label: {
                    Label("Undo removal", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(.cyan.opacity(0.13), in: .capsule)
                        .foregroundStyle(.cyan)
                }
                .help("Restore removed tray references")
                .keyboardShortcut("z", modifiers: .command)
            }
            if dropEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc").font(.system(size: 19)).foregroundStyle(.cyan)
                    Text("Drop files here").font(.system(size: 12.5, weight: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.cyan.opacity(0.4), style: .init(lineWidth: 1, dash: [4, 4])) }
                .padding(.horizontal, 5).padding(.vertical, 3)
            } else {
                Button("Enable file drops in Settings") { AppModel.shared.notch.hide(); AppModel.shared.settings.show("notch") }
            }
        }
    }

    private func open(_ file: URL) {
        withFile(file) {
            if NSWorkspace.shared.open(file) { AppModel.shared.notch.hide() }
            else { fileMessage = ("Couldn’t open file", true) }
        }
    }

    private func copy(_ file: URL) {
        withFile(file) {
            let board = NSPasteboard.general
            board.clearContents()
            fileMessage = board.writeObjects([file as NSURL]) ? ("File copied", false) : ("Couldn’t copy file", true)
        }
    }

    private func resetFileAction() {
        fileAction?.cancel()
        fileAction = nil
        fileMessage = nil
    }

    private func withFile(_ url: URL, requiresRegularFile: Bool = false, perform: @escaping () -> Void) {
        resetFileAction()
        fileAction = Task {
            let access = await FloatFileAccess.check(url, requiresRegularFile: requiresRegularFile)
            guard !Task.isCancelled else { return }
            fileAction = nil
            let state = AppModel.shared.notch.state
            guard state.open, state.page == .tray, state.entry == nil, tray.items.selected == url else { return }
            if let message = access.message { fileMessage = (message, true) }
            else { perform() }
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ step: Int) -> some View {
        Button { tray.items.moveSelection(by: step) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 38).contentShape(.rect)
        }
        .accessibilityLabel(label).help(label)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium))
            .frame(width: 30, height: 34).contentShape(.rect)
    }

    private func action(_ symbol: String, _ name: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { icon(symbol) }
            .accessibilityLabel(name).help(name)
    }
}
