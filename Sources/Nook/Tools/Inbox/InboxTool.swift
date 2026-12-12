import AppKit
import NookCore
import SwiftUI

final class InboxTool: NookTool {
    let id = "inbox"
    let name = "Inbox"
    let symbol = "tray.full.fill"
    var tint: Color { .blue }
    var showsTile: Bool { Pref.bool(Pref.inboxShow) }
    var hasPanel: Bool { true }
    func panel() -> AnyView { AnyView(InboxPanel()) }
    func settings() -> AnyView { AnyView(InboxSettings()) }
    func perform(_ cmd: NookCommand) { AppModel.shared.folder.open(select: id) }
    func cli(_ cmd: NookCommand) -> CLIResult {
        ["", "open"].contains(cmd.action) ? .forward("Opened Inbox.") : .failure("Usage: nook inbox open")
    }
    var cliUsage: [String] { ["nook inbox open                          show Mail and feed shortcuts"] }
}

private struct InboxSettings: View {
    @AppStorage(Pref.inboxShow) var show = true
    var body: some View {
        Form {
            Toggle("Show Inbox in the folder", isOn: $show)
            Section("Recent messages") {
                Note("Choose Check Mail to read the eight newest headers from accounts set up in Apple Mail. The first time, macOS may ask for Automation access. Stream alerts looks for live announcements in up to 40 recent subjects. Message bodies stay in Mail. Nook clears previews when you close Inbox.")
            }
            Section("Web accounts") {
                Note("Web feeds open in Float. If a site requires a browser for sign-in, choose Open in Browser from its menu. For Gmail previews, add the account in Apple Mail.")
            }
        }
    }
}

enum MailReader {
    // JXA reads selected properties only. No message content is interpolated into a script.
    nonisolated static let script = #"""
    function headers(messages, streams) {
      const items = [];
      const count = Math.min(streams ? 40 : 8, messages.length);
      for (let i=0; i<count && items.length<8; i++) {
        const m = messages[i];
        const subject = m.subject() || '';
        if (streams && !/\b(is (now )?live|just went live|going live|live now|livestream|live stream|streaming now|premieres? (soon|now)|started streaming)\b/i.test(subject)) continue;
        const date = m.dateReceived();
        const label = date.toDateString() === new Date().toDateString()
          ? date.toLocaleTimeString([], {hour:'2-digit',minute:'2-digit'})
          : date.toLocaleDateString();
        let messageID = '';
        try { messageID = m.messageId() || ''; } catch (_) {}
        items.push([m.sender() || '', subject, label, !m.readStatus(), messageID]);
      }
      return JSON.stringify(items);
    }
    """#
    nonisolated static func fetch(streams: Bool) throws -> [MailHeader] {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script + "\nheaders(Application('Mail').inbox.messages, \(streams))"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadNoPermission) }
        return try MailHeader.parse(data)
    }
}

private struct InboxPanel: View {
    @State private var messages: [MailHeader]?
    @State private var loading = false
    @State private var failed = false
    @State private var job: Task<Void, Never>?
    @State private var unreadOnly = false
    @State private var streams = false
    private let feeds = [
        ("Gmail", "envelope", "https://mail.google.com/mail/u/0/#inbox"),
        ("X alerts", "bell", "https://x.com/notifications"),
        ("YouTube subscriptions", "play.rectangle", "https://www.youtube.com/feed/subscriptions"),
        ("Twitch live", "dot.radiowaves.left.and.right", "https://www.twitch.tv/directory/following/live")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Apple Mail", systemImage: "envelope.fill").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button(messages == nil ? "Check Mail" : "Refresh", action: refresh)
                    .buttonStyle(ChipStyle()).disabled(loading)
                Button { open(nil) } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.plain).help("Open Apple Mail").accessibilityLabel("Open Apple Mail")
            }
            Picker("Mail preview", selection: $streams) {
                Text("Recent mail").tag(false)
                Text("Stream alerts").tag(true)
            }.pickerStyle(.segmented).labelsHidden().disabled(loading)
                .onChange(of: streams) { messages = nil; failed = false; unreadOnly = false }
            if failed {
                Note("Couldn’t read Mail. Check that your account is in Apple Mail and allow Nook in System Settings → Privacy & Security → Automation.")
            } else if let messages {
                Toggle("Unread only", isOn: $unreadOnly).toggleStyle(.checkbox).font(.caption)
                let rows = messages.filter { !unreadOnly || $0.unread }
                if rows.isEmpty {
                    Note(unreadOnly ? "No unread messages in these results." :
                        (streams ? "No live announcements found in the last 40 subjects." : "Your inbox is empty."))
                }
                else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(rows.indices, id: \.self) { index in
                                let message = rows[index]
                                Button { open(message.messageID) } label: {
                                    HStack(spacing: 7) {
                                        Circle().fill(message.unread ? Color.accentColor : .clear).frame(width: 7)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack {
                                                Text(message.sender).fontWeight(message.unread ? .semibold : .regular)
                                                Spacer(minLength: 6)
                                                Text(message.date).font(.caption2).foregroundStyle(.secondary).fixedSize()
                                            }
                                            Text(message.subject).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .lineLimit(1).padding(.vertical, 5).contentShape(.rect)
                                }.buttonStyle(PressableStyle())
                            }
                        }
                    }.frame(height: CGFloat(min(rows.count, 4)) * 44)
                }
            } else {
                Note(streams ? "Check Mail looks for live announcements in up to 40 recent email subjects. Enable email alerts on the channels you follow." :
                    "Check the latest eight messages, including Gmail accounts in Mail. Only headers are shown.")
            }
            Divider()
            Text("Feeds and notifications").font(.subheadline.bold())
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], alignment: .leading, spacing: 7) {
                ForEach(feeds, id: \.2) { title, icon, url in
                    Button { float(url) } label: {
                        Label(title, systemImage: icon).lineLimit(1).minimumScaleFactor(0.82)
                            .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8).background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
                    }.buttonStyle(PressableStyle()).contextMenu {
                        Button("Open in Float") { float(url) }
                        Button("Open in Browser") { if let link = URL(string: url) { NSWorkspace.shared.open(link) } }
                    }
                }
            }
        }
        .padding(14).frame(width: FolderView.panelWidth)
        .animation(Motion.layout, value: messages?.count)
        .onDisappear { job?.cancel(); messages = nil; loading = false }
    }

    private func refresh() {
        loading = true
        failed = false
        let streamMode = streams
        job = Task {
            let result = await Task.detached(priority: .userInitiated) { try MailReader.fetch(streams: streamMode) }.result
            guard !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let rows): messages = rows
            case .failure: failed = true
            }
        }
    }
    private func open(_ id: String?) {
        if let id, !id.isEmpty, let escaped = ("<" + id + ">").addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "message://" + escaped), NSWorkspace.shared.open(url) { return }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }
    private func float(_ link: String) {
        (AppModel.shared.tool("float") as? FloatTool)?.open(link, kind: .web)
    }
}
