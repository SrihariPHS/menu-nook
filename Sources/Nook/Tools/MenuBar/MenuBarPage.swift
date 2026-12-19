import AppKit
import NookCore
import SwiftUI

/// The icons in the menu bar, hidden ones included. Click one for its menu; the eye beside it hides it or shows it again.
struct MenuBarPage: View {
    let tool: MenuBarTool
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        let icons = tool.items.filter { $0.appURL != nil || $0.movable }
        let hidden = icons.filter { tool.section(of: $0) != .shown }
        VStack(alignment: .leading, spacing: 12) {
            if !trusted {
                VStack(spacing: 10) {
                    Text("Nook needs your permission to see these icons").font(.system(size: 14, weight: .semibold))
                    HoodButton(title: "Allow it in System Settings", symbol: "hand.raised", filled: true, label: true) {
                        Allow.ask(.access)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 120).well(radius: 20)
            } else if icons.isEmpty {
                Text("No other apps have an icon there right now").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(maxWidth: .infinity).frame(height: 90).well(radius: 20)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(icons) { item in IconTile(tool: tool, item: item).contextMenu { places(item) } }
                }
            }
            if let stuck = tool.stuck { Label("macOS wouldn’t move \(stuck). Hold ⌘ and drag it in the menu bar.", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .semibold)).transition(.blurFade) }
            HStack(spacing: 8) {
                if trusted, !icons.isEmpty {
                    Text(hidden.isEmpty ? "Every icon is in view. Press the eye on one to hide it." : "Hidden icons come back when you click the arrow in your menu bar.")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                }
                Spacer(minLength: 0)
                if !hidden.isEmpty {
                    HoodButton(title: "Show hidden icons", symbol: "eye", label: true) { AppModel.shared.notch.hide(); tool.show(all: true, reason: .hotkey) }
                }
                HoodButton(title: "Look again", symbol: "arrow.clockwise") { tool.refreshList() }
            }
        }
        .frame(width: 540)
        .animation(Motion.page, value: icons.map(\.id))
        .animation(Motion.tick, value: hidden.map(\.id))
        .onAppear { trusted = AXIsProcessTrusted(); tool.refreshList() }
    }

    @ViewBuilder private func places(_ item: BarItem) -> some View {
        Button("Open its menu", systemImage: "menubar.arrow.down.rectangle") { tool.open(item) }
        if tool.sections.isOn, item.movable, trusted {
            let now = tool.section(of: item)
            Picker("Keep it", selection: Binding(get: { now }, set: { tool.place(item.key, in: $0) })) {
                ForEach(BarSection.allCases.filter { $0 != .alwaysHidden || tool.sections.alwaysDivider != nil }, id: \.self) { Text($0.label).tag($0) }
            }
            .toggleStyle(.automatic)
        }
        if let url = item.appURL {
            Button("Open \(item.name)", systemImage: "arrow.up.forward.app") { AppModel.shared.notch.putAway(); NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        }
    }
}

/// One icon: press it for its menu, or the eye to hide it or show it again.
private struct IconTile: View {
    let tool: MenuBarTool
    let item: BarItem

    var body: some View {
        let section = tool.section(of: item), moving = tool.moving == item.key
        let shown = section == .shown
        ZStack(alignment: .trailing) {
            BigTile(title: item.name, detail: moving ? "Moving…" : section.label, reserve: item.movable ? 34 : 0) { tool.open(item) } icon: {
                if let url = item.appURL { Image(nsImage: IconCache.app(url.path)).resizable().scaledToFit().frame(width: 28, height: 28) }
                else { Glyph(item.systemSymbol).font(.system(size: 17, weight: .medium)) }
            }
            .opacity(shown ? 1 : 0.62)
            if item.movable, AXIsProcessTrusted() {
                Press { tool.place(item.key, in: shown ? .hidden : .shown) } label: {
                    Glyph(shown ? "eye" : "eye.slash").font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30).background(.white.opacity(0.1), in: .circle).contentShape(.circle)
                }
                .buttonStyle(SoftPress(scale: 0.88)).padding(.trailing, 12)
                .disabled(tool.moving != nil)
                .help(shown ? "Hide this icon" : "Show this icon")
                .accessibilityLabel(shown ? "Hide \(item.name)" : "Show \(item.name)")
            }
        }
    }
}
