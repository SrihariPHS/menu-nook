import AppKit
import NookCore
import SwiftUI

/// The icons other apps keep in the menu bar, hidden ones included. Click one for its menu.
struct MenuBarPage: View {
    let tool: MenuBarTool
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        let apps = tool.items.filter { $0.appURL != nil }
        VStack(alignment: .leading, spacing: 12) {
            if !trusted {
                VStack(spacing: 10) {
                    Text("Nook needs your permission to see these icons").font(.system(size: 14, weight: .semibold))
                    HoodButton(title: "Allow it in System Settings", symbol: "hand.raised", filled: true, label: true) {
                        AppModel.shared.notch.hide()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 120).well(radius: 20)
            } else if apps.isEmpty {
                Text("No other apps have an icon there right now").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(maxWidth: .infinity).frame(height: 90).well(radius: 20)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(apps) { item in
                        BigTile(title: item.name, detail: tool.section(of: item).label) { tool.open(item) } icon: { Image(nsImage: IconCache.app(item.appURL!.path)).resizable().scaledToFit().frame(width: 28, height: 28) }
                            .contextMenu { places(item) }
                    }
                }
            }
            if let stuck = tool.stuck { Label("macOS wouldn’t move \(stuck). Hold ⌘ and drag it in the menu bar.", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .semibold)).transition(.blurFade) }
            HStack(spacing: 8) {
                HoodButton(title: "Show them in the menu bar", symbol: "eye", label: true) { AppModel.shared.notch.hide(); tool.show(all: true, reason: .hotkey) }
                Spacer(minLength: 0)
                HoodButton(title: "Look again", symbol: "arrow.clockwise") { tool.refreshList() }
            }
        }
        .frame(width: 540)
        .animation(Motion.page, value: apps.map(\.id))
        .onAppear { trusted = AXIsProcessTrusted(); tool.refreshList() }
    }

    @ViewBuilder private func places(_ item: BarItem) -> some View {
        Button("Open its menu", systemImage: "menubar.arrow.down.rectangle") { tool.open(item) }
        if tool.sections.isOn, item.movable, trusted {
            let now = tool.section(of: item)
            Picker("Keep it", selection: Binding(get: { now }, set: { tool.place(item.key, in: $0) })) {
                ForEach(BarSection.allCases.filter { $0 != .alwaysHidden || tool.sections.alwaysDivider != nil }, id: \.self) { Text($0.label).tag($0) }
            }
        }
        Button("Open \(item.name)", systemImage: "arrow.up.forward.app") { if let url = item.appURL { AppModel.shared.notch.putAway(); NSWorkspace.shared.openApplication(at: url, configuration: .init()) } }
    }
}
