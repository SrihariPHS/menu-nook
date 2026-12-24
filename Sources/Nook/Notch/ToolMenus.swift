import AppKit
import NookCore
import SwiftUI

/// Right-click on a tool, in the strip or on Home: what it can do now, then where it lives.
enum ToolMenus {
    static func strip(_ id: String) -> NSMenu {
        let menu = acts(id), notch = AppModel.shared.notch
        guard id != "all" else { return NSMenu(items: [ClosureMenuItem("Choose what’s in this strip…", symbol: "arrow.left.arrow.right") { AppModel.shared.settings.show("tools") }]) }
        guard id != "home" else { return NSMenu(items: [ClosureMenuItem("Change Home…", symbol: "square.grid.2x2") { AppModel.shared.settings.show("home") }, ClosureMenuItem("Home settings…", symbol: "gearshape") { notch.options("home") }]) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if Strip.all.contains(id) {
            if !menu.items.contains(where: { $0.title.hasSuffix("settings…") }) { menu.addItem(ClosureMenuItem("\(ToolCard.name(id)) settings…", symbol: "gearshape") { notch.options(id) }) }
            if Strip.shown.contains(id) { menu.addItem(ClosureMenuItem("Take it off this strip", symbol: "minus.circle") { withAnimation(Motion.layout) { Strip.drop(id) }; notch.confirm("Type its name to open it", symbol: "keyboard") }) }
            else { menu.addItem(ClosureMenuItem("Keep it in this strip", symbol: "plus.circle") { withAnimation(Motion.layout) { Strip.add(id) } }) }
        }
        menu.addItem(ClosureMenuItem("Choose what’s in this strip…", symbol: "arrow.left.arrow.right") { AppModel.shared.settings.show("tools") })
        return menu
    }

    /// A tool's own menu, and the same for what isn't a tool.
    static func acts(_ id: String) -> NSMenu {
        let model = AppModel.shared, notch = model.notch
        if let menu = model.tool(id)?.menu() { return menu }
        switch id {
        case "tray":
            let files = notch.tray.items.files
            let share = ClosureMenuItem(Pref.bool(Pref.trayShare) ? "Devices with this tray…" : "Share with your devices…", symbol: "arrow.trianglehead.2.clockwise") { notch.tray.asksToShare = true; notch.select("tray") }
            guard !files.isEmpty else { return NSMenu(items: [share]) }
            return NSMenu(items: [share, .separator(), ClosureMenuItem(files.count == 1 ? "AirDrop" : "AirDrop all", symbol: "dot.radiowaves.left.and.right") { notch.hide(); AirDrop.send(files) },
                                  ClosureMenuItem("Send to someone…", symbol: "paperplane") { Chats.shared.hold("", files) },
                                  ClosureMenuItem("Empty the tray", symbol: "xmark.bin") { withAnimation(Motion.layout) { notch.tray.items.clear() } }])
        case "inbox":
            return NSMenu(items: Chats.shared.favourites.prefix(9).map { p in ClosureMenuItem("Write to \(p.name)", symbol: "square.and.pencil") { Chats.shared.choose(p.id); if Chats.shared.current == p.id { Chats.shared.write(to: p.id) } } })
        case "clipboard":
            var items: [NSMenuItem] = [ClosureMenuItem("Copy words from the screen", symbol: "text.viewfinder") { ScreenPick.text() }, ClosureMenuItem("Copy a colour from the screen", symbol: "eyedropper.halffull") { ScreenPick.colour() }]
            if let tool = model.tool("clipboard") as? ClipboardTool, !tool.history.clips.isEmpty {
                items.append(.separator())
                items += tool.history.clips.prefix(5).map { clip in ClosureMenuItem(String(clip.title.prefix(44)), symbol: clip.symbol) { tool.copy(clip); if notch.isOpen { notch.confirm("Copied") } } }
            }
            return NSMenu(items: items)
        default: return NSMenu(items: [])
        }
    }

    static func removeFromHome(_ id: String) {
        let now = HomeBoard.tiles
        if now.count > 1 { withAnimation(Motion.layout) { UserDefaults.standard.set(HomeGrid.text(now.filter { $0.id != id }), forKey: Pref.notchGrid) } }
    }
}

/// A menu made for AppKit, shown by SwiftUI, so each is written once.
struct MenuLines: View {
    let menu: NSMenu
    var body: some View {
        ForEach(Array(menu.items.enumerated()), id: \.offset) { _, item in
            if item.isSeparatorItem { Divider() }
            else if let sub = item.submenu { Menu { AnyView(MenuLines(menu: sub)) } label: { label(item) } }
            else if item.state == .on { Toggle(isOn: .constant(true)) { label(item) }.onTapGesture { fire(item) } }
            else { Button { fire(item) } label: { label(item) } }
        }
    }
    private func label(_ item: NSMenuItem) -> some View { Label { Text(item.title) } icon: { if let image = item.image { Image(nsImage: image) } } }
    #if PORT
    private func fire(_ item: NSMenuItem) { item._choose() }
    #else
    private func fire(_ item: NSMenuItem) { if let action = item.action { _ = item.target?.perform(action) } }
    #endif
}

struct HomeTileMenu: View {
    let tile: HomeTile
    var body: some View {
        let page = tile.page, menu = ToolMenus.acts(page)
        MenuLines(menu: menu)
        if !menu.items.isEmpty { Divider() }
        Button("Open \(NotchController.place(page)?.name ?? tile.label)") { AppModel.shared.notch.select(page) }
        Button("Change Home…") { AppModel.shared.settings.show("home") }
        if HomeBoard.tiles.count > 1 { Button("Take this off Home") { ToolMenus.removeFromHome(tile.rawValue) } }
    }
}

extension HomeTile {
    /// The page behind it.
    var page: String {
        switch self {
        case .sky, .week: "sky"
        case .next: "plan"
        case .music: "media"
        case .sites: "feeds"
        default: rawValue
        }
    }
}
