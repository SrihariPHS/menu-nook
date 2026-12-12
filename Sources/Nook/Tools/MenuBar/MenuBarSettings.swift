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
            Section {
                Toggle("Hide menu bar icons behind Nook", isOn: $hiding)
                Note("Like Ice: icons you choose sit behind a small divider (‹) left of Nook's icon and come back when you ask. macOS's own « for icons that don't fit stays as it is. Needs Accessibility (below) to move icons for you: Nook ⌘-drags each one, so the pointer jumps for a moment.")
            }

            if hiding {
                Section("Your icons") {
                    if !trusted {
                        Note("Allow Accessibility below to see and arrange your icons.")
                    } else if tool.items.isEmpty {
                        Note("No icons found yet.")
                    }
                    ForEach(tool.items.filter(\.movable)) { item in
                        ItemRow(tool: tool, item: item, always: always)
                    }
                    HStack {
                        Button("Put Icons in Place") { tool.arrange() }
                        Button("Refresh") { tool.refresh() }
                        Spacer()
                        Button("Show All Now") { tool.show(all: true, reason: .click) }
                    }
                    Toggle("Keep icons where I put them", isOn: $keep)
                    Note("When an app starts and macOS puts its icon somewhere else (it often lands with the hidden ones), Nook moves it back. You can also ⌘-drag icons across the divider yourself; Nook learns where you put them.")
                    ChoicePicker("New icons", key: Pref.menuBarNew, NewIcons.self)
                    Toggle("Always-hidden section", isOn: $always)
                    Note("A second divider (‖) for icons you rarely need. They show only when you ⌥-click Nook or the divider, or choose Show Every Icon.")
                }

                Section("Show hidden icons") {
                    ChoicePicker("Clicking Nook shows", key: Pref.menuBarClick, NookClick.self, segmented: false)
                    Toggle("When I hover over Nook's icon", isOn: $hover)
                    if hover || hoverEmpty {
                        LabeledContent("Hover for") {
                            HStack {
                                Slider(value: $hoverDelay, in: 0.1...2, step: 0.1).frame(width: 160)
                                Text(String(format: "%.1f s", hoverDelay)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    Toggle("When I hover over an empty part of the menu bar", isOn: $hoverEmpty)
                    Toggle("When I click an empty part of the menu bar", isOn: $clickEmpty)
                    Toggle("When I scroll up in the menu bar (down hides)", isOn: $scroll)
                    LabeledContent("Shortcut") { ShortcutRecorder(key: Pref.shortcutMenuBar) }
                    Note("Hovering over Nook's icon costs nothing. The empty-area and scroll options watch the pointer or scrolling everywhere (they act only in the menu bar), which costs a little battery.")
                }

                Section("Hide them again") {
                    Picker("Hide again", selection: $rehide) {
                        ForEach(RehideMode.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    if rehide == RehideMode.timed.rawValue {
                        Stepper("After \(Int(rehideAfter)) seconds", value: $rehideAfter, in: 2...60, step: 1)
                    }
                    Note("“When I'm done”: when the folder closes, or once the pointer leaves the menu bar. Never while one of their menus is open.")
                }
            }

            Section {
                Toggle("Show the Menu Bar tile in the folder", isOn: $tile)
                Note("A folder inside the folder: every menu bar icon, hidden ones too, one click from Nook. Right-click one to choose its section.")
            }

            Section("Permission") {
                LabeledContent("Accessibility") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
                Note("Lets Nook read the menu bar, open an icon's real menu and move icons. Without it, hiding still works, but you place icons yourself (⌘-drag them left of the divider).")
            }
        }
        .onAppear {
            trusted = AXIsProcessTrusted()
            tool.refresh()
        }
    }
}

private struct ItemRow: View {
    let tool: MenuBarTool
    let item: BarItem
    let always: Bool

    var body: some View {
        let current = tool.section(of: item)
        LabeledContent {
            Picker("", selection: Binding(get: { current }, set: { tool.place(item.key, in: $0) })) {
                ForEach(BarSection.allCases.filter { $0 != .alwaysHidden || always }, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: always ? 260 : 170)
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
