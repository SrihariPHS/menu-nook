import AppKit
import NookCore
import SwiftUI

/// Mail's newest headers, held in memory only, for ten minutes. Nook never starts Mail by itself.
@Observable
final class MailBox {
    static let shared = MailBox()
    private(set) var rows: [MailHeader]?
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private var fetched = Date.distantPast
    @ObservationIgnored private var streams = false
    private static let bundle = "com.apple.mail"
    var mailOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).isEmpty }

    /// `asked`: you pressed the button, so macOS may ask for permission and Mail may open.
    func load(streams wanted: Bool, asked: Bool = false) {
        let stale = Date.now.timeIntervalSince(fetched) > 120 || wanted != streams
        if wanted != streams || Date.now.timeIntervalSince(fetched) > 600 { rows = nil }
        guard !loading, asked || (stale && mailOpen && Pref.bool(Pref.inboxAllowed)) else { return }
        (loading, failed, streams) = (true, false, wanted)
        Task {
            let result = await Task.detached(priority: .userInitiated) { try MailReader.fetch(streams: wanted) }.result
            loading = false
            switch result {
            case .success(let found):
                fetched = .now
                UserDefaults.standard.set(true, forKey: Pref.inboxAllowed)
                withAnimation(Motion.page) { rows = found }
            case .failure: failed = true
            }
        }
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
    @State private var show = Show?.some(.all)
    private var box: MailBox { .shared }
    enum Show: Hashable { case all, unread, live }

    private static let places: [(title: String, symbol: String, url: String)] = [
        ("Gmail", "envelope.fill", "https://mail.google.com/mail/u/0/#inbox"),
        ("X alerts", "bell.fill", "https://x.com/notifications"),
        ("YouTube", "play.rectangle.fill", "https://www.youtube.com/feed/subscriptions"),
        ("Twitch live", "dot.radiowaves.left.and.right", "https://www.twitch.tv/directory/following/live")
    ]

    var body: some View {
        let rows = (box.rows ?? []).filter { show != .unread || $0.unread }
        HStack(spacing: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    LensPicker(options: [(Show.all, "New"), (.unread, "Unread"), (.live, "Going live")], selection: $show)
                    HoodButton(title: "Check now", symbol: "arrow.clockwise") { box.load(streams: show == .live, asked: true) }
                        .opacity(box.loading ? 0.4 : 1).disabled(box.loading)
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
        .onAppear { box.load(streams: false) }
        .onChange(of: show) { old, new in if (old == .live) != (new == .live) { box.load(streams: new == .live) } }
    }

    private var empty: some View {
        VStack(spacing: 9) {
            Image(systemName: box.failed ? "lock.fill" : "envelope.open.fill").font(.system(size: 26))
                .symbolEffect(.pulse, isActive: box.loading && Motion.moves)
            Text(box.loading ? "Getting your mail…" : box.failed ? "Nook isn’t allowed to read Mail" : box.rows == nil ? "Show new mail here" : show == .unread ? "No unread mail" : show == .live ? "No one is going live" : "No new mail")
                .font(.system(size: 14.5, weight: .semibold))
            if !box.loading, box.rows == nil || box.failed {
                Text(box.failed ? "Allow Nook under System Settings → Privacy & Security → Automation." : "Nook reads the eight newest senders and subjects from Apple Mail. Messages stay in Mail.")
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).multilineTextAlignment(.center).frame(width: 300)
                HoodButton(title: box.failed ? "Try again" : "Check Mail", symbol: "envelope.fill", filled: true, label: true) { box.load(streams: show == .live, asked: true) }
            }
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
