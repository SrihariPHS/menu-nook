import AppKit
import NookCore
import SwiftUI

final class InboxTool: NookTool {
    let id = "inbox"
    let name = "Inbox"
    let symbol = "envelope"
    var tint: Color { .blue }
    var showsTile: Bool { Pref.bool(Pref.inboxShow) }
    var hasPanel: Bool { true }
    func panel() -> AnyView { AnyView(InboxPage().padding(14)) }
    func settings() -> AnyView { AnyView(InboxSettings()) }
    func perform(_ cmd: NookCommand) { AppModel.shared.folder.open(select: id) }
    func cli(_ cmd: NookCommand) -> CLIResult {
        ["", "open"].contains(cmd.action) ? .forward("Opened Inbox.") : .failure("Usage: nook inbox open")
    }
    var cliUsage: [String] { ["nook inbox open                          show Mail and feed shortcuts"] }
}

private struct InboxSettings: View {
    var body: some View {
        Form {
            Section("Recent messages") {
                Note("Choose Check Mail to read the eight newest senders and subjects from accounts set up in Apple Mail, or the eight newest unread ones. The first time, macOS may ask for Automation access. Stream alerts looks for live announcements in up to 40 recent subjects. Message bodies stay in Mail. Nook keeps these previews in memory for ten minutes at most and never writes them to disk. Once allowed, opening Inbox refreshes them if Mail is already open.")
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
    function headers(inbox, streams, unread) {
      const items = [];
      // Asked of Mail itself, so an older unread message is found however much has come since.
      const messages = unread ? inbox.messages.whose({readStatus: false})() : inbox.messages;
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
    enum Problem: Error { case denied, slow, other }

    nonisolated static func fetch(streams: Bool, unread: Bool) throws -> [MailHeader] {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script + "\nheaders(Application('Mail').inbox, \(streams), \(unread))"]
        let pipe = Pipe(), errors = Pipe()
        process.standardOutput = pipe
        process.standardError = errors
        try process.run()
        // Mail can stop answering. The first time, macOS also waits here for you to allow it.
        let stop = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        stop.cancel()
        if process.terminationReason == .uncaughtSignal { throw Problem.slow }
        // -1743: not allowed to send it anything. -1712: it didn't answer.
        guard process.terminationStatus == 0 else { throw said.contains("-1743") ? Problem.denied : said.contains("-1712") ? Problem.slow : Problem.other }
        return try MailHeader.parse(data)
    }
}
