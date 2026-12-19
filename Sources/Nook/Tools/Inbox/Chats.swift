import AppKit
import NookCore
import SwiftUI

/// The people you write to, and getting your words to them.
///
/// What each place allows decides what happens. Messages can be sent from here. WhatsApp, Telegram,
/// Teams and Mail open the right chat with your words in it. Instagram and Messenger open the right
/// chat, with your words copied to paste. Nook never says "sent" when it only opened something.
@Observable
final class Chats {
    static let shared = Chats()
    private(set) var people: [Person] = []
    /// Who you're writing to in Inbox.
    var current: UUID?
    /// Why the last one didn't go.
    var problem: String?
    private(set) var sending = false

    var favourites: [Person] { people.filter(\.kept) }
    var writing: Person? { current.flatMap(person) }

    @ObservationIgnored private let store = JSONStore<PeopleState>.appSupport("people")
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    func start() { people = store.load().value?.people ?? [] }
    static func saved() -> [Person] { JSONStore<PeopleState>.appSupport("people").load().value?.people ?? [] }
    func person(_ id: UUID) -> Person? { people.first { $0.id == id } }

    // MARK: People

    /// Returns what's wrong with the handle, or nil once they're kept.
    func add(_ name: String, _ service: MessageService, _ raw: String, editing: UUID? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Add a name." }
        guard let handle = People.handle(raw, on: service, region: Locale.current.region?.identifier) else {
            return switch service {
            case .whatsapp: "That doesn’t look like a phone number."
            case .messages: "Use a phone number or an email address."
            case .teams, .email: "That doesn’t look like an email address."
            case .link: "Copy the link to your chat, then paste it here."
            default: "Use their username, without spaces."
            }
        }
        if let editing, let i = people.firstIndex(where: { $0.id == editing }) {
            (people[i].name, people[i].service, people[i].handle, people[i].kept) = (name, service, handle, true)
            people[i].chat = nil
        } else {
            let new = Person(name: name, service: service, handle: handle)
            withAnimation(Motion.layout) { people.append(new) }
        }
        saveNow()
        return nil
    }
    func remove(_ id: UUID) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        let was = people[i]
        defer {
            AppModel.shared.notch.removed("\(was.name) removed") { [weak self] in
                guard let self, !people.contains(where: { $0.id == id }) else { return }
                people.insert(was, at: min(i, people.count))
                saveNow()
            }
        }
        withAnimation(Motion.layout) { people.removeAll { $0.id == id }; if current == id { current = nil } }
        saveNow()
    }
    func move(_ id: UUID, to slot: Int) {
        let order = Arrange.put(id.uuidString, at: slot, in: favourites.map(\.id.uuidString)), rest = people.filter { !$0.kept }
        let new = order.compactMap { id in people.first { $0.id.uuidString == id } } + rest
        guard new.map(\.id) != people.map(\.id) else { return }
        withAnimation(Motion.layout) { people = new }
        saveNow()
    }
    func keep(_ id: UUID) { change(id, save: true) { $0.kept = true } }

    /// The person for a conversation: one you keep, or one that lasts as long as you're writing.
    func person(for chat: Conversation) -> UUID {
        if let known = people.first(where: { $0.chat == chat.id || ($0.service == .messages && chat.members.count == 1 && People.same($0.handle, chat.members[0])) }) {
            if known.chat != chat.id { change(known.id, save: true) { $0.chat = chat.id } }
            return known.id
        }
        var new = Person(name: chat.name, service: .messages, handle: chat.members.count == 1 ? chat.members[0] : "")
        (new.chat, new.kept) = (chat.id, false)
        people.append(new)
        return new.id
    }

    // MARK: Writing

    func edit(_ id: UUID, _ change: (inout Person) -> Void) { self.change(id, save: false, change) }
    private func change(_ id: UUID, save now: Bool, _ change: (inout Person) -> Void) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        change(&people[i])
        if now { saveNow() } else { saveSoon() }
    }

    /// Something to send, before you've said to whom.
    private(set) var holding: (text: String, files: [URL])?
    func hold(_ text: String, _ files: [URL]) {
        take(text, files)
        UserDefaults.standard.set(true, forKey: Pref.inboxShow)
        UserDefaults.standard.set("chats", forKey: Pref.inboxTab)
        AppModel.shared.notch.select("inbox", focusInput: true)
    }
    func take(_ text: String, _ files: [URL]) {
        tidy()
        (holding, problem, current) = ((text, files), nil, nil)
    }
    func letGo() { withAnimation(Motion.page) { holding = nil } }
    /// Opens on someone, with what you were holding put in.
    func choose(_ id: UUID?) {
        problem = nil
        if let id, let held = holding { holding = nil; return write(to: id, held.text, files: held.files) }
        current = id
        tidy()
    }

    /// Opens Inbox on someone, with words ready. What was already there is never thrown away.
    func write(to id: UUID, _ text: String = "", files: [URL] = []) {
        guard let someone = person(id) else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        edit(id) {
            if !words.isEmpty { $0.draft = $0.draft.isEmpty || $0.draft == words ? words : $0.draft + "\n" + words }
            $0.files += files.map(\.path).filter { !someone.files.contains($0) }
        }
        (problem, current) = (nil, id)
        UserDefaults.standard.set(true, forKey: Pref.inboxShow)
        UserDefaults.standard.set("chats", forKey: Pref.inboxTab)
        AppModel.shared.notch.select("inbox", focusInput: true)
    }

    /// Empty ones nobody kept go when you leave them.
    func tidy() {
        let gone = people.filter { !$0.kept && !$0.hasDraft && $0.handed == nil && $0.id != current }
        if !gone.isEmpty { people.removeAll { p in gone.contains { $0.id == p.id } }; saveSoon() }
    }

    func putBack(_ id: UUID) { change(id, save: true) { if let old = $0.handed { $0.draft = old; $0.handed = nil } } }

    /// What the button says, so you know what will happen before you press it.
    static func verb(_ p: Person) -> String {
        if direct(p) { return "Send" }
        return p.hasDraft && p.service == .messages ? "Review and send" : "Open in \(place(p))"
    }
    /// Straight from here: only Messages can, only if you said so, and not files, which it loses.
    static func direct(_ p: Person) -> Bool { p.service == .messages && p.files.isEmpty && !p.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Pref.bool(Pref.chatDirect) }
    static func place(_ p: Person) -> String { p.service == .link ? (URL(string: p.handle)?.host()?.replacingOccurrences(of: "www.", with: "") ?? "its app") : p.service == .email ? (p.files.isEmpty ? AppArt.name(AppArt.mailer) : nil) ?? "Mail" : p.service.name }
    /// What will happen to the words and files, when it isn't obvious.
    static func note(_ p: Person) -> String? {
        let text = !p.draft.isEmpty, files = !p.files.isEmpty, place = place(p)
        if files, !p.service.carriesFiles { return text && !p.service.carriesText ? "Your message is copied first. Paste it with ⌘V, then come back for the file." : "The file is copied. Paste it there with ⌘V." }
        if text, !p.service.carriesText { return "\(place) opens with your words copied. Paste them with ⌘V." }
        if p.service == .messages, p.handle.isEmpty, p.hasDraft, !direct(p) { return "Messages opens with it copied. Choose the group, then paste with ⌘V." }
        if p.service == .messages, p.hasDraft, !direct(p) { return "You press Send in Messages." }
        if text, p.service.carriesText, p.service != .messages { return "You press Send in \(place)." }
        return nil
    }

    func send(_ id: UUID) {
        guard let p = person(id), !sending else { return }
        let text = p.draft.trimmingCharacters(in: .whitespacesAndNewlines), files = p.files.map { URL(fileURLWithPath: $0) }
        problem = nil
        if let gone = files.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
            problem = "“\(gone.lastPathComponent)” has moved or been deleted. Remove it and try again."
            return
        }
        if Self.direct(p) { return hand(p, text) }
        if p.service.carriesFiles, !files.isEmpty || (p.service == .messages && !text.isEmpty), !p.handle.isEmpty {
            let service = NSSharingService(named: p.service == .email ? .composeEmail : .composeMessage)
            service?.recipients = [p.handle]
            let items: [Any] = (text.isEmpty ? [] : [text]) + files
            guard let service, service.canPerform(withItems: items) else { problem = p.service == .email ? "Set up an account in Mail first." : "Sign in to Messages first."; return }
            service.perform(withItems: items)
            return handedOver(id, text: true, files: true)
        }
        // Copied, for places that take nothing with the link. A group chat in Messages is one.
        let carries = p.service.carriesText && !p.handle.isEmpty
        if !carries, !text.isEmpty { copy([text as NSString]) } else if !files.isEmpty { copy(files.map { $0 as NSURL }) }
        guard visit(p, text: carries ? text : "") else { problem = "Nook couldn’t open \(Self.place(p))."; return }
        handedOver(id, text: true, files: carries || text.isEmpty)
    }

    /// Just their chat, with nothing taken from here.
    func openChat(_ id: UUID) { if let p = person(id), !visit(p, text: "") { problem = "Nook couldn’t open \(Self.place(p))." } }

    private func copy(_ items: [any NSPasteboardWriting]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(items)
    }

    /// The app if it's here, else the site in Quick View, else your browser.
    private func visit(_ p: Person, text: String) -> Bool {
        let links = People.links(to: p, text: text), notch = AppModel.shared.notch, from = notch.anchor
        if p.service == .messages, p.handle.isEmpty {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.MobileSMS") else { return false }
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
            notch.hide()
            return true
        }
        if let app = links.app, NSWorkspace.shared.urlForApplication(toOpen: app) != nil, NSWorkspace.shared.open(app) { notch.hide(); return true }
        guard let web = links.web else { return false }
        if let float = AppModel.shared.tool("float") as? FloatTool, let site = p.service.site ?? FeedSite.match(web) {
            notch.hide()
            float.visit(site, web, from: from)
            return true
        }
        guard NSWorkspace.shared.open(web) else { return false }
        notch.hide()
        return true
    }

    /// It went to another app, which may still be closed without sending: the words can be put back.
    private func handedOver(_ id: UUID, text: Bool, files: Bool) {
        change(id, save: true) {
            if text, !$0.draft.isEmpty { ($0.handed, $0.handedAt, $0.draft) = ($0.draft, .now, "") }
            if files { $0.files = [] }
        }
    }

    /// Through Messages' own scripting. The words are passed to it, never written into the script.
    private func hand(_ p: Person, _ text: String) {
        sending = true
        let target = p.chat ?? p.handle, isChat = p.chat != nil
        Task {
            let said = await Task.detached(priority: .userInitiated) { Self.script(text, to: target, isChat: isChat) }.value
            sending = false
            guard let said else {
                change(p.id, save: true) { $0.handed = $0.draft; $0.handedAt = .now; $0.draft = "" }
                AppModel.shared.notch.confirm("Given to Messages for \(p.name)", symbol: "paperplane.fill")
                return
            }
            problem = said.contains("-1743") ? "Allow Nook to use Messages under System Settings → Privacy & Security → Automation." : "Messages couldn’t send it. Your words are still here."
        }
    }
    nonisolated private static func script(_ text: String, to target: String, isChat: Bool) -> String? {
        let source = """
        on run {theTarget, theText}
          tell application "Messages"
            \(isChat ? "send theText to chat id theTarget" : "send theText to participant theTarget of (first account whose service type is iMessage and enabled is true)")
          end tell
        end run
        """
        let process = Process(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", source, target, text]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        guard (try? process.run()) != nil else { return "failed" }
        let stop = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: stop)
        let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        stop.cancel()
        return process.terminationStatus == 0 ? nil : said.isEmpty ? "failed" : said
    }

    // MARK: Saving

    private func saveSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do { try store.save(PeopleState(people: people)) } catch { problem = "Couldn’t save: \(error.localizedDescription)" }
    }
    func willTerminate() { if saveWork != nil { saveNow() } }
}
