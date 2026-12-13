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
                withAnimation(Motion.layout) { tray.items.clear() }
            } label: {
                Image(systemName: "xmark.circle").frame(width: 30, height: 30)
                    .background(.white.opacity(0.09), in: .circle)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Clear tray")
            .help("Remove all references from Tray. Original files are unchanged.")
        }
    }
}

struct NotchTray: View {
    let tray: NotchController.Tray
    let dropEnabled: Bool
    @State private var selected: URL?
    @State private var fileMessage: String?
    @State private var fileAction: Task<Void, Never>?

    private var file: URL? {
        let files = tray.items.files
        return selected.flatMap { files.contains($0) ? $0 : nil } ?? files.first
    }

    var body: some View {
        let files = tray.items.files
        HStack(spacing: 6) {
            if let file {
                if files.count > 1 {
                    arrow("chevron.left", "Previous file", -1)
                }
                HStack(spacing: 7) {
                    Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
                        .resizable().scaledToFit().frame(width: 29, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.lastPathComponent).font(.system(size: 12.5, weight: .semibold)).truncationMode(.middle)
                        Text(fileMessage ?? index(file, files))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(fileMessage == nil ? Color.white.opacity(0.68) : .orange)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 44)
                .contentShape(.rect)
                .onDrag { NSItemProvider(object: file as NSURL) }
                .id(file)
                .help(file.lastPathComponent + "\nDrag to another app to use this file.")
                if files.count > 1 { arrow("chevron.right", "Next file", 1) }
                if Pref.bool(Pref.floatShow) {
                    action("pip.enter", "Float this file") {
                        withFile(file, requiresRegularFile: true) {
                            (AppModel.shared.tool("float") as? FloatTool)?.floatFile(file)
                        }
                    }
                }
                action("magnifyingglass", "Show in Finder") {
                    withFile(file) {
                        AppModel.shared.notch.hide()
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
                action("square.and.arrow.up", "Share via AirDrop") {
                    withFile(file) {
                        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: [file]) else {
                            fileMessage = "AirDrop unavailable"
                            return
                        }
                        AppModel.shared.notch.hide()
                        service.perform(withItems: [file])
                    }
                }
                action("minus.circle", "Remove from Tray") {
                    withAnimation(Motion.layout) { tray.items.remove(file) }
                }
            } else if dropEnabled {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.down.doc").font(.system(size: 19)).foregroundStyle(.cyan)
                    Text("Drop files here, including videos").font(.system(size: 12.5, weight: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.cyan.opacity(0.4), style: .init(lineWidth: 1, dash: [4, 4])) }
                .padding(.horizontal, 5).padding(.vertical, 3)
            } else {
                Button("Enable file drops in Settings") { AppModel.shared.notch.hide(); AppModel.shared.settings.show("notch") }
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle())
        .onChange(of: files.first) { selected = files.first }
        .onChange(of: file) { resetFileAction() }
        .onDisappear { resetFileAction() }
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
            guard !Task.isCancelled, file == url else { return }
            fileAction = nil
            if let message = access.message { fileMessage = message }
            else { perform() }
        }
    }

    private func index(_ file: URL, _ files: [URL]) -> String {
        files.count < 2 ? "Drag to another app" : "\(1 + (files.firstIndex(of: file) ?? 0)) of \(files.count)"
    }

    private func arrow(_ symbol: String, _ label: String, _ step: Int) -> some View {
        Button {
            let files = tray.items.files
            guard files.count > 1 else { return }
            let i = selected.flatMap { files.firstIndex(of: $0) } ?? 0
            withAnimation(Motion.press) { selected = files[(i + step + files.count) % files.count] }
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 38).contentShape(.rect)
        }
        .accessibilityLabel(label).help(label)
    }

    private func action(_ icon: String, _ name: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 34).contentShape(.rect)
        }
        .accessibilityLabel(name).help(name)
    }
}
