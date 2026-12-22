import AppKit
import NookCore
import SwiftUI

final class InboxTool: NookTool {
    let id = "inbox"
    let name = "Inbox"
    let symbol = "envelope"
    var tint: Color { .blue }
    var showsTile: Bool { Pref.bool(Pref.inboxShow) }
    func panel() -> AnyView { AnyView(InboxPage().padding(14)) }
    func settings() -> AnyView { AnyView(InboxSettings()) }
    func start() { Chats.shared.start() }
    func willTerminate() { Chats.shared.willTerminate() }
    var badge: String? { Badges.shared.chats > 0 ? "\(Badges.shared.chats)" : nil }

    func perform(_ cmd: NookCommand) {
        let d = UserDefaults.standard, chats = Chats.shared
        switch cmd.action.lowercased() {
        case "write":
            guard let first = cmd.args.first else { return }
            if let id = UUID(uuidString: first) { return chats.write(to: id, cmd.args.dropFirst().joined(separator: " ")) }
            if let hit = People.find(cmd.args.joined(separator: " "), in: chats.people) { chats.write(to: hit.person.id, hit.text) }
        case "add":
            guard cmd.args.count >= 3, let service = MessageService(rawValue: cmd.args[1]) else { return }
            _ = chats.add(cmd.args[0], service, cmd.args[2...].joined(separator: " "))
        case "mail", "chats":
            d.set(cmd.action.lowercased(), forKey: Pref.inboxTab)
            AppModel.shared.notch.reveal(id)
        default: AppModel.shared.notch.reveal(id)
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let people = Chats.saved()
        switch cmd.action.lowercased() {
        case "", "open", "mail", "chats": return .forward("Opened Inbox.")
        case "people", "list":
            if cmd.json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return .output(String(decoding: (try? encoder.encode(people.filter(\.kept))) ?? Data("[]".utf8), as: UTF8.self))
            }
            return .output(people.filter(\.kept).isEmpty ? "No people yet. Add one: nook inbox add Mum whatsapp \"+61 400 000 000\"" : people.filter(\.kept).map { "\($0.name)  \($0.service.name)  \($0.handle)\($0.hasDraft ? "  (unfinished message)" : "")" }.joined(separator: "\n"))
        case "unread":
            Badges.shared.look()
            let counts = Badges.shared.apps
            if cmd.json { return .output(String(decoding: (try? JSONSerialization.data(withJSONObject: counts, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8), as: UTF8.self)) }
            return .output(counts.isEmpty ? "Nothing unread in the apps that are open." : counts.sorted { $0.key < $1.key }.map { "\($0.value)  \(NSRunningApplication.runningApplications(withBundleIdentifier: $0.key).first?.localizedName ?? $0.key)" }.joined(separator: "\n"))
        case "write":
            guard let hit = People.find(cmd.args.joined(separator: " "), in: people) else { return .failure("Nobody by that name. See: nook inbox people") }
            return .forward("Ready to write to \(hit.person.name). Nothing is sent until you send it.", NookCommand(tool: id, action: "write", args: [hit.person.id.uuidString] + (hit.text.isEmpty ? [] : [hit.text])))
        case "add":
            guard cmd.args.count >= 3, let service = MessageService(rawValue: cmd.args[1].lowercased()) else { return .failure("Usage: nook inbox add <name> \(MessageService.allCases.map(\.rawValue).joined(separator: "|")) <number, username, email or link>") }
            let raw = cmd.args[2...].joined(separator: " ")
            guard let handle = People.handle(raw, on: service, region: Locale.current.region?.identifier) else { return .failure("\(service.name) needs: \(service.asks.lowercased()).") }
            return .forward("Added \(cmd.args[0]): \(service.name), \(handle)", NookCommand(tool: id, action: "add", args: [cmd.args[0], service.rawValue, handle]))
        default: return .failure("Usage: nook inbox [open|chats|mail|people|unread|write <name> <text>|add <name> <app> <number>]")
        }
    }
    var cliUsage: [String] {
        ["nook inbox [mail|chats]                   open Inbox: new mail first, or the people you write to",
         "nook inbox people|unread [--json]         people you write to; unread counts from open apps",
         "nook inbox write <name> [text]            get a message ready (it isn't sent until you send it)",
         "nook inbox add <name> <app> <number>      add a person: messages, whatsapp, telegram, messenger, instagram, teams, email, link"]
    }
}

private struct InboxSettings: View {
    @AppStorage(Pref.chatHistory) private var reads = false
    @AppStorage(Pref.chatDirect) private var direct = false
    private var history: ChatHistory { .shared }
    var body: some View {
        Form {
            #if !PORT
            Section("Messages on this Mac") {
                Toggle("Show my newest conversations", isOn: $reads)
                    .onChange(of: reads) { history.settingChanged(); if reads { history.askForNames() } }
                if reads, history.locked { LabeledContent("Nook needs Full Disk Access") { Button("Open System Settings") { ChatHistory.openAccess() } } }
                Note("Nook reads the newest conversations straight from Messages on this Mac, only while Inbox is open. Nothing is copied or sent anywhere. macOS asks you to allow it under Full Disk Access, which also lets Nook read other files; leave this off if you’d rather not.")
                Toggle("Send without opening Messages", isOn: $direct)
                Note("Off: Messages opens with your words ready and you press Send. On: Send in Nook sends it. macOS asks once.")
            }
            #endif
            Section("Other apps") {
                Note("WhatsApp, Telegram and Teams open the right chat with your words in it. Instagram and Messenger open the right chat with your words copied, ready to paste. They don’t let other apps read your messages or send for you, so you press Send there.")
                Note("Unread counts are the numbers on apps’ Dock icons, read when you open the notch. An app has to be open to have one. Instagram and Messenger show the count from when you last looked.")
            }
            Section("Mail") {
                Note("Press Check Mail to see the newest senders and subjects from Apple Mail. The first time, macOS asks. Message text stays in Mail. Nook keeps the list in memory for ten minutes and never saves it. For Gmail, add the account in Apple Mail.")
            }
        }
        .onAppear { if reads { history.load() } }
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
    enum Problem: Error { case denied, slow, other, missing }

    #if PORT
    /// Windows' own mail apps tell nobody what they have. Classic Outlook does.
    static func fetch(streams: Bool, unread: Bool) async -> Result<[MailHeader], Error> {
        let v = await Windows.ask("mail.new", ["live": streams, "unread": unread]) as? [String: Any] ?? [:]
        guard let rows = v.text("rows") else { return .failure(v.text("problem") == "missing" ? Problem.missing : v.text("problem") == "slow" ? .slow : .other) }
        return Result { try MailHeader.parse(Data(rows.utf8)) }
    }
    #else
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
    #endif
}
