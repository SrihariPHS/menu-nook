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
    @AppStorage(Pref.inboxShow) var show = true
    var body: some View {
        Form {
            Toggle("Show Inbox in the folder", isOn: $show)
            Section("Recent messages") {
                Note("Choose Check Mail to read the eight newest headers from accounts set up in Apple Mail. The first time, macOS may ask for Automation access. Stream alerts looks for live announcements in up to 40 recent subjects. Message bodies stay in Mail. Nook keeps these previews in memory for ten minutes at most and never writes them to disk. Once allowed, opening Inbox refreshes them if Mail is already open.")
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
