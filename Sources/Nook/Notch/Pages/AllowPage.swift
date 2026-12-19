import AppKit
import NookCore
import SwiftUI

/// What macOS only lets you switch on yourself, in System Settings. Nook opens the right list and gives you its icon to drop in it.
enum Allow: String {
    case access, screen, disk

    var pane: String { switch self { case .access: "Privacy_Accessibility"; case .screen: "Privacy_ScreenCapture"; case .disk: "Privacy_AllFiles" } }
    var list: String { switch self { case .access: "Accessibility"; case .screen: "Screen & System Audio Recording"; case .disk: "Full Disk Access" } }
    var why: String {
        switch self {
        case .access: "Lets Nook paste for you, hide menu bar icons and lock the keyboard to clean it."
        case .screen: "Lets Nook copy words from anything on your screen. It looks only when you ask."
        case .disk: "Lets Nook show your newest messages. They never leave this Mac."
        }
    }
    var given: Bool {
        switch self {
        case .access: AXIsProcessTrusted()
        case .screen: CGPreflightScreenCaptureAccess()
        case .disk: ChatHistory.shared.loaded && !ChatHistory.shared.locked
        }
    }

    private(set) static var now = Allow.access
    private static var pinned = false

    /// Opens the list in System Settings, with Nook's icon waiting beside the camera to be dragged in.
    static func ask(_ what: Allow) {
        guard !what.given else { return }
        let notch = AppModel.shared.notch
        if !(notch.isOpen && notch.state.page == "allow") { pinned = notch.isOpen && notch.state.pinned }
        now = what
        notch.ask("allow")
        // It has to stay while you are in System Settings.
        notch.state.pinned = true
        openList()
    }
    static func openList() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + now.pane) { NSWorkspace.shared.open(url) }
    }
    static func finish() {
        let notch = AppModel.shared.notch
        guard notch.isOpen, notch.state.page == "allow" else { return }
        notch.state.pinned = pinned
        notch.asked(then: now.given ? ("Nook is allowed", "checkmark") : nil)
    }
}

struct AllowPage: View {
    @State private var done = false
    @State private var falling = false

    var body: some View {
        let what = Allow.now
        HStack(spacing: 20) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                Text(done ? "That’s it" : "Drag this icon into the list").font(.system(size: 18, weight: .semibold)).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                Text(done ? "Nook is allowed now." : "In System Settings, under \(what.list). If Nook is already there, just turn it on.")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                if !done { Text(what.why).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    HoodButton(title: done ? "Done" : "Not now", symbol: done ? "checkmark" : "xmark", filled: done, label: true) { Allow.finish() }
                    if !done { HoodButton(title: "Open the list again", symbol: "gearshape.fill", label: true) { Allow.openList() } }
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 470)
        .animation(Motion.page, value: done)
        .task {
            // macOS doesn't say when this is switched on, so it looks once a second, and only while this is on screen.
            while !Task.isCancelled, !Allow.now.given { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            done = true
            Haptic.tick(major: true)
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { Allow.finish() }
        }
    }

    private var icon: some View {
        let art = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        return ZStack {
            // Shows where to: the same icon, falling out of the notch.
            if !done, Motion.moves {
                Image(nsImage: art).resizable().frame(width: 76, height: 76).offset(y: falling ? 46 : 0).opacity(falling ? 0 : 0.55)
                    .task { while !Task.isCancelled { falling = false; try? await Task.sleep(for: .seconds(0.9)); withAnimation(.easeIn(duration: 0.9)) { falling = true }; try? await Task.sleep(for: .seconds(1.3)) } }
            }
            Image(nsImage: art).resizable().frame(width: 76, height: 76)
                .overlay(alignment: .bottomTrailing) {
                    if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(.black, .white).transition(.blurFade) }
                }
        }
        .frame(width: 92, height: 96)
        .contentShape(.rect)
        .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) } preview: { Image(nsImage: art).resizable().frame(width: 64, height: 64) }
        .pointerStyle(.grabIdle)
        .help("Drag me into System Settings")
        .accessibilityLabel("Nook’s icon. Drag it into the list in System Settings")
    }
}
