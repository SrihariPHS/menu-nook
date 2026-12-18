import AppKit
import NookCore
import SwiftUI

struct MenuBarSettingsPage: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var hiding = false
    @AppStorage(Pref.menuBarAlways) private var always = false
    @AppStorage(Pref.menuBarHover) private var hover = true
    @AppStorage(Pref.menuBarHoverDelay) private var hoverDelay = 0.5
    @AppStorage(Pref.menuBarHoverEmpty) private var hoverEmpty = false
    @AppStorage(Pref.menuBarClickEmpty) private var clickEmpty = false
    @AppStorage(Pref.menuBarScroll) private var scroll = false
    @AppStorage(Pref.menuBarRehide) private var rehide = RehideMode.smart.rawValue
    @AppStorage(Pref.menuBarRehideAfter) private var rehideAfter = 8.0
    @AppStorage(Pref.menuBarKeep) private var keep = true
    @AppStorage(Pref.menuBarTile) private var tile = true
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Pin to the menu bar") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                    ForEach(["feeds", "float", "book", "timer"], id: \.self) { id in
                        if let tool = AppModel.shared.tool(id) { MenuBarPin(tool: tool) }
                    }
                }
                .padding(.vertical, 5)
                Note("Pin a tool to open it in one click. Right-click a pinned icon for actions or to unpin it.")
            }

            Section("Menu bar icons") {
                ChoicePicker("Clicking Nook shows", key: Pref.menuBarClick, NookClick.self, segmented: false)
                Toggle("Show the Menu Bar tile in the folder", isOn: $tile)
                Toggle("Hide icons behind Nook", isOn: $hiding)
                if hiding {
                    Note("Command-drag icons to the left of the divider to hide them. Option-click Nook to reveal every icon temporarily.")
                    Button("Restore All Icons") { tool.setHiding(false) }
                }
                LabeledContent("Accessibility") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
                if !trusted {
                    Note("Allow Nook to list other apps’ icons, open their menus and arrange them. You can still pin Nook tools and move icons by hand.")
                }
            }
            if hiding {
                Section("Your icons") {
                    if trusted {
                        let movable = tool.items.filter(\.movable)
                        if movable.isEmpty { Note("No movable icons found. Try refreshing after opening an app.") }
                        ForEach(movable) { item in
                            ItemRow(tool: tool, item: item, always: always)
                        }
                        HStack {
                            Button("Refresh") { tool.refreshList() }
                            Button("Arrange") { tool.arrange() }.disabled(movable.isEmpty)
                            Button("Undo Last Move") { tool.undoPlacement() }.disabled(!tool.canUndoPlacement)
                            Spacer()
                            Button("Show all") { tool.show(all: true, reason: .click) }
                        }
                        Toggle("Keep icons in place when apps open", isOn: $keep)
                        if keep { ChoicePicker("New icons", key: Pref.menuBarNew, NewIcons.self) }
                        Note("Nook moves icons by dragging them. The pointer may move briefly.")
                    }
                    Toggle("Add an always-hidden section", isOn: $always)
                    if always { Note("Place rarely used icons left of the double chevron. Option-click Nook to see them.") }
                }

                Section("Show hidden icons") {
                    Toggle("When I hover over Nook’s icon", isOn: $hover)
                    if hover || hoverEmpty {
                        LabeledContent("Hover for") {
                            HStack {
                                LineSlider(name: "Hover delay", value: $hoverDelay, range: 0.1...2, detents: 19).frame(width: 190)
                                Text(String(format: "%.1f s", hoverDelay)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    Toggle("Hover over an empty area", isOn: $hoverEmpty)
                    Toggle("Click an empty area", isOn: $clickEmpty)
                    Toggle("Scroll over an empty area to show or hide icons", isOn: $scroll)
                    LabeledContent("Shortcut") { ShortcutRecorder(key: Pref.shortcutMenuBar) }
                    if hoverEmpty || clickEmpty || scroll {
                        Note("These extra gestures monitor pointer events across apps. For lower power use, hover over Nook’s icon instead.")
                    }
                }

                Section("Hide them again") {
                    ChoicePicker("Hide again", key: Pref.menuBarRehide, RehideMode.self)
                    if rehide == RehideMode.timed.rawValue {
                        Nudge("After \(Int(rehideAfter)) seconds", value: $rehideAfter, in: 2...60, step: 1)
                    }
                    if rehide != RehideMode.manual.rawValue {
                        Note("Icons stay visible while you use the menu bar or have a menu open.")
                    }
                }
            }
        }
        .animation(Motion.layout, value: hiding)
        .animation(Motion.layout, value: always)
        .onAppear {
            trusted = AXIsProcessTrusted()
            tool.refreshList()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let allowed = AXIsProcessTrusted()
            guard trusted != allowed else { return }
            trusted = allowed
            tool.refreshList()
        }
    }
}

private struct MenuBarPin: View {
    let tool: any NookTool
    @AppStorage private var pinned: Bool

    init(tool: any NookTool) {
        self.tool = tool
        _pinned = AppStorage(wrappedValue: false, Pref.pinned(tool.id))
    }

    var body: some View {
        Button {
            withAnimation(Motion.pop) { pinned.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tool.symbol)
                Text(tool.name).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: pinned ? "pin.fill" : "plus")
                    .font(.caption.bold())
                    .foregroundStyle(pinned ? Color.primary : Color.secondary)
                    .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34)
            .contentShape(.capsule)
            .background(.white.opacity(pinned ? 0.24 : 0.1), in: .capsule)
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel(tool.name)
        .accessibilityValue(pinned ? "Pinned" : "Not pinned")
        .accessibilityHint(pinned ? "Remove from the menu bar" : "Pin to the menu bar")
        .help((pinned ? "Unpin " : "Pin ") + tool.name)
    }
}

private struct ItemRow: View {
    let tool: MenuBarTool
    let item: BarItem
    let always: Bool

    var body: some View {
        let placed = tool.wanted[item.key] ?? tool.section(of: item)
        let current: BarSection = placed == .alwaysHidden && !always ? .hidden : placed
        LabeledContent {
            LensPicker(options: BarSection.allCases.filter { $0 != .alwaysHidden || always }.map { ($0, $0.label) }, selection: Binding(get: { current }, set: { if let s = $0 { tool.place(item.key, in: s) } }))
                .accessibilityLabel(item.name + " position")
                .frame(width: always ? 270 : 180)
        } label: {
            HStack(spacing: 8) {
                Group {
                    if let url = item.appURL {
                        Image(nsImage: IconCache.app(url.path)).resizable().scaledToFit()
                    } else {
                        Image(systemName: item.systemSymbol).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                    if item.frame == nil { Text("Not on the bar right now").font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}
