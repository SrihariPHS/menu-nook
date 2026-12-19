import AppKit
import NookCore
import SwiftUI

/// Quick View: press a site and it opens in its own small window, where you left it. Drag them
/// into the order you like; the first is what the shortcut opens.
struct SitesPage: View {
    let tool: FloatTool
    @AppStorage(Pref.feedSites) private var saved = ""
    @State private var text = ""
    @State private var invalid = false
    @State private var editing = false
    @State private var board = Arranging()
    @FocusState private var focused: Bool
    private static let columns = 5, cell = CGSize(width: 104, height: 76), gap: CGFloat = 10

    private var sites: [FeedSite] { FeedsTool.sites(saved) }
    private var spare: [FeedSite] { FeedSite.allCases.filter { !sites.contains($0) } }
    private var windows: [FloatWindowState] {
        let others = Set(tool.floatWindows.map(\.id))
        return tool.state.windows.filter { !others.contains($0.id) }
    }
    private var gridHeight: CGFloat {
        let rows = CGFloat(max(1, (sites.count + Self.columns - 1) / Self.columns))
        return rows * (Self.cell.height + Self.gap) - Self.gap
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                WellField(prompt: "Any site, or search the web", symbol: "globe", text: $text, focus: $focused, submit: go)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    HoodButton(title: "Keep here", symbol: "plus", label: true, action: keep).transition(.blurFade)
                    HoodButton(title: "Open", symbol: "arrow.up.right", filled: true, label: true, action: go).transition(.blurFade)
                } else {
                    HoodButton(title: editing ? "Done" : "Edit", symbol: editing ? "checkmark" : "square.grid.2x2", filled: editing, label: true) { withAnimation(Motion.layout) { editing.toggle() } }
                        .transition(.blurFade)
                }
            }
            if invalid {
                Text("That isn’t a page Nook can open.").font(.system(size: 12, weight: .medium)).foregroundStyle(.orange).transition(.blurFade)
            }
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell.width), spacing: Self.gap), count: Self.columns), spacing: Self.gap) {
                    ForEach(sites, id: \.self) { site in
                        SiteTile(site: site, open: tool.state.windows.contains { $0.site == site && !$0.hidden })
                            .modifier(Arrangeable(id: site.rawValue, removable: editing && sites.count > 1))
                            .contextMenu { menu(site) }
                            .transition(.blurFade)
                    }
                }
                if editing, !spare.isEmpty {
                    Text("Drag into place, or click to add:").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                    Wrap {
                        ForEach(spare, id: \.self) { site in
                            HStack(spacing: 6) { SiteMark(site: site, size: 13); Text(site.name).font(.system(size: 12, weight: .semibold)); Image(systemName: "plus").font(.system(size: 9.5, weight: .bold)).opacity(0.7) }
                                .padding(.horizontal, 11).frame(height: 30).background(.white.opacity(0.12), in: .capsule)
                                .modifier(Arrangeable(id: site.rawValue, removable: false)).transition(.blurFade)
                        }
                    }
                    .transition(.blurFade)
                }
            }
            .arranges(board, moved: move) { id in
                if let site = FeedSite(rawValue: id) { SiteTile(site: site, open: false).background(.black.opacity(0.7), in: .rect(cornerRadius: 18, style: .continuous)) }
            }
            if !tool.sitePages.isEmpty {
                Wrap {
                    ForEach(tool.sitePages, id: \.self) { page in
                        HoodButton(title: page.title, symbol: editing ? "minus.circle.fill" : "globe", label: true) { if editing { tool.removeBookmark(page) } else { open(page.url) } }
                            .contextMenu {
                                Button("Open in \(AppArt.browserName)") { browser(page.url) }
                                Button("Remove", role: .destructive) { tool.removeBookmark(page) }
                            }
                    }
                }
            }
            if !windows.isEmpty { FloatRows(tool: tool, windows: windows) }
        }
        .frame(width: CGFloat(Self.columns) * (Self.cell.width + Self.gap) - Self.gap)
        .animation(Motion.layout, value: saved)
        .animation(Motion.page, value: windows.map(\.id))
        .animation(Motion.page, value: tool.sitePages)
        .animation(Motion.page, value: invalid)
        .animation(Motion.page, value: text.isEmpty)
        .onChange(of: text) { invalid = false }
        .onAppear {
            editing = false
            board.tap = { id in
                guard let site = FeedSite(rawValue: id) else { return }
                if !sites.contains(site) { save(sites + [site]) } else if !editing { FeedsTool.open(site) }
            }
            board.remove = { id in remove(id) }
            board.name = { FeedSite(rawValue: $0)?.name ?? $0 }
            board.nudge = { id, by in
                if let i = sites.firstIndex(where: { $0.rawValue == id }) { save(Arrange.put(id, at: i + by, in: sites.map(\.rawValue)).compactMap(FeedSite.init)) }
            }
        }
    }

    @ViewBuilder private func menu(_ site: FeedSite) -> some View {
        Button("Open \(site.name)") { FeedsTool.open(site) }
        if let app = site.apps.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            Button("Open the \(site.name) app") { AppModel.shared.notch.hide(); NSWorkspace.shared.openApplication(at: app, configuration: .init()) }
        }
        Button("Open in \(AppArt.browserName)") { browser(site.home) }
        if site == .x {
            Button("Sign in to X") { AppModel.shared.notch.hide(); tool.openXLogin() }
            Button("Filter posts…") { AppModel.shared.settings.show("feeds") }
        }
        Divider()
        if let w = tool.state.windows.first(where: { $0.site == site }) { Button("Close its window") { tool.close(w.id) } }
        if sites.count > 1 { Button("Remove from Quick View", role: .destructive) { remove(site.rawValue) } }
    }

    private func move(_ id: String, _ p: CGPoint) {
        guard let site = FeedSite(rawValue: id) else { return }
        guard p.y < gridHeight + 12 else { if editing { remove(id) }; return }
        let others = sites.filter { $0 != site }
        let slot = Arrange.slot(p, in: others.compactMap { board.frame($0.rawValue) })
        save(Arrange.put(id, at: slot, in: others.map(\.rawValue)).compactMap(FeedSite.init))
    }
    private func remove(_ id: String) { if sites.count > 1 { save(sites.filter { $0.rawValue != id }) } }
    private func save(_ new: [FeedSite]) {
        let words = new.map(\.rawValue).joined(separator: ",")
        guard words != saved else { return }
        Haptic.tick(major: false)
        withAnimation(Motion.layout) { saved = words }
    }

    private func browser(_ url: String) {
        guard let url = URL(string: url) else { return }
        AppModel.shared.notch.hide()
        NSWorkspace.shared.open(url)
    }
    private func go() { open(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private func open(_ page: String) {
        guard !page.isEmpty else { focused = true; return }
        if tool.open(page, kind: .web, from: AppModel.shared.notch.anchor) { text = ""; AppModel.shared.notch.hide() } else { invalid = true }
    }
    private func keep() {
        guard let url = FloatURL.normalize(text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host(), host != "duckduckgo.com" else { invalid = true; return }
        if let site = FeedSite.match(url) { if !sites.contains(site) { save(sites + [site]) } }
        else { tool.addBookmark(title: host.replacing("www.", with: ""), url: url.absoluteString) }
        text = ""
    }
}

private struct SiteTile: View {
    let site: FeedSite, open: Bool
    @State private var over = false
    var body: some View {
        VStack(spacing: 8) {
            SiteMark(site: site, size: 24).frame(height: 26)
            Text(site.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .frame(width: 104, height: 76)
        .overlay(alignment: .topTrailing) { if open { Circle().fill(.white).frame(width: 6, height: 6).padding(10).help("Open") } }
        .well(radius: 18, lit: over)
        .notchHover { over = $0 }
    }
}
