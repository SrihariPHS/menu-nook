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
    @State private var host = SyncHost.shared
    @State private var sync = false
    @AppStorage(Pref.clipboardKeep) private var keep = ClipboardKeep.medium.rawValue
    /// Only what came from this app.
    @State private var from: String?
    /// ⌘-clicked, to copy together.
    @State private var several: Set<UUID> = []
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

    private var shownClips: [Clip] { tool.history.matching(query).filter { (kind ?? .all).holds($0) && (from == nil || $0.bundle == from) } }

    var body: some View {
        let clips = shownClips
        let current = clips.first { $0.id == selected } ?? clips.first
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                WellField(prompt: "Search what you copied", symbol: "magnifyingglass", text: $query, focus: $focused) { if let current { copy(current) } }
                    .onKeyPress(.downArrow) { move(1, clips) }.onKeyPress(.upArrow) { move(-1, clips) }
                HoodButton(title: host.anyoneHere ? "Sharing copies. Click for your devices" : "Copy to your phone or another computer", symbol: "iphone.and.arrow.forward", filled: host.anyoneHere) { withAnimation(Motion.page) { sync.toggle() } }
                HoodButton(title: "Copy words from the screen", symbol: "text.viewfinder") { ScreenPick.text() }
                HoodButton(title: "Copy a colour from the screen", symbol: "eyedropper.halffull") { ScreenPick.colour() }
                if tool.history.clips.contains(where: { !$0.pinned }) {
                    HoodButton(title: "Clear all but pinned", symbol: "trash") { tool.clear() }
                }
            }
            if host.unconnected, !sync {
                HStack(spacing: 10) {
                    Glyph("link").font(.system(size: 14, weight: .semibold)).frame(width: 20)
                    Text("ClipSync is on, but no other device is connected, so copies stay here.").font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    HoodButton(title: "Connect one", symbol: "plus", filled: true, label: true) { withAnimation(Motion.page) { sync = true } }
                    HoodButton(title: "Turn ClipSync off", symbol: "xmark") { withAnimation(Motion.page) { host.turn(false) } }
                }
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8).well(radius: 18).transition(.blurFade)
            }
            if sync {
                SyncPane().padding(14).frame(maxWidth: .infinity, alignment: .leading).well(radius: 18).transition(.blurFade)
            }
            HStack(spacing: 8) {
                LensPicker(options: Kind.allCases.map { ($0, $0.label) }, selection: $kind)
                let apps = tool.history.apps
                if apps.count > 1 {
                    Menu {
                        Picker("From", selection: $from) {
                            Text("Any app").tag(String?.none)
                            ForEach(apps.prefix(12), id: \.bundle) { app in Text(app.name).tag(String?.some(app.bundle)) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 6) {
                            if let icon = from.flatMap(AppArt.icon) { ArtIcon(image: icon, size: 18) }
                            Setting(name: "From", value: apps.first { $0.bundle == from }?.name ?? "any app")
                        }
                        .fixedSize().padding(.horizontal, 12).frame(height: 36).well(radius: 18)
                    }
                    .menuStyle(.button).buttonStyle(SoftPress()).menuIndicator(.hidden).fixedSize()
                    .help("Show only what came from one app")
                }
                Menu {
                    Picker("Keep the newest", selection: $keep) { ForEach(ClipboardKeep.allCases) { Text($0.label).tag($0.rawValue) } }
                } label: {
                    Setting(name: "Keeps", value: "last \((ClipboardKeep(rawValue: keep) ?? .medium).count)")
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
        .overlay(alignment: .bottom) {
            if several.count > 1 {
                HStack(spacing: 7) {
                    HoodButton(title: "Copy \(several.count) together", symbol: "document.on.document.fill", filled: true, label: true, action: copyTogether)
                    HoodButton(title: "Cancel", symbol: "xmark") { several = [] }
                }
                .padding(7).background(.black.opacity(0.86), in: .capsule).padding(.bottom, 10).transition(.blurFade)
            }
        }
        .animation(Motion.page, value: several.count > 1)
        .onChange(of: query) { selected = nil }
        .onChange(of: kind) { selected = nil }
    }

    private func list(_ clips: [Clip], current: Clip?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(clips) { clip in
                        ClipRow(clip: clip, on: clip.id == current?.id, chosen: several.contains(clip.id), hover: { if $0 { selected = clip.id } }) {
                            if NSEvent.modifierFlags.contains(.command) { pick(clip.id) } else if several.isEmpty { copy(clip) } else { several = [] }
                        }
                            .id(clip.id)
                            .onDrag { Self.provider(clip) }
                            .contextMenu {
                                if several.count > 1 { Button("Copy \(several.count) together", action: copyTogether); Divider() }
                                ClipMenu(clip: clip, tool: tool)
                                Button(several.contains(clip.id) ? "Deselect" : "Select") { pick(clip.id) }
                            }
                    }
                }
                .padding(6)
            }
            .scrollWell()
            .onChange(of: selected) { if keyed, let selected { reader.scrollTo(selected) } }
        }
    }

    private func move(_ by: Int, _ clips: [Clip]) -> KeyPress.Result {
        guard !clips.isEmpty else { return .ignored }
        let i = clips.firstIndex { $0.id == selected } ?? 0
        keyed = true
        selected = clips[min(max(i + by, 0), clips.count - 1)].id
        DispatchQueue.main.async { keyed = false }
        return .handled
    }

    private func pick(_ id: UUID) { withAnimation(Motion.hover) { _ = several.remove(id) ?? { several.insert(id); return id }() } }
    private func copyTogether() {
        guard let text = tool.history.joined(several) else { return }
        tool.put(text: text)
        AppModel.shared.notch.confirm("Copied \(several.count) together")
        several = []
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

/// What a menu is for, and what it is set to.
private struct Setting: View {
    let name: String, value: String
    var body: some View {
        HStack(spacing: 5) {
            Text("\(name):").foregroundStyle(.white.opacity(0.72))
            Text(value).lineLimit(1).frame(maxWidth: 84).fixedSize()
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.72))
        }
        .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
    }
}

private struct ClipRow: View {
    let clip: Clip
    let on: Bool, chosen: Bool
    let hover: (Bool) -> Void
    let action: () -> Void
    var body: some View {
        Press(action: action) {
            HStack(spacing: 9) {
                if chosen { Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold)).frame(width: 18, height: 18).transition(.blurFade) }
                else { AppIcon(bundle: clip.bundle).frame(width: 18, height: 18).transition(.blurFade) }
                Text(clip.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9.5)) }
                Glyph(clip.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 9).frame(height: 32)
            .background(.white.opacity(chosen ? 0.22 : on ? 0.14 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98))
        .notchHover { hover($0) }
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
                    // Whether it is code is decided by the part you see: a clip can be a megabyte.
                    let shown = String(text.prefix(4000))
                    ScrollView {
                        Text(shown).font(.system(size: 12.5, design: shown.contains("{") || shown.contains("\n    ") ? .monospaced : .default))
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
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
                if let words = clip.words, !words.isEmpty {
                    HoodButton(title: "Copy the words in it", symbol: "text.viewfinder") { tool.put(text: words); AppModel.shared.notch.confirm("Words copied") }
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

/// Your devices, or the way to get them here.
private struct SyncPane: View {
    @State private var host = SyncHost.shared
    var body: some View {
        Group {
            switch host.stage {
            case .on, .starting: SyncDevices()
            case .busy: asks("ClipSync is already running by itself", "Use it here instead") { host.start(takeOver: true) }
            case .off where SyncHost.wanted: asks(host.problem ?? "Sharing is resting", "Start again") { host.start() }
            default: asks(ConnectedApp.clipsync.here ? "Connect ClipSync to copy here and paste on your phone" : "ClipSync copies between this Mac, your phone and other computers", ConnectedApp.clipsync.state == .found && SyncHost.binary != nil ? "Connect" : "Set it up…") {
                if ConnectedApp.clipsync.state == .found, SyncHost.binary != nil { host.turn(true) } else { AppModel.shared.settings.show("clipsync") }
            }
            }
        }
        .onAppear { host.resume() }
    }
    private func asks(_ words: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(words).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 8)
            HoodButton(title: title, symbol: "link", filled: true, label: true, action: act)
        }
    }
}
