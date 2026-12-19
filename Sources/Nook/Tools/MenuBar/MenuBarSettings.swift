import AppKit
import NookCore
import SwiftUI

struct MenuBarSettingsPage: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var hiding = false
    @AppStorage(Pref.menuBarAlways) private var always = false
    @AppStorage(Pref.menuBarHoverDelay) private var hoverDelay = 0.5
    @AppStorage(Pref.menuBarHoverEmpty) private var hoverEmpty = false
    @AppStorage(Pref.menuBarClickEmpty) private var clickEmpty = false
    @AppStorage(Pref.menuBarScroll) private var scroll = false
    @AppStorage(Pref.menuBarRehide) private var rehide = RehideMode.smart.rawValue
    @AppStorage(Pref.menuBarRehideAfter) private var rehideAfter = 8.0
    @AppStorage(Pref.menuBarKeep) private var keep = true
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("How it works") {
                if hiding {
                    Note(trusted ? "Every icon stays in view until you choose Hidden for one below. Click the small arrow in your menu bar to see the hidden ones." : "Hold ⌘ and drag icons to the left of the small arrow in your menu bar, then click the arrow to hide them. Click it again to see them.")
                }
                LabeledContent("Accessibility") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings") {
                            Allow.ask(.access)
                        }
                    }
                }
                if !trusted {
                    Note("Allow Nook to list other apps’ icons, open their menus and arrange them. You can still move icons by hand.")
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
                        if let stuck = tool.stuck { Note("macOS wouldn’t move \(stuck). Hold ⌘ and drag it in the menu bar instead.") }
                        HStack {
                            Button("Refresh") { tool.refreshList() }
                            Button("Arrange") { tool.arrange() }.disabled(movable.isEmpty)
                            Button("Undo Last Move") { tool.undoPlacement() }.disabled(!tool.canUndoPlacement)
                            Spacer()
                            Button("Show all") { tool.show(all: true, reason: .click) }
                        }
                        if movable.isEmpty { Why("There is nothing to arrange until another app has an icon there.") }
                        Toggle("Keep icons in place when apps open", isOn: $keep)
                        if keep { ChoicePicker("New icons", key: Pref.menuBarNew, NewIcons.self) }
                        Note("Nook moves icons by dragging them. The pointer may move briefly.")
                    }
                    Toggle("Add an always-hidden section", isOn: $always)
                    if always { Note("Place rarely used icons left of the double chevron. Option-click the arrow to see them.") }
                }

                Section("Show hidden icons") {
                    if hoverEmpty {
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
                    if hoverEmpty || clickEmpty || scroll {
                        Note("These extra gestures monitor pointer events across apps. They use a little more battery than clicking the arrow.")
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
                        Glyph(item.systemSymbol).foregroundStyle(.secondary)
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
