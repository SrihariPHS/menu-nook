import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// Any app (or file, or folder) you add: opened from the folder instead of ⌘-Space. Each one
/// lives in the Apps tile's own little folder, or gets a tile of its own. Icons: the app's own,
/// a translucent version, a symbol from the library, or your own SVG or PNG.
@Observable
final class AppsTool: NookTool {
    let id = "apps"
    let name = "Apps"
    let symbol = "square.grid.2x2"
    var tint: Color { .indigo }
    var hasPanel: Bool { true }
    var isFolder: Bool { true }
    var tileIcon: AnyView? {
        let items = state.items
        return items.isEmpty ? nil : AnyView(FolderPreview(count: items.count) { LaunchIconView(item: items[$0]) })
    }

    private(set) var state = LauncherState()
    /// Tiles for the apps that have their own, kept so the folder's identity for each is stable.
    private(set) var tiles: [AppTile] = []
    @ObservationIgnored private let store = JSONStore<LauncherState>.appSupport("apps")

    func start() {
        state = store.load().value ?? LauncherState()
        syncTiles()
    }

    private func save() {
        try? store.save(state)
        syncTiles()
    }

    private func syncTiles() {
        tiles = state.items.filter(\.tile).map { item in
            if let tile = tiles.first(where: { $0.item.id == item.id }) { tile.item = item; return tile }
            return AppTile(item: item, owner: self)
        }
    }

    // MARK: Changes

    func add(_ urls: [URL], tile: Bool = false) {
        withAnimation(Motion.pop) {
            for url in urls where !state.items.contains(where: { $0.path == url.path }) {
                state.items.append(LaunchItem(name: LaunchItem.name(for: url.path), path: url.path, tile: tile))
            }
            save()
        }
    }

    func update(_ id: UUID, _ change: (inout LaunchItem) -> Void) {
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.pop) {
            change(&state.items[i])
            save()
        }
    }

    func remove(_ id: UUID) {
        if let item = state.items.first(where: { $0.id == id }), case .file(let path) = item.icon, path.hasPrefix(Self.iconDir.path) {
            try? FileManager.default.removeItem(atPath: path)
        }
        withAnimation(Motion.exit) {
            state.items.removeAll { $0.id == id }
            save()
        }
    }

    func move(from: IndexSet, to: Int) {
        state.items.move(fromOffsets: from, toOffset: to)
        save()
    }

    func open(_ item: LaunchItem) {
        AppModel.shared.folder.close()
        let url = URL(fileURLWithPath: item.path)
        if url.pathExtension == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Your own image is copied in, so moving or deleting the original doesn't lose the icon.
    static let iconDir = JSONStore<Int>.appSupport("x").url.deletingLastPathComponent().appending(path: "icons")

    func setImage(_ id: UUID, from source: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.iconDir, withIntermediateDirectories: true)
        let dest = Self.iconDir.appending(path: "\(id.uuidString)-\(Int(Date().timeIntervalSince1970)).\(source.pathExtension.lowercased())")
        guard (try? fm.copyItem(at: source, to: dest)) != nil, NSImage(contentsOf: dest) != nil else { return }
        update(id) { item in
            if case .file(let old) = item.icon, old.hasPrefix(Self.iconDir.path) { try? fm.removeItem(atPath: old) }
            item.icon = .file(dest.path)
        }
    }

    // MARK: Pickers (Nook is a menu bar app, so it comes forward for the panel)

    func chooseApps(tile: Bool = false) {
        AppModel.shared.folder.close()
        let panel = NSOpenPanel()
        panel.title = "Add to Nook"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        add(panel.urls, tile: tile)
    }

    func chooseImage(for id: UUID) {
        AppModel.shared.folder.close()
        let panel = NSOpenPanel()
        panel.title = "Choose an icon"
        panel.prompt = "Use"
        panel.allowedContentTypes = [.svg, .png, .jpeg, .pdf, .icns, .heic, .tiff]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setImage(id, from: url)
    }

    // MARK: Folder

    func acceptsDrop(_ urls: [URL]) -> Bool { !urls.isEmpty }
    func drop(_ urls: [URL]) { add(urls) }

    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem("Add an App…", symbol: "plus") { self.chooseApps() },
            ClosureMenuItem("Edit Apps…", symbol: "slider.horizontal.3") { AppModel.shared.settings.show(self.id) },
        ])
    }

    /// Right-click menu for one app, in the folder or on its own tile.
    func menu(for item: LaunchItem) -> NSMenu {
        let icon = NSMenuItem(title: "Icon", action: nil, keyEquivalent: "")
        icon.image = NSImage(systemSymbolName: "paintbrush", accessibilityDescription: nil)
        icon.submenu = NSMenu(items: [
            ClosureMenuItem("App Icon", checked: item.icon == .app) { self.update(item.id) { $0.icon = .app } },
            ClosureMenuItem("Translucent", checked: item.icon == .translucent) { self.update(item.id) { $0.icon = .translucent } },
            ClosureMenuItem("Symbol…") { AppModel.shared.settings.show(self.id) },
            ClosureMenuItem("Your Own Image…") { self.chooseImage(for: item.id) },
        ])
        return NSMenu(items: [
            ClosureMenuItem("Open", symbol: "arrow.up.forward.app") { self.open(item) },
            ClosureMenuItem(item.tile ? "Move into the Apps Folder" : "Give It Its Own Tile",
                            symbol: item.tile ? "square.grid.2x2" : "square.on.square") { self.update(item.id) { $0.tile.toggle() } },
            icon,
            ClosureMenuItem("Show in Finder", symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            },
            .separator(),
            ClosureMenuItem("Remove from Nook", symbol: "minus.circle") { self.remove(item.id) },
        ])
    }

    func panel() -> AnyView { AnyView(AppsPanel(tool: self)) }
    func settings() -> AnyView { AnyView(AppsSettingsPage(tool: self)) }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        let action = cmd.action.lowercased()
        if action == "add" {
            add(cmd.args.filter { $0 != "tile" }.map { URL(fileURLWithPath: $0) }, tile: cmd.args.contains("tile"))
            return
        }
        if action == "choose" { return chooseApps() }
        guard let query = cmd.args.first, let item = state.find(query) else { return }
        switch action {
        case "open": open(item)
        case "remove": remove(item.id)
        case "tile": update(item.id) { $0.tile = cmd.args.dropFirst().first != "off" }
        case "rename": update(item.id) { $0.name = cmd.args.dropFirst().joined(separator: " ") }
        case "icon":
            guard let icon = LaunchIcon(words: Array(cmd.args.dropFirst())) else { return }
            if case .file(let path) = icon { setImage(item.id, from: URL(fileURLWithPath: path)) } else { update(item.id) { $0.icon = icon } }
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let state = store.load().value ?? LauncherState()
        let usage = "Usage: nook apps [list|add <app or path> [tile]|open|remove|tile <name> on|off|rename <name> <new>|icon <name> app|translucent|symbol <sf name>|file <path>]"
        switch cmd.action.lowercased() {
        case "", "list":
            if cmd.json {
                let data = (try? JSONEncoder.pretty.encode(state.items)) ?? Data("[]".utf8)
                return .output(String(decoding: data, as: UTF8.self))
            }
            return .output(state.items.isEmpty ? "No apps yet. Add one: nook apps add Safari"
                : state.items.map { "\($0.id.uuidString.prefix(6).lowercased())  \($0.name)\($0.tile ? "  (own tile)" : "")  [\($0.icon.words)]" }.joined(separator: "\n"))
        case "add":
            let tile = cmd.args.last == "tile"
            let words = tile ? Array(cmd.args.dropLast()) : cmd.args
            guard !words.isEmpty else { return .failure(usage) }
            guard let path = Self.resolve(words.joined(separator: " ")) else {
                return .failure("Couldn't find an app or file called '\(words.joined(separator: " "))'.")
            }
            var fixed = cmd
            fixed.args = [path] + (tile ? ["tile"] : [])
            return .forward("Added \(LaunchItem.name(for: path)).", fixed)
        case "choose": return .forward("Choose apps to add.")
        case "open", "remove", "tile", "rename", "icon":
            guard let query = cmd.args.first, let item = state.find(query) else { return .failure("No app matches. \(usage)") }
            var fixed = cmd
            fixed.args[0] = item.id.uuidString
            if cmd.action.lowercased() == "icon" {
                guard let icon = LaunchIcon(words: Array(cmd.args.dropFirst())) else { return .failure(usage) }
                if case .file(let path) = icon {
                    let full = (path as NSString).expandingTildeInPath
                    guard FileManager.default.fileExists(atPath: full) else { return .failure("No file at \(path).") }
                    fixed.args = [item.id.uuidString, "file", URL(fileURLWithPath: full).standardizedFileURL.path]
                }
            }
            return .forward("Done: \(item.name).", fixed)
        default:
            return .failure(usage)
        }
    }

    /// A path, or an app name looked up in the usual Applications folders.
    static func resolve(_ text: String) -> String? {
        let fm = FileManager.default
        let expanded = (text as NSString).expandingTildeInPath
        if fm.fileExists(atPath: expanded) { return URL(fileURLWithPath: expanded).standardizedFileURL.path }
        let name = text.lowercased().hasSuffix(".app") ? String(text.dropLast(4)) : text
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications", "/Applications/Utilities"]
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            if let hit = files.first(where: { $0.lowercased() == name.lowercased() + ".app" }) { return dir + "/" + hit }
        }
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            if let hit = files.first(where: { $0.hasSuffix(".app") && $0.lowercased().hasPrefix(name.lowercased()) }) { return dir + "/" + hit }
        }
        return nil
    }

    var cliUsage: [String] {
        [
            "nook apps [list]                          apps you've added (--json)",
            "nook apps add Safari [tile]               add an app (name or path); tile = its own tile",
            "nook apps open|remove <name>",
            "nook apps tile <name> on|off              its own tile, or inside the Apps folder",
            "nook apps icon <name> app|translucent|symbol <sf>|file <svg/png>",
            "nook apps rename <name> <new name>",
        ]
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

/// One app with its own tile in the folder.
@Observable
final class AppTile: NookTool {
    var item: LaunchItem
    @ObservationIgnored private unowned let owner: AppsTool

    init(item: LaunchItem, owner: AppsTool) {
        self.item = item
        self.owner = owner
    }

    var id: String { "app." + item.id.uuidString }
    var name: String { item.name }
    var symbol: String { "app" }
    var tint: Color { .indigo }
    var tileIcon: AnyView? { AnyView(LaunchIconView(item: item)) }

    func click(from origin: NSRect?) { owner.open(item) }
    func menu() -> NSMenu? { owner.menu(for: item) }
    /// Files dropped on an app's tile open in that app.
    func acceptsDrop(_ urls: [URL]) -> Bool { item.path.hasSuffix(".app") && !urls.isEmpty }
    func drop(_ urls: [URL]) {
        NSWorkspace.shared.open(urls, withApplicationAt: URL(fileURLWithPath: item.path), configuration: NSWorkspace.OpenConfiguration())
    }
    func settings() -> AnyView { owner.settings() }
    func cli(_ cmd: NookCommand) -> CLIResult { .failure("") }
    var cliUsage: [String] { [] }
}

// MARK: - Icons

/// An app's icon in the style you picked. Images are cached: drawing a tile reads no files.
struct LaunchIconView: View {
    let item: LaunchItem

    var body: some View {
        switch item.icon {
        case .app:
            Image(nsImage: IconCache.app(item.path)).resizable().scaledToFit()
        case .translucent:
            // Colour drained and see-through, with a sheen on top: it sits in the glass like the
            // built-in tiles' symbols instead of shouting over them.
            let icon = Image(nsImage: IconCache.app(item.path)).resizable().scaledToFit()
            icon
                .saturation(0)
                .contrast(1.25)
                .opacity(0.6)
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center)
                        .mask(icon)
                        .blendMode(.plusLighter)
                }
        case .symbol(let name):
            Image(systemName: NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? "questionmark.app" : name)
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                .symbolRenderingMode(.hierarchical)
                .padding(2)
        case .file(let path):
            Image(nsImage: IconCache.file(path) ?? IconCache.app(item.path)).resizable().scaledToFit()
        }
    }
}

enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func app(_ path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }

    static func file(_ path: String) -> NSImage? {
        if let hit = cache["file:" + path] { return hit }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache["file:" + path] = image
        return image
    }
}

// MARK: - Folders

/// The tile of a folder of apps, like iOS: the first few apps in a small grid on a frosted well
/// (2×2 up to four apps, 3×3 beyond).
struct FolderPreview<Cell: View>: View {
    let count: Int
    @ViewBuilder var cell: (Int) -> Cell

    var body: some View {
        let n = count > 4 ? 3 : 2
        GeometryReader { geo in
            let w = geo.size.width, pad = w * 0.1, gap = w * 0.06
            let size = (w - pad * 2 - gap * CGFloat(n - 1)) / CGFloat(n)
            Grid(horizontalSpacing: gap, verticalSpacing: gap) {
                ForEach(0..<n, id: \.self) { row in
                    GridRow {
                        ForEach(0..<n, id: \.self) { col in
                            let i = row * n + col
                            if i < count { cell(i).frame(width: size, height: size) } else { Color.clear.frame(width: size, height: size) }
                        }
                    }
                }
            }
            .padding(pad)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: w * 0.26, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Apps popping out of an opened folder one after another. The stagger is short and capped, so
/// even a full folder has landed within about a quarter of a second (Emil: stagger, don't wait).
struct PopOut: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || !Motion.moves ? 1 : 0.5)
            .offset(y: shown || !Motion.moves ? 0 : -12)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(Motion.tile.delay(Motion.stagger * Double(min(index, 8)))) { shown = true }
            }
    }
}

/// An opened folder's name, like iOS shows above the apps.
struct FolderTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 17, weight: .semibold))
    }
}

// MARK: - The Apps tile's folder

private struct AppsPanel: View {
    let tool: AppsTool
    // As many as fit the folder, which is the size of the tiles it covers.
    private let columns = [GridItem(.adaptive(minimum: 64, maximum: 76), spacing: 6)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                FolderTitle(text: "Apps")
                if tool.state.items.isEmpty {
                    Text("Add the apps you open most. Drop them on this tile, or:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(Array(tool.state.items.enumerated()), id: \.element.id) { i, item in
                        AppButton(item: item, tool: tool)
                            .modifier(PopOut(index: i))
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                    Button { tool.chooseApps() } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 40, height: 40)
                                .background(.primary.opacity(0.07), in: .rect(cornerRadius: 11, style: .continuous))
                            Text("Add").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(PressableStyle(scale: 0.92))
                    .modifier(PopOut(index: tool.state.items.count))
                    .help("Add an app, file or folder")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .animation(Motion.pop, value: tool.state.items.map(\.id))
    }
}

private struct AppButton: View {
    let item: LaunchItem
    let tool: AppsTool
    @State private var hover = false

    var body: some View {
        Button { tool.open(item) } label: {
            VStack(spacing: 4) {
                LaunchIconView(item: item)
                    .frame(width: 40, height: 40)
                    .scaleEffect(hover && Motion.moves ? 1.08 : 1)
                    .animation(Motion.press, value: hover)
                Text(item.name)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .onHover { hover = $0 }
        .contextMenu {
            Button("Open") { tool.open(item) }
            Button(item.tile ? "Move into the Apps Folder" : "Give It Its Own Tile") { tool.update(item.id) { $0.tile.toggle() } }
            Menu("Icon") {
                Button("App Icon") { tool.update(item.id) { $0.icon = .app } }
                Button("Translucent") { tool.update(item.id) { $0.icon = .translucent } }
                Button("Symbol…") { AppModel.shared.settings.show(tool.id) }
                Button("Your Own Image…") { tool.chooseImage(for: item.id) }
            }
            Divider()
            Button("Remove from Nook", role: .destructive) { tool.remove(item.id) }
        }
        .help(item.name)
    }
}

// MARK: - Settings

private struct AppsSettingsPage: View {
    let tool: AppsTool

    var body: some View {
        Form {
            Section {
                if tool.state.items.isEmpty {
                    Note("Nothing added yet. Apps you add open from the folder, so you don't need ⌘-Space.")
                }
                List {
                    ForEach(tool.state.items) { item in AppRow(item: item, tool: tool) }
                        .onMove { tool.move(from: $0, to: $1) }
                }
                .frame(minHeight: CGFloat(max(1, tool.state.items.count)) * 52)
                HStack {
                    Button("Add Apps…") { tool.chooseApps() }
                    Button("Add as Own Tiles…") { tool.chooseApps(tile: true) }
                }
            } header: {
                Text("Apps")
            } footer: {
                Note("Each app opens from the Apps tile's folder, or from a tile of its own. Drag to reorder. Drop files on an app's tile to open them in it. Right-click any app for more.")
            }
        }
    }
}

private struct AppRow: View {
    let item: LaunchItem
    let tool: AppsTool
    @State private var library = false
    @State private var name = ""

    var body: some View {
        HStack(spacing: 12) {
            Button { library = true } label: {
                LaunchIconView(item: item)
                    .frame(width: 30, height: 30)
                    .padding(5)
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .help("Choose a symbol")
            .popover(isPresented: $library, arrowEdge: .bottom) {
                SymbolLibrary { symbol in
                    tool.update(item.id) { $0.icon = .symbol(symbol) }
                    library = false
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.body.weight(.medium))
                    .onSubmit { tool.update(item.id) { $0.name = name.isEmpty ? LaunchItem.name(for: $0.path) : name } }
                Text(item.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Picker("Icon", selection: Binding(get: { iconKind }, set: setIcon)) {
                Text("App icon").tag("app")
                Text("Translucent").tag("translucent")
                Text("Symbol").tag("symbol")
                Text("Your image…").tag("file")
            }
            .labelsHidden()
            .frame(width: 130)
            Toggle("Own tile", isOn: Binding(get: { item.tile }, set: { on in tool.update(item.id) { $0.tile = on } }))
                .toggleStyle(.switch)
                .controlSize(.small)
            Button { tool.remove(item.id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(PressableStyle(scale: 0.85))
                .help("Remove from Nook")
        }
        .onAppear { name = item.name }
        .onChange(of: item.name) { _, new in name = new }
    }

    private var iconKind: String {
        switch item.icon {
        case .app: "app"
        case .translucent: "translucent"
        case .symbol: "symbol"
        case .file: "file"
        }
    }

    private func setIcon(_ kind: String) {
        switch kind {
        case "app": tool.update(item.id) { $0.icon = .app }
        case "translucent": tool.update(item.id) { $0.icon = .translucent }
        case "symbol": library = true
        default: tool.chooseImage(for: item.id)
        }
    }
}

/// The icon library: a searchable grid of SF Symbols, or type any symbol's name.
struct SymbolLibrary: View {
    var pick: (String) -> Void
    @State private var query = ""

    static let symbols = [
        "app", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill", "drop.fill", "moon.fill", "sun.max.fill",
        "cloud.fill", "sparkles", "wand.and.stars", "paintbrush.fill", "paintpalette.fill", "pencil", "highlighter",
        "doc.text.fill", "folder.fill", "tray.full.fill", "archivebox.fill", "book.fill", "books.vertical.fill",
        "bookmark.fill", "graduationcap.fill", "briefcase.fill", "calendar", "clock.fill", "alarm.fill", "timer",
        "envelope.fill", "paperplane.fill", "message.fill", "bubble.left.and.bubble.right.fill", "phone.fill", "video.fill",
        "music.note", "headphones", "mic.fill", "speaker.wave.2.fill", "play.circle.fill", "film.fill", "camera.fill",
        "photo.fill", "gamecontroller.fill", "trophy.fill", "flag.fill", "globe", "safari.fill", "map.fill", "location.fill",
        "airplane", "car.fill", "bicycle", "figure.run", "dumbbell.fill", "cup.and.saucer.fill", "fork.knife", "cart.fill",
        "bag.fill", "creditcard.fill", "dollarsign.circle.fill", "chart.bar.fill", "chart.pie.fill", "terminal.fill",
        "chevron.left.forwardslash.chevron.right", "hammer.fill", "wrench.and.screwdriver.fill", "gearshape.fill",
        "cpu.fill", "server.rack", "externaldrive.fill", "lock.fill", "key.fill", "shield.fill", "eye.fill", "brain.head.profile",
        "lightbulb.fill", "atom", "function", "person.fill", "person.2.fill", "house.fill", "building.2.fill", "checklist",
        "list.bullet", "square.and.pencil", "magnifyingglass", "link", "paperclip", "scissors", "printer.fill", "tv.fill",
        "laptopcomputer", "iphone", "applewatch", "keyboard.fill", "pawprint.fill", "tortoise.fill", "hare.fill", "ant.fill",
    ]

    private var shown: [String] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Self.symbols }
        let hits = Self.symbols.filter { $0.contains(q) }
        // Any SF Symbol works: offer what was typed when it's a real one.
        return NSImage(systemSymbolName: q, accessibilityDescription: nil) != nil && !hits.contains(q) ? [q] + hits : hits
    }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Search, or type any SF Symbol name", text: $query)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 8), spacing: 6) {
                    ForEach(shown, id: \.self) { name in
                        Button { pick(name) } label: {
                            Image(systemName: name)
                                .font(.system(size: 16, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                                .frame(width: 34, height: 34)
                                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(PressableStyle(scale: 0.88))
                        .help(name)
                    }
                }
            }
            .frame(height: 230)
        }
        .padding(12)
        .frame(width: 330)
    }
}
