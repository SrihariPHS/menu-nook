import AppKit
import NookCore
import SwiftUI

/// Mail's newest headers, held in memory only, for ten minutes. Nook never starts Mail by itself.
@Observable
final class MailBox {
    static let shared = MailBox()
    nonisolated enum Show: Hashable { case all, unread, live }

    private struct Found { var rows: [MailHeader], at: Date }
    private var found: [Show: Found] = [:]
    /// What is being asked of Mail, and why the last try failed. Each list keeps its own, so an
    /// answer that arrives late never lands under another heading.
    private var asking: Set<Show> = []
    private var problems: [Show: MailReader.Problem] = [:]
    @ObservationIgnored private var forget: DispatchWorkItem?
    #if PORT
    static let bundle = "com.microsoft.Outlook", app = "Outlook"
    #else
    static let bundle = "com.apple.mail", app = "Mail"
    #endif
    var mailOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).isEmpty }

    func rows(_ show: Show) -> [MailHeader]? { found[show]?.rows }
    func checked(_ show: Show) -> Date? { found[show]?.at }
    func loading(_ show: Show) -> Bool { asking.contains(show) }
    func problem(_ show: Show) -> MailReader.Problem? { problems[show] }

    /// `asked`: you pressed the button, so macOS may ask for permission and Mail may open.
    func load(_ show: Show, asked: Bool = false) {
        let stale = found[show].map { Date.now.timeIntervalSince($0.at) > 120 } ?? true
        guard !asking.contains(show), asked || (stale && mailOpen && Pref.bool(Pref.inboxAllowed)) else { return }
        asking.insert(show)
        problems[show] = nil
        Task {
            let live = show == .live, unread = show == .unread
            #if PORT
            let result = await MailReader.fetch(streams: live, unread: unread)
            #else
            let result = await Task.detached(priority: .userInitiated) { try MailReader.fetch(streams: live, unread: unread) }.result
            #endif
            asking.remove(show)
            switch result {
            case .success(let rows):
                UserDefaults.standard.set(true, forKey: Pref.inboxAllowed)
                withAnimation(Motion.page) { found[show] = Found(rows: rows, at: .now) }
                forgetLater()
            case .failure(let error): problems[show] = error as? MailReader.Problem ?? .other
            }
        }
    }

    /// Ten minutes after the last answer, all of it goes, whether or not the page is open.
    private func forgetLater() {
        forget?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.found = [:] }
        forget = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 600, execute: work)
    }

    static func link(_ id: String?) -> URL? {
        #if PORT
        // Outlook has no links to a message.
        return nil
        #else
        guard let id, !id.isEmpty, let escaped = ("<" + id + ">").addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "message://" + escaped)
        #endif
    }
    static func open(_ id: String?) {
        #if PORT
        if let id, Windows.call("mail.open", ["id": id]) as? Bool == true { return AppModel.shared.notch.hide() }
        #endif
        if let url = link(id), NSWorkspace.shared.open(url) { return AppModel.shared.notch.hide() }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        AppModel.shared.notch.hide()
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// Who wrote, and writing back. Chats and Mail share one shape: what's new on the left, and the apps
/// and sites it came from, with how many are waiting, on the right.
struct InboxPage: View {
    @AppStorage(Pref.inboxTab) private var tab = "mail"
    @State private var show = MailBox.Show?.some(.all)
    private enum Tab: Hashable { case chats, mail }

    var body: some View {
        let badges = Badges.shared
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                // What came in first; writing to someone is the second thing.
                LensPicker(options: [(Tab.mail, "Mail"), (.chats, badges.chats > 0 ? "Chats  \(badges.chats)" : "Chats")], selection: Binding(get: { tab == "chats" ? .chats : .mail }, set: { tab = $0 == .mail ? "mail" : "chats" }))
                    .frame(width: 196)
                Spacer(minLength: 0)
                if tab != "chats" { MailTools(show: $show).transition(.blurFade) }
            }
            .frame(height: 36)
            Group { if tab != "chats" { MailPane(show: show ?? .all) } else { ChatsPane() } }.transition(.blurFade)
        }
        .frame(width: 660)
        .animation(Motion.page, value: tab)
        .onAppear { badges.look() }
    }
}

private struct MailTools: View {
    @Binding var show: MailBox.Show?
    private var box: MailBox { .shared }
    var body: some View {
        let tab = show ?? .all
        HStack(spacing: 8) {
            LensPicker(options: [(MailBox.Show.all, "New"), (.unread, "Unread"), (.live, "Going live")], selection: $show).frame(width: 268)
            HoodButton(title: box.checked(tab).map { "Check now. Last checked at " + Fmt.time($0) } ?? "Check now", symbol: "arrow.clockwise") { box.load(tab, asked: true) }
                .opacity(box.loading(tab) ? 0.4 : 1).disabled(box.loading(tab))
        }
    }
}

private struct MailPane: View {
    let show: MailBox.Show
    private var box: MailBox { .shared }
    private var tab: MailBox.Show { show }

    private static let places: [(title: String, brand: Brand, url: String)] = [
        ("Gmail", .gmail, "https://mail.google.com/mail/u/0/#inbox"),
        ("X alerts", .x, "https://x.com/notifications"),
        ("YouTube", .youtube, "https://www.youtube.com/feed/subscriptions"),
        ("Twitch live", .twitch, "https://www.twitch.tv/directory/following/live")
    ]

    var body: some View {
        let rows = box.rows(tab) ?? []
        HStack(spacing: 12) {
            Group {
                if !rows.isEmpty {
                    ScrollView {
                        VStack(spacing: 2) { ForEach(Array(rows.enumerated()), id: \.offset) { MailRow(message: $0.element) } }.padding(6)
                    }
                    .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).rounded(20)
                    .transition(.blurFade)
                } else { empty.transition(.blurFade) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .well(radius: 20)
            VStack(spacing: 8) {
                if let icon = AppArt.icon(MailBox.bundle) {
                    PlaceTile(title: MailBox.app, count: Badges.shared.apps[MailBox.bundle]) { ArtIcon(image: icon, size: 24) } action: { MailBox.open(nil) }
                }
                ForEach(Self.places, id: \.url) { place in
                    PlaceTile(title: place.title, count: nil) { BrandMark(brand: place.brand, size: 16) } action: {
                        let from = AppModel.shared.notch.anchor
                        AppModel.shared.notch.hide()
                        (AppModel.shared.tool("float") as? FloatTool)?.open(place.url, kind: .web, from: from)
                    }
                    .contextMenu { Button("Open in \(AppArt.browserName)") { if let url = URL(string: place.url) { AppModel.shared.notch.hide(); NSWorkspace.shared.open(url) } } }
                }
            }
            .frame(width: 154)
        }
        .frame(height: 286)
        .animation(Motion.page, value: show)
        .onAppear { box.load(tab) }
        .onChange(of: show) { box.load(tab) }
    }

    private var empty: some View {
        let problem = box.problem(tab), loading = box.loading(tab), asked = box.rows(tab) != nil
        return VStack(spacing: 9) {
            Glyph(problem == .denied ? "lock.fill" : problem != nil ? "exclamationmark.circle.fill" : "envelope.open.fill").font(.system(size: 26))
                .symbolEffect(.pulse, isActive: loading && Motion.moves)
            Text(loading ? "Getting your mail…" : problem.map(Self.title) ?? (!asked ? "Show new mail here" : tab == .unread ? "No unread mail" : tab == .live ? "No one is going live" : "No new mail"))
                .font(.system(size: 14.5, weight: .semibold))
            if !loading, !asked || problem != nil {
                Text(problem.map(Self.advice) ?? "Nook reads senders and subjects from Apple Mail. Messages stay in Mail.")
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).multilineTextAlignment(.center).frame(width: 300)
                HoodButton(title: problem == nil ? "Check Mail" : "Try again", symbol: problem == nil ? "envelope.fill" : "arrow.clockwise", filled: true, label: true) { box.load(tab, asked: true) }
            } else if !loading, tab == .live {
                Text("Nook looked through the subjects of your 40 newest emails.").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            }
        }
    }

    private static func title(_ problem: MailReader.Problem) -> String {
        switch problem {
        case .denied: "Nook isn’t allowed to read Mail"
        case .slow: "Mail isn’t answering"
        case .other: "Couldn’t get your mail"
        case .missing: "Classic Outlook isn’t here"
        }
    }
    private static func advice(_ problem: MailReader.Problem) -> String {
        switch problem {
        case .denied: "Allow Nook under System Settings → Privacy & Security → Automation."
        case .slow: "It may be busy or asking you something. Open Mail, then try again."
        case .other: "Open Mail and check that your account is set up there, then try again."
        case .missing: "Nook can only read new mail from classic Outlook. Other mail opens in a window from the list beside this."
        }
    }
}

private struct MailRow: View {
    let message: MailHeader
    @State private var over = false

    private var name: String { message.sender.split(separator: "<").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } ?? message.sender }

    var body: some View {
        Press { MailBox.open(message.messageID) } label: {
            HStack(spacing: 10) {
                Face(name: name, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(name).font(.system(size: 12.5, weight: message.unread ? .bold : .medium))
                        if message.unread { Circle().fill(.blue.mix(with: .white, by: 0.2)).frame(width: 6, height: 6) }
                        Spacer(minLength: 4)
                        Text(message.date).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.55)).fixedSize()
                    }
                    Text(message.subject).font(.system(size: 11.5)).foregroundStyle(.white.opacity(message.unread ? 0.86 : 0.6))
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 8).frame(height: 44)
            .background(.white.opacity(over ? 0.1 : 0), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98))
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .contextMenu {
            Button("Open in Mail") { MailBox.open(message.messageID) }
            Button("Copy the subject") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(message.subject, forType: .string) }
            Divider()
            Button("Remind me about this…") { Remind.about(PlanAbout(title: "Reply to \(name): \(message.subject)", url: MailBox.link(message.messageID)?.absoluteString, bundle: MailBox.bundle, app: MailBox.app)) }
        }
        .privacySensitive()
    }
}

/// An app or a site, with how many are waiting there.
struct PlaceTile<Icon: View>: View {
    let title: String, count: Int?
    var help = ""
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Press(action: action) {
            HStack(spacing: 9) {
                icon().foregroundStyle(.white.opacity(0.94)).frame(width: 24, height: 24)
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let count { CountPill(count: count).transition(.blurFade) }
            }
            .padding(.horizontal, 11).frame(maxHeight: .infinity)
            .well(radius: 17, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.95))
        .notchHover { over = $0 }
        .help(help)
        .accessibilityLabel(count.map { "\(title), \($0) unread" } ?? title)
    }
}

struct CountPill: View {
    let count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(.black)
            .padding(.horizontal, 6).frame(minWidth: 18).frame(height: 18).background(.white.opacity(0.94), in: .capsule)
            .contentTransition(.numericText())
    }
}

/// A person, always in their own colour.
struct Face: View {
    let name: String, size: CGFloat
    var body: some View {
        let words = name.split(separator: " "), letters = words.prefix(2).compactMap(\.first).filter(\.isLetter)
        let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        Group {
            if letters.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.42, weight: .semibold)) }
            else { Text(String(letters).uppercased()).font(.system(size: size * (letters.count > 1 ? 0.36 : 0.44), weight: .semibold)) }
        }
        .foregroundStyle(.white).frame(width: size, height: size)
        .background(Color(hue: hue, saturation: 0.5, brightness: 0.62), in: .circle)
        .accessibilityHidden(true)
    }
}
