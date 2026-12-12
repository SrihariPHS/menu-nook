import AppKit
import NookCore
import SwiftUI

final class FeedsTool: NookTool {
    let id = "feeds"
    static var primary: FeedSite { FeedSite(rawValue: Pref.string("feeds.primary")) ?? .x }
    var name: String { Self.primary == .x ? "X" : "Pinterest" }
    func click(from origin: NSRect?) {
        AppModel.shared.folder.close()
        (AppModel.shared.tool("float") as? FloatTool)?.showFeed(Self.primary, from: origin)
    }
    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem("Open X", symbol: "rectangle.portrait") { (AppModel.shared.tool("float") as? FloatTool)?.showFeed(.x) },
            ClosureMenuItem("Open Pinterest", symbol: "pin") { (AppModel.shared.tool("float") as? FloatTool)?.showFeed(.pinterest) },
            .separator(),
            ClosureMenuItem("Manage windows…", symbol: "square.stack") { AppModel.shared.folder.open(select: self.id) },
            ClosureMenuItem("Feed settings…", symbol: "gearshape") { AppModel.shared.settings.show(self.id) }
        ])
    }
    var symbol: String { Self.primary == .x ? "rectangle.portrait.on.rectangle.portrait" : "pin.fill" }
    var tileIcon: AnyView? {
        AnyView(FeedIcon())
    }
    var tint: Color { .cyan }
    var showsTile: Bool { Pref.bool(Pref.feedsShow) }
    var hasPanel: Bool { true }
    func panel() -> AnyView {
        guard let tool = AppModel.shared.tool("float") as? FloatTool else { return AnyView(EmptyView()) }
        return AnyView(FeedPanel(tool: tool))
    }
    func settings() -> AnyView { AnyView(FeedSettings()) }
    func perform(_ cmd: NookCommand) {
        guard let site = FeedSite(rawValue: cmd.action.lowercased()) else {
            click(from: nil)
            return
        }
        (AppModel.shared.tool("float") as? FloatTool)?.showFeed(site)
    }
    func cli(_ cmd: NookCommand) -> CLIResult {
        ["", "open", "x", "pinterest"].contains(cmd.action.lowercased()) ? .forward("Opened Feeds.") : .failure("Usage: nook feeds [x|pinterest]")
    }
    var cliUsage: [String] { ["nook feeds [x|pinterest]                 open a saved portrait feed"] }
}

private struct FeedIcon: View {
    @AppStorage("feeds.primary") private var primary = "x"
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(primary == "x" ? Color.black : Color.red)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.18)))
            if primary == "x" {
                Text("𝕏").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
            } else {
                Image(systemName: "pin.fill").font(.system(size: 17)).foregroundStyle(.white)
            }
        }
        .animation(Motion.pop, value: primary)
    }
}

struct FeedPanel: View {
    let tool: FloatTool
    @State private var entry = ""
    @FocusState private var focused: Bool
    @AppStorage("feeds.filter") private var filter = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                shortcut(.x, "X", "Home timeline", .primary)
                shortcut(.pinterest, "Pinterest", "For you", .red)
            }
            HStack {
                Label("X account", systemImage: "person.crop.circle").font(.callout)
                Spacer()
                Button("Sign in") { tool.openXLogin() }.buttonStyle(ChipStyle())
                Button("Use browser") { NSWorkspace.shared.open(URL(string: FeedSite.x.home)!) }
                    .buttonStyle(ChipStyle()).help("Use your browser’s existing X or Google session")
            }
            HStack {
                TextField("Paste a site or search the web", text: $entry)
                    .textFieldStyle(.roundedBorder).focused($focused).onSubmit(open)
                Button("Open", action: open).disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            let saved = tool.state.bookmarks.filter { URL(string: $0.url).flatMap(FeedSite.match) != nil }
            if saved.contains(where: { $0.url != FeedSite.x.home && $0.url != FeedSite.pinterest.home }) {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(saved.filter { $0.url != FeedSite.x.home && $0.url != FeedSite.pinterest.home }, id: \.self) { b in
                            Button(b.title) { tool.open(b.url, kind: .web) }.buttonStyle(ChipStyle())
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Toggle("Filter X posts", isOn: $filter).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("Edit exclusions…") { AppModel.shared.settings.show("feeds") }.buttonStyle(ChipStyle())
            }
            let pages = tool.state.windows.filter { $0.kind == .web }
            if !pages.isEmpty {
                ScrollView { VStack(spacing: 2) { ForEach(pages) { WindowRow(tool: tool, w: $0) } } }
                    .frame(height: CGFloat(min(pages.count, 4)) * 32)
            } else {
                Note("Drag the header to move. Press the down arrow to scroll automatically. Scrolling by hand stops it.")
            }
        }
        .padding(14).frame(width: FolderView.panelWidth)
        .onAppear { focused = true }
        .animation(Motion.layout, value: tool.state.windows.map(\.id))
    }

    private func open() { if tool.open(entry, kind: .web) { entry = "" } }

    private func shortcut(_ site: FeedSite, _ title: String, _ subtitle: String, _ color: Color) -> some View {
        let exists = tool.state.windows.contains { $0.site == site && $0.kind == .web }
        return Button { AppModel.shared.folder.close(); tool.showFeed(site) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.system(size: 16, weight: .bold))
                    Spacer()
                    Image(systemName: exists ? "arrow.up.forward.square" : "rectangle.portrait")
                }
                Text(exists ? "Resume feed" : subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .padding(11).background(color.opacity(0.09), in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(color.opacity(0.15), lineWidth: 0.7))
        }.buttonStyle(PressableStyle())
    }
}

private struct FeedSettings: View {
    @AppStorage("feeds.primary") private var primary = "x"
    @AppStorage(Pref.feedsShow) private var show = true
    @AppStorage("feeds.filter") private var filter = false
    @AppStorage("feeds.exclusions") private var words = ""
    @AppStorage("feeds.reposts") private var reposts = false
    var body: some View {
        Form {
            Section {
                Picker("Open directly", selection: $primary) {
                    Text("X").tag("x")
                    Text("Pinterest").tag("pinterest")
                }.pickerStyle(.segmented)
                Toggle("Show in the folder", isOn: $show)
                LabeledContent("Show or hide " + (primary == "x" ? "X" : "Pinterest")) { ShortcutRecorder(key: Pref.shortcutX) }
                Note("Click the tile to resume. Right-click for both feeds and saved windows. Each feed remembers its size and position.")
            }
            Section("X account") {
                HStack {
                    Button("Open X") { (AppModel.shared.tool("float") as? FloatTool)?.showFeed(.x) }
                    Button("Sign in to X") { (AppModel.shared.tool("float") as? FloatTool)?.openXLogin() }
                    Link("Use browser", destination: URL(string: FeedSite.x.home)!)
                }
                Note("Use your X email, phone or username for a floating timeline. Google sign-in stays in your browser.")

            }
            Section("X timeline") {
                Toggle("Filter X posts", isOn: $filter)
                Toggle("Hide reposts", isOn: $reposts)
                TextField("Words, phrases or @accounts, separated by commas", text: $words, axis: .vertical)
                    .lineLimit(2...5)
                Note("Matching posts are hidden in Nook only. Turn off filtering to reveal them again. The filter runs locally, on X pages only.")
            }
        }
    }
}

enum XFilter {
    static func script(enabled: Bool, words: String, reposts: Bool) -> String {
        let terms = words.split(whereSeparator: { $0 == "," || $0.isNewline }).map {
            String($0.prefix(120)).trimmingCharacters(in: .whitespaces).lowercased()
        }.filter { !$0.isEmpty }.prefix(100)
        let json = String(decoding: (try? JSONEncoder().encode(Array(terms))) ?? Data("[]".utf8), as: UTF8.self)
        return """
        (() => {
          window.__nookClean?.();
          const terms = \(json), reposts = \(reposts);
          if (!\(enabled) || (!terms.length && !reposts)) return;
          const selector = 'article[data-testid="tweet"]';
          const style = document.createElement('style');
          style.textContent = '[data-nook-exclude]{display:none!important}';
          document.head.appendChild(style);
          function apply(post) {
            const author = post.querySelector('[data-testid="User-Name"]')?.innerText || '';
            const body = post.querySelector('[data-testid="tweetText"]')?.textContent || '';
            const full = (author + ' ' + body).toLowerCase();
            const handles = author.toLowerCase().match(/@[a-z0-9_]+/g) || [];
            post.toggleAttribute('data-nook-exclude', !!((reposts && post.querySelector('[data-testid="socialContext"]')) ||
              terms.some(t => t.startsWith('@') ? handles.includes(t) : full.includes(t))));
          }
          const observer = new MutationObserver(records => {
            const posts = new Set();
            for (const r of records) {
              const parent = r.target.nodeType === 1 ? r.target : r.target.parentElement;
              const closest = parent?.closest(selector);
              if (closest) posts.add(closest);
              for (const node of r.addedNodes) if (node.nodeType === 1) {
                if (node.matches(selector)) posts.add(node);
                node.querySelectorAll(selector).forEach(p => posts.add(p));
              }
            }
            posts.forEach(apply);
          });
          document.querySelectorAll(selector).forEach(apply);
          observer.observe(document.body, {childList:true,subtree:true,characterData:true});
          window.__nookClean = () => {
            observer.disconnect(); style.remove();
            document.querySelectorAll('[data-nook-exclude]').forEach(p => p.removeAttribute('data-nook-exclude'));
            delete window.__nookClean;
          };
        })()
        """
    }
}

struct XLoginCard: View {
    let c: FloatController
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 36, weight: .medium))
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.cyan)
                        .scaleEffect(shown || !Motion.moves ? 1 : 0.84)
                    Text("Sign in to X").font(.title2.bold())
                    Text("For a floating timeline, use your X email, username or phone on the next screen.")
                        .foregroundStyle(.secondary)
                    Button { c.openXLogin() } label: {
                        Label("Continue in Nook", systemImage: "rectangle.portrait")
                            .frame(maxWidth: .infinity).padding(.vertical, 5)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                    Divider()
                    Text("Using Google? Sign in through your browser. That session stays in the browser.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button { c.openXBrowser() } label: {
                        Label("Open X in browser", systemImage: "arrow.up.right.square")
                    }.buttonStyle(.bordered)
                    Button("Back to page") { c.dismissXHelp() }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 285).padding(18)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
                .opacity(shown ? 1 : 0)
                .offset(y: shown || !Motion.moves ? 0 : 8)
            }
        }
        .background(Color(white: 0.085)).environment(\.colorScheme, .dark)
        .onAppear { withAnimation(Motion.pop) { shown = true } }
    }
}
