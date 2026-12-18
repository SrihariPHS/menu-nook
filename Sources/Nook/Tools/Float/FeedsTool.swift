import AppKit
import NookCore
import SwiftUI

/// Quick View: the sites you look at for a minute, each in its own small window that remembers
/// where it was. Its id stays "feeds" so shortcuts and commands from before keep working.
final class FeedsTool: NookTool {
    let id = "feeds"
    let name = "Quick View"
    let symbol = "macwindow.on.rectangle"
    var tint: Color { .cyan }
    var showsTile: Bool { Pref.bool(Pref.feedsShow) }
    var hasPanel: Bool { true }

    static func sites(_ saved: String = Pref.string(Pref.feedSites)) -> [FeedSite] {
        var seen = Set<FeedSite>()
        return Arrange.list(saved).compactMap(FeedSite.init).filter { seen.insert($0).inserted }
    }
    /// The first site is the one the shortcut opens; Option opens the second.
    static var primary: FeedSite { sites().first ?? .youtube }
    static var clickedSite: FeedSite {
        let all = sites()
        return NSEvent.modifierFlags.contains(.option) && all.count > 1 ? all[1] : primary
    }
    private static var float: FloatTool? { AppModel.shared.tool("float") as? FloatTool }
    /// From the notch, which makes way.
    static func open(_ site: FeedSite) {
        let notch = AppModel.shared.notch, from = notch.anchor
        notch.hide()
        float?.showFeed(site, from: from)
    }

    func click(from origin: NSRect?) {
        AppModel.shared.folder.close()
        Self.float?.showFeed(origin == nil ? Self.primary : Self.clickedSite, from: origin)
    }
    func menu() -> NSMenu? {
        NSMenu(items: Self.sites().map { site in
            let item = ClosureMenuItem("Open " + site.name, symbol: SiteMark.symbol(site)) { Self.float?.showFeed(site) }
            if site == .x { item.image = FeedMark.x }
            return item
        } + [
            .separator(),
            ClosureMenuItem("All sites…", symbol: "square.grid.2x2") { AppModel.shared.folder.open(select: self.id) },
            ClosureMenuItem("Quick View settings…", symbol: "gearshape") { AppModel.shared.settings.show(self.id) }
        ])
    }
    func panel() -> AnyView { Self.float.map { AnyView(FeedPanel(tool: $0)) } ?? AnyView(EmptyView()) }
    func settings() -> AnyView { AnyView(FeedSettings()) }
    func perform(_ cmd: NookCommand) {
        guard let site = FeedSite(rawValue: cmd.action.lowercased()) else { return click(from: nil) }
        Self.float?.showFeed(site)
    }
    func cli(_ cmd: NookCommand) -> CLIResult {
        let names = FeedSite.allCases.map(\.rawValue), want = cmd.action.lowercased()
        return ["", "open"].contains(want) || names.contains(want) ? .forward("Opened \(FeedSite(rawValue: want)?.name ?? "Quick View").")
            : .failure("Usage: nook feeds [\(names.joined(separator: "|"))]")
    }
    var cliUsage: [String] { ["nook feeds [instagram|whatsapp|youtube|x|…]  open a site in Quick View"] }
}

/// A site's mark: simple strokes of our own, or the nearest system symbol.
struct SiteMark: View {
    let site: FeedSite
    let size: CGFloat
    var body: some View {
        switch site {
        case .x: Image(nsImage: FeedMark.x).resizable().frame(width: size * 0.94, height: size * 0.94)
        case .instagram:
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous).strokeBorder(lineWidth: size * 0.1)
                .overlay { Circle().strokeBorder(lineWidth: size * 0.1).frame(width: size * 0.49) }
                .overlay(alignment: .topTrailing) { Circle().frame(width: size * 0.13).padding(size * 0.19) }
                .frame(width: size, height: size)
        default: Image(systemName: Self.symbol(site)).font(.system(size: size * 0.92, weight: .semibold))
        }
    }
    static func symbol(_ site: FeedSite) -> String {
        switch site {
        case .instagram: "camera"
        case .whatsapp: "phone.bubble.fill"
        case .youtube: "play.rectangle.fill"
        case .x: "xmark"
        case .pinterest: "pin.fill"
        case .tiktok: "music.note"
        case .reddit: "bubble.left.and.text.bubble.right.fill"
        case .threads: "at"
        case .facebook: "person.2.fill"
        case .messenger: "message.fill"
        case .telegram: "paperplane.fill"
        case .discord: "gamecontroller.fill"
        case .linkedin: "briefcase.fill"
        case .snapchat: "camera.viewfinder"
        }
    }
}

/// A template, like the other menu bar symbols. Its open strokes take the surrounding
/// glass tint, and the system can invert it on either menu bar appearance.
enum FeedMark {
    nonisolated private static func path(in rect: NSRect) -> NSBezierPath {
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            .init(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        let p = NSBezierPath()
        p.move(to: point(2.2, 2.4))
        p.line(to: point(8.2, 2.4))
        p.line(to: point(21.8, 21.6))
        p.line(to: point(15.8, 21.6))
        p.close()
        p.move(to: point(2.4, 21.6))
        p.line(to: point(10.05, 13.5))
        p.move(to: point(13.95, 10.5))
        p.line(to: point(21.6, 2.4))
        p.lineJoinStyle = .round
        p.lineCapStyle = .round
        p.lineWidth = rect.width * 0.095
        return p
    }

    static func openingSymbol(center: CGPoint) -> CALayer {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: 36, height: 36)
        shape.position = center
        let p = path(in: shape.bounds)
        shape.path = p.cgPath
        shape.setAffineTransform(.init(scaleX: 1, y: -1))
        shape.strokeColor = NSColor.systemCyan.blended(withFraction: 0.26, of: .white)?.cgColor
        shape.fillColor = nil
        shape.lineCap = .round
        shape.lineJoin = .round
        shape.lineWidth = p.lineWidth
        return shape
    }

    static let x: NSImage = {
        let mark = NSImage(size: .init(width: 16, height: 16), flipped: true) { rect in
            let p = path(in: rect)
            NSColor.black.setStroke()
            p.stroke()
            return true
        }
        mark.isTemplate = true
        mark.accessibilityDescription = "X"
        return mark
    }()
}

struct FeedPanel: View {
    let tool: FloatTool
    @State private var entry = ""
    @FocusState private var focused: Bool
    @AppStorage("feeds.filter") private var filter = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(FeedsTool.sites().prefix(5), id: \.self) { site in
                    Button { AppModel.shared.folder.close(); tool.showFeed(site) } label: {
                        VStack(spacing: 5) {
                            SiteMark(site: site, size: 18).frame(height: 20)
                            Text(site.name).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 9).background(.primary.opacity(0.07), in: .rect(cornerRadius: 12))
                    }.buttonStyle(PressableStyle())
                }
            }
            HStack {
                TextField("Paste a site or search the web", text: $entry)
                    .textFieldStyle(.roundedBorder).focused($focused).onSubmit(open)
                Button("Open", action: open).disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            let saved = tool.sitePages
            if !saved.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(saved, id: \.self) { b in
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
        .padding(14).panelFrame()
        .onAppear { focused = true }
        .animation(Motion.layout, value: tool.state.windows.map(\.id))
    }

    private func open() { if tool.open(entry, kind: .web) { entry = "" } }
}

private struct FeedSettings: View {
    @AppStorage(Pref.feedSites) private var saved = ""
    @AppStorage(Pref.feedsShow) private var show = true
    @AppStorage("feeds.filter") private var filter = false
    @AppStorage("feeds.exclusions") private var words = ""
    @AppStorage("feeds.reposts") private var reposts = false
    var body: some View {
        Form {
            Section {
                LabeledContent("Choose and arrange sites") { Button("Open Quick View") { AppModel.shared.notch.select("feeds") } }
                Toggle("Show Quick View", isOn: $show)
                LabeledContent("Show or hide " + (FeedsTool.sites(saved).first ?? .youtube).name) { ShortcutRecorder(key: Pref.shortcutX) }
                Note("The shortcut opens the first site in your list. Each site remembers its size and position, and you stay signed in. Sites open only when you do.")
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
                    Image(nsImage: FeedMark.x).resizable().frame(width: 36, height: 36)
                        .foregroundStyle(Color.cyan.mix(with: .white, by: 0.26).gradient)
                        .accessibilityHidden(true)
                        .scaleEffect(shown || !Motion.moves ? 1 : 0.84)
                    Text("Sign in to X").font(.title2.bold())
                    Text("For a floating timeline, use your X email, username or phone on the next screen.")
                        .foregroundStyle(.secondary)
                    Button { c.openXLogin() } label: {
                        Label("Continue in Nook", systemImage: "arrow.right")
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
