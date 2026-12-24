import AppKit
import NookCore
#if !PORT
import QuickLookThumbnailing
import QuickLookUI
#endif
import SwiftUI
import UniformTypeIdentifiers

/// Pictures, pages and films show themselves. Anything without a preview is a plain tile with its
/// kind, rather than an old system icon.
struct FileThumb: View {
    let file: URL
    let side: CGFloat
    @State private var image: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.2, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill().frame(width: side, height: side).clipShape(shape)
            } else {
                // Opaque, so a fan of them stays readable.
                shape.fill(Color(white: 0.25))
                    .overlay {
                        VStack(spacing: side * 0.05) {
                            Glyph(Self.symbol(file)).font(.system(size: side * 0.36, weight: .medium))
                            if side > 50, !file.pathExtension.isEmpty {
                                Text(file.pathExtension.uppercased()).font(.system(size: side * 0.13, weight: .semibold)).opacity(0.7).lineLimit(1)
                            }
                        }
                        .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: side, height: side)
        .transition(.opacity)
        .task(id: file) {
            #if PORT
            image = await FilePicture.made(file, side: side * 1.4)
            #else
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: side * 1.4, height: side * 1.4), scale: 2, representationTypes: .thumbnail)
            if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { image = made.nsImage }
            #endif
        }
    }

    private static func symbol(_ file: URL) -> String {
        let type = UTType(filenameExtension: file.pathExtension) ?? (file.hasDirectoryPath ? .folder : .data)
        let kinds: [(UTType, String)] = [(.applicationBundle, "app.fill"), (.folder, "folder.fill"), (.image, "photo.fill"), (.movie, "film.fill"), (.audio, "waveform"),
                                         (.archive, "archivebox.fill"), (.diskImage, "externaldrive.fill"), (.spreadsheet, "tablecells.fill"), (.presentation, "rectangle.on.rectangle.fill"),
                                         (.sourceCode, "chevron.left.forwardslash.chevron.right"), (.font, "textformat")]
        return kinds.first { type.conforms(to: $0.0) }?.1 ?? "doc.text.fill"
    }
}

struct TrayPage: View {
    let tray: NotchController.Tray
    @State private var problem: String?
    @State private var host = SyncHost.shared
    @AppStorage(Pref.sharedTray) private var sharedFolder = ""
    @AppStorage(Pref.trayShare) private var shared = false

    var body: some View {
        let files = tray.items.files, coming = host.coming
        VStack(spacing: 12) {
            if files.isEmpty, coming.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 30, weight: .medium))
                    Text("Drag files here to keep them handy").font(.system(size: 15, weight: .semibold))
                    Text(host.sharing ? "They appear on your other devices too, and theirs appear here." : "They stay until you remove them. The originals don’t move.").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
                .frame(maxWidth: .infinity).frame(height: 132)
                .well(radius: 22)
                .transition(.blurFade)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(coming) { ComingTile(file: $0).transition(.blurFade) }
                            ForEach(files, id: \.self) { file in
                                TrayTile(file: file, selected: file == tray.items.selected, tray: tray).id(file)
                                    .transition(.blurFade)
                            }
                        }
                        .padding(8)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: tray.items.selected, initial: true) { _, file in if let file { withAnimation(Motion.page) { reader.scrollTo(file) } } }
                }
                .frame(height: 138)
                .well(radius: 22)
            }
            HStack(spacing: 7) {
                HoodButton(title: "Add", symbol: "plus", label: true, action: add)
                HoodButton(title: shared ? "Sharing" : "Share with your devices", symbol: "arrow.trianglehead.2.clockwise", filled: tray.asksToShare, label: !tray.items.canUndoRemoval || shared) {
                    withAnimation(Motion.page) { tray.asksToShare.toggle() }
                }
                .contextMenu {
                    Button("Use a folder instead…", action: chooseFolder)
                    if !sharedFolder.isEmpty { Button("Stop using “\(URL(fileURLWithPath: sharedFolder).lastPathComponent)”") { sharedFolder = "" } }
                }
                if !sharedFolder.isEmpty { HoodButton(title: "Open shared folder", symbol: "folder.badge.person.crop") { openFolder() } }
                if tray.items.canUndoRemoval {
                    HoodButton(title: "Undo", symbol: "arrow.uturn.backward", label: true) { withAnimation(Motion.layout) { tray.items.undoRemoval() } }
                }
                Spacer()
                if let problem { Text(problem).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.orange).lineLimit(1) }
                else if tray.saveFailed { Text("Couldn’t save the tray").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.orange) }
                if let file = tray.items.selected {
                    HoodButton(title: "Quick Look (Space)", symbol: "eye.fill") { check(file) { QuickLook.toggle(file) } }
                    HoodButton(title: "Copy", symbol: "document.on.document") {
                        check(file) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([file as NSURL])
                            AppModel.shared.notch.confirm("Copied")
                        }
                    }
                    HoodButton(title: "Show in Finder", symbol: "folder.fill") {
                        check(file) { AppModel.shared.notch.hide(); NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    }
                    if files.count > 1 {
                        HoodButton(title: "Empty the tray", symbol: "xmark.bin.fill") { withAnimation(Motion.layout) { tray.items.clear() } }
                    }
                    HoodButton(title: files.count == 1 ? "AirDrop" : "AirDrop all", symbol: "dot.radiowaves.left.and.right", filled: true, label: true) {
                        AppModel.shared.notch.hide()
                        AirDrop.send(files)
                    }
                }
            }
            if tray.asksToShare { TraySharing().transition(.blurFade) }
        }
        .frame(width: 600)
        .animation(Motion.page, value: files)
        .animation(Motion.page, value: coming)
        // Resting, it is woken by looking, like the clipboard.
        .onAppear { if shared { host.resume() } }
        .onChange(of: tray.items.selected) { problem = nil }
        .pageKeys("tray", move: { by in withAnimation(Motion.hover) { tray.items.moveSelection(by: by) } }, enter: {
            guard let file = tray.items.selected else { return false }
            check(file) { QuickLook.toggle(file) }
            return true
        })
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a network or synced folder. Only files you explicitly copy there are shared."
        panel.prompt = "Use Folder"
        NSApp.activate()
        panel.begin { if $0 == .OK, let url = panel.url { sharedFolder = url.path } }
    }

    private func openFolder() {
        let url = URL(fileURLWithPath: sharedFolder, isDirectory: true)
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), configuration: .init()) { _, error in
            if error != nil { Task { @MainActor in problem = "Shared folder unavailable" } }
        }
    }

    private func add() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = true
        picker.prompt = "Keep in Tray"
        NSApp.activate()
        picker.begin { if $0 == .OK { AppModel.shared.notch.receiveFiles(picker.urls, on: picker.screen) } }
    }

    private func check(_ file: URL, then action: @escaping () -> Void) {
        Task {
            let access = await FloatFileAccess.check(file, requiresRegularFile: false)
            if let message = access.message { problem = message } else { action() }
        }
    }
}

/// Sharing the tray: one switch, then the devices it goes to and how to add one.
private struct TraySharing: View {
    @State private var host = SyncHost.shared
    @AppStorage(Pref.trayShare) private var shared = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Same tray on all your devices").font(.system(size: 14, weight: .semibold))
                    Text(words).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle(isOn: Binding(get: { shared }, set: { on in withAnimation(Motion.page) { host.shareTray(on) } })) { EmptyView() }.toggleStyle(HoodSwitch()).accessibilityLabel("Share the tray")
            }
            if shared {
                switch host.stage {
                case .on: SyncDevices().transition(.blurFade)
                case .starting: ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 40)
                case .busy: HoodButton(title: "Use it here instead", symbol: "arrow.trianglehead.2.clockwise", filled: true, label: true) { host.start(takeOver: true) }
                case .off: HoodButton(title: "Start again", symbol: "arrow.clockwise", filled: true, label: true) { host.turn(true) }
                case .missing, .old: EmptyView()
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).well(radius: 22)
    }
    private var words: String {
        guard shared else { return "Put a file in here and it is on your phone and other computers as well. Encrypted, and straight between them." }
        return switch host.stage {
        case .busy: "ClipSync is already running by itself on this Mac. Only one can look after your devices at a time."
        case .off: host.problem ?? "Sharing is resting."
        case .missing, .old: "ClipSync isn’t in this copy of Nook, or is from before it could do this. Update it in Settings, ClipSync."
        case .starting: "Starting…"
        case .on: host.devices.isEmpty ? "Files go to every device you add here." : "Taking a file out takes it out everywhere. The original stays where it was."
        }
    }
}

/// A file on its way from another device.
private struct ComingTile: View {
    let file: ShelfFile
    var body: some View {
        VStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.1)).frame(width: 68, height: 68)
                .overlay {
                    if file.problem.isEmpty {
                        Circle().stroke(.white.opacity(0.2), lineWidth: 3).overlay { Circle().trim(from: 0, to: file.part).stroke(.white, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
                            .frame(width: 28, height: 28).animation(Motion.tick, value: file.part)
                    } else { Glyph("exclamationmark.triangle.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(.orange) }
                }
            Text(file.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(width: 92)
            Text(file.problem.isEmpty ? "From \(file.from)" : file.problem).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.74)).lineLimit(1).frame(width: 92)
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .help(file.problem.isEmpty ? "On its way from \(file.from)" : file.problem)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(file.name), \(file.problem.isEmpty ? "on its way from \(file.from), \(Int(file.part * 100)) percent" : file.problem)")
    }
}

private struct TrayTile: View {
    let file: URL
    let selected: Bool
    let tray: NotchController.Tray
    @State private var over = false
    @State private var host = SyncHost.shared

    /// Where it came from, or why it isn't going anywhere. Nothing for the usual case.
    private var note: String? { host.sender(file).map { "From \($0)" } ?? host.alone(file).map { _ in "Only on this Mac" } }

    var body: some View {
        VStack(spacing: note == nil ? 7 : 4) {
            FileThumb(file: file, side: 68)
            Text(file.lastPathComponent).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(width: 92)
            if let note { Text(note).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.74)).lineLimit(1).frame(width: 92) }
        }
        .padding(.vertical, note == nil ? 10 : 6).padding(.horizontal, 6)
        .background(.white.opacity(selected ? 0.15 : over ? 0.08 : 0), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if over {
                Press { withAnimation(Motion.layout) { tray.items.remove(file) } } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 20, height: 20).background(.black.opacity(0.75), in: .circle)
                }
                .buttonStyle(SoftPress(scale: 0.8)).padding(4).accessibilityLabel("Remove from tray").transition(.blurFade)
            }
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) { if NSWorkspace.shared.open(file) { AppModel.shared.notch.hide() } }
        .simultaneousGesture(TapGesture().onEnded { withAnimation(Motion.hover) { tray.items.select(file) } })
        .onDrag { NSItemProvider(object: file as NSURL) }
        .contextMenu {
            Button("Open") { if NSWorkspace.shared.open(file) { AppModel.shared.notch.hide() } }
            Button("Float") { (AppModel.shared.tool("float") as? FloatTool)?.floatFile(file) }
            Button("Quick Look") { QuickLook.toggle(file) }
            Button("Show in Finder") { AppModel.shared.notch.hide(); NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Divider()
            let folder = Pref.string(Pref.sharedTray)
            if !folder.isEmpty {
                Button("Copy to shared folder") {
                    Task {
                        let ok = await Task.detached {
                            do {
                                try SharedTray.copy(file, into: URL(fileURLWithPath: folder, isDirectory: true))
                                return true
                            } catch { return false }
                        }.value
                        AppModel.shared.notch.confirm(ok ? "Copied to shared folder" : "Check the folder or file name")
                    }
                }
            }
            Button("AirDrop") { AppModel.shared.notch.hide(); AirDrop.send([file]) }
            SendMenu(files: [file])
            Button("Remind me about this…") { Remind.about(Remind.file(file)) }
            Divider()
            Button(host.sharing && host.alone(file) == nil ? "Remove from every tray" : "Remove from tray") { withAnimation(Motion.layout) { tray.items.remove(file) } }
        }
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.map { "\(file.lastPathComponent), \($0)" } ?? file.lastPathComponent)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { tray.items.select(file) }
        .help(host.alone(file).map { "Only on this Mac. \($0)" } ?? file.path)
    }
}

#if !PORT
/// The system's own Quick Look panel, for the tray's Space bar.
enum QuickLook {
    private final class Source: NSObject, QLPreviewPanelDataSource {
        var file: URL?
        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { file == nil ? 0 : 1 }
        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { file as NSURL? }
    }
    private static let source = Source()

    static func toggle(_ file: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, source.file == file { return panel.orderOut(nil) }
        source.file = file
        panel.dataSource = source
        panel.level = .popUpMenu
        panel.reloadData()
        panel.orderFrontRegardless()
    }
    static func close() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().dataSource === source { QLPreviewPanel.shared().orderOut(nil) }
    }
}
#endif
