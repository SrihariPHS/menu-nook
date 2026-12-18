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
    private static let bundle = "com.apple.mail"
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
            let result = await Task.detached(priority: .userInitiated) { try MailReader.fetch(streams: live, unread: unread) }.result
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

    static func open(_ id: String?) {
        if let id, !id.isEmpty, let escaped = ("<" + id + ">").addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "message://" + escaped), NSWorkspace.shared.open(url) { return AppModel.shared.notch.hide() }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        AppModel.shared.notch.hide()
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// Who wrote, at a glance, with the places that notify you elsewhere down the side.
struct InboxPage: View {
    @State private var show = MailBox.Show?.some(.all)
    private var box: MailBox { .shared }
    private typealias Show = MailBox.Show
    private var tab: MailBox.Show { show ?? .all }

    private static let places: [(title: String, symbol: String, url: String)] = [
        ("Gmail", "envelope.fill", "https://mail.google.com/mail/u/0/#inbox"),
        ("X alerts", "bell.fill", "https://x.com/notifications"),
        ("YouTube", "play.rectangle.fill", "https://www.youtube.com/feed/subscriptions"),
        ("Twitch live", "dot.radiowaves.left.and.right", "https://www.twitch.tv/directory/following/live")
    ]

    var body: some View {
        let rows = box.rows(tab) ?? []
        HStack(spacing: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    LensPicker(options: [(Show.all, "New"), (.unread, "Unread"), (.live, "Going live")], selection: $show)
                    HoodButton(title: box.checked(tab).map { "Check now. Last checked at " + Fmt.time($0) } ?? "Check now", symbol: "arrow.clockwise") { box.load(tab, asked: true) }
                        .opacity(box.loading(tab) ? 0.4 : 1).disabled(box.loading(tab))
                    HoodButton(title: "Open Mail", symbol: "arrow.up.right") { MailBox.open(nil) }
                }
                Group {
                    if !rows.isEmpty {
                        ScrollView {
                            VStack(spacing: 2) { ForEach(Array(rows.enumerated()), id: \.offset) { MailRow(message: $0.element) } }.padding(6)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .transition(.blurFade)
                    } else { empty.transition(.blurFade) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .well(radius: 20)
            }
            VStack(spacing: 8) {
                ForEach(Self.places, id: \.url) { place in
                    PlaceTile(title: place.title, symbol: place.symbol) {
                        let from = AppModel.shared.notch.anchor
                        AppModel.shared.notch.hide()
                        (AppModel.shared.tool("float") as? FloatTool)?.open(place.url, kind: .web, from: from)
                    }
                    .contextMenu { Button("Open in Browser") { if let url = URL(string: place.url) { NSWorkspace.shared.open(url) } } }
                }
            }
            .frame(width: 148)
        }
        .frame(width: 640, height: 262)
        .animation(Motion.page, value: show)
        .onAppear { box.load(tab) }
        .onChange(of: show) { box.load(tab) }
    }

    private var empty: some View {
        let problem = box.problem(tab), loading = box.loading(tab), asked = box.rows(tab) != nil
        return VStack(spacing: 9) {
            Image(systemName: problem == .denied ? "lock.fill" : problem != nil ? "exclamationmark.circle.fill" : "envelope.open.fill").font(.system(size: 26))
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
        }
    }
    private static func advice(_ problem: MailReader.Problem) -> String {
        switch problem {
        case .denied: "Allow Nook under System Settings → Privacy & Security → Automation."
        case .slow: "It may be busy or asking you something. Open Mail, then try again."
        case .other: "Open Mail and check that your account is set up there, then try again."
        }
    }
}

private struct MailRow: View {
    let message: MailHeader
    @State private var over = false

    private var name: String { message.sender.split(separator: "<").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } ?? message.sender }
    /// The same person is always the same colour.
    private var tint: Color { Color(hue: Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360, saturation: 0.55, brightness: 0.78) }

    var body: some View {
        Button { MailBox.open(message.messageID) } label: {
            HStack(spacing: 10) {
                Text(name.prefix(1).uppercased()).font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30).background(tint, in: .circle)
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
        .privacySensitive()
    }
}

private struct PlaceTile: View {
    let title: String, symbol: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).frame(width: 22)
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(maxHeight: .infinity)
            .well(radius: 17, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.95))
        .notchHover { over = $0 }
    }
}
