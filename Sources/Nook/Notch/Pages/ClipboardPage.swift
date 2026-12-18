import AppKit
import NookCore
import SwiftUI

/// Everything you copied on the left, all of the one you're on to the right. Return or a click
/// copies it back; drag it straight into another app.
struct ClipboardPage: View {
    let tool: ClipboardTool
    @State private var query = ""
    @State private var kind = Kind?.some(.all)
    @State private var selected: UUID?
    /// Chosen with the arrows, so the list follows; under the pointer it must not.
    @State private var keyed = false
    @AppStorage(Pref.clipSyncControls) private var offered = false
    @State private var sync = false
    @AppStorage(Pref.clipboardKeep) private var keep = ClipboardKeep.medium.rawValue
    @FocusState private var focused: Bool

    enum Kind: CaseIterable, Hashable {
        case all, text, links, images, files, pinned
        var label: String { ["All", "Text", "Links", "Images", "Files", "Pinned"][Self.allCases.firstIndex(of: self)!] }
        func holds(_ c: Clip) -> Bool {
            switch self {
            case .all: true
            case .text: c.text != nil && !c.isLink
            case .links: c.isLink
            case .images: c.image != nil
            case .files: c.files != nil
            case .pinned: c.pinned
            }
        }
    }

    private var shownClips: [Clip] { tool.history.matching(query).filter { (kind ?? .all).holds($0) } }

    var body: some View {
        let clips = shownClips
        let current = clips.first { $0.id == selected } ?? clips.first
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                WellField(prompt: "Search what you copied", symbol: "magnifyingglass", text: $query, focus: $focused) { if let current { copy(current) } }
                    .onKeyPress(.downArrow) { move(1, clips) }.onKeyPress(.upArrow) { move(-1, clips) }
                if offered { HoodButton(title: ClipSession.shared.connected ? "ClipSync is on" : "ClipSync", symbol: ClipSession.shared.connected ? "checkmark.arrow.trianglehead.counterclockwise" : "arrow.trianglehead.2.clockwise") { withAnimation(Motion.page) { sync.toggle() } } }
                if tool.history.clips.contains(where: { !$0.pinned }) {
                    HoodButton(title: "Clear all but pinned", symbol: "trash") { tool.clear() }
                }
            }
            if sync, offered {
                SyncControls().padding(14).frame(maxWidth: .infinity, alignment: .leading).well(radius: 18).transition(.blurFade)
            }
            HStack(spacing: 8) {
                LensPicker(options: Kind.allCases.map { ($0, $0.label) }, selection: $kind)
                Menu {
                    Picker("Keep the newest", selection: $keep) { ForEach(ClipboardKeep.allCases) { Text($0.label).tag($0.rawValue) } }
                } label: {
                    Text("Keep \((ClipboardKeep(rawValue: keep) ?? .medium).count)").font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 13).frame(height: 36).well(radius: 18)
                }
                .menuStyle(.button).buttonStyle(SoftPress()).menuIndicator(.hidden).fixedSize()
                .help("How many clips to keep. Pinned ones always stay.")
            }
            HStack(spacing: 10) {
                if clips.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "doc.on.clipboard").font(.system(size: 26))
                        Text(query.isEmpty ? "Nothing copied yet. Copies show up here." : "Nothing matches “\(query)”").font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).well(radius: 20)
                } else {
                    list(clips, current: current)
                    if let current { ClipDetail(clip: current, tool: tool, copy: { copy(current) }).frame(width: 270) }
                }
            }
            .frame(height: 260)
        }
        .frame(width: 640)
        .onAppear { tool.panelVisible(true); focused = true }
        .onDisappear { tool.panelVisible(false) }
        .pageKeys("clipboard", move: { _ = move($0, shownClips) }, enter: {
            guard let clip = shownClips.first(where: { $0.id == selected }) ?? shownClips.first else { return false }
            copy(clip)
            return true
        })
        .onChange(of: query) { selected = nil }
        .onChange(of: kind) { selected = nil }
    }

    private func list(_ clips: [Clip], current: Clip?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(clips) { clip in
                        ClipRow(clip: clip, on: clip.id == current?.id, hover: { if $0 { selected = clip.id } }) { copy(clip) }
                            .id(clip.id)
                            .onDrag { Self.provider(clip) }
                            .contextMenu {
                                Button("Copy") { copy(clip) }
                                Button(clip.pinned ? "Unpin" : "Pin") { tool.togglePin(clip.id) }
                                Button("Delete", role: .destructive) { tool.delete(clip.id) }
                            }
                    }
                }
                .padding(6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selected) { if keyed, let selected { reader.scrollTo(selected) } }
        }
        .well(radius: 20)
    }

    private func move(_ by: Int, _ clips: [Clip]) -> KeyPress.Result {
        guard !clips.isEmpty else { return .ignored }
        let i = clips.firstIndex { $0.id == selected } ?? 0
        keyed = true
        selected = clips[min(max(i + by, 0), clips.count - 1)].id
        DispatchQueue.main.async { keyed = false }
        return .handled
    }

    private func copy(_ clip: Clip) {
        tool.copy(clip)
        if AppModel.shared.notch.isOpen { AppModel.shared.notch.confirm("Copied") }
    }

    private static func provider(_ clip: Clip) -> NSItemProvider {
        if let text = clip.text { return NSItemProvider(object: text as NSString) }
        if let file = clip.files?.first { return NSItemProvider(object: URL(fileURLWithPath: file) as NSURL) }
        return clip.image.flatMap { NSItemProvider(contentsOf: ClipboardTool.imageFolder.appendingPathComponent($0)) } ?? NSItemProvider()
    }
}

extension Clip {
    var isLink: Bool { text.map { FloatURL.pastedLink($0) != nil } ?? false }
    var symbol: String { image != nil ? "photo.fill" : files != nil ? "doc.fill" : isLink ? "link" : "text.alignleft" }
}

private struct ClipRow: View {
    let clip: Clip
    let on: Bool
    let hover: (Bool) -> Void
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                AppIcon(bundle: clip.bundle).frame(width: 18, height: 18)
                Text(clip.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9.5)) }
                Image(systemName: clip.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 9).frame(height: 32)
            .background(.white.opacity(on ? 0.14 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98))
        .notchHover(hover)
        .privacySensitive()
    }
}

private struct ClipDetail: View {
    let clip: Clip
    let tool: ClipboardTool
    let copy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if let text = clip.text {
                    ScrollView {
                        Text(text.prefix(4000)).font(.system(size: 12.5, design: text.contains("{") || text.contains("\n    ") ? .monospaced : .default))
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else if let image = clip.image, let picture = NSImage(contentsOf: ClipboardTool.imageFolder.appendingPathComponent(image)) {
                    Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10)).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let files = clip.files {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(files.prefix(5), id: \.self) { path in
                            HStack(spacing: 8) {
                                FileThumb(file: URL(fileURLWithPath: path), side: 26)
                                Text((path as NSString).lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .privacySensitive()
            Text([clip.app, clip.last.formatted(.relative(presentation: .named)), clip.text.map { "\($0.count) characters" }].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
            HStack(spacing: 7) {
                HoodButton(title: "Copy", symbol: "document.on.document.fill", filled: true, label: true, action: copy)
                Spacer(minLength: 0)
                if clip.isLink, let text = clip.text {
                    HoodButton(title: "Float this link", symbol: "pip.enter") {
                        if (AppModel.shared.tool("float") as? FloatTool)?.open(text, from: AppModel.shared.notch.anchor) == true { AppModel.shared.notch.hide() }
                    }
                }
                if let files = clip.files {
                    HoodButton(title: "Keep in the tray", symbol: "tray.and.arrow.down.fill") { AppModel.shared.notch.receiveFiles(files.map { URL(fileURLWithPath: $0) }, on: nil) }
                }
                HoodButton(title: clip.pinned ? "Unpin" : "Pin", symbol: clip.pinned ? "pin.fill" : "pin") { tool.togglePin(clip.id) }
                HoodButton(title: "Delete", symbol: "trash") { tool.delete(clip.id) }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .well(radius: 20)
    }
}
