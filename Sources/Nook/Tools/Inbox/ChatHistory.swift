import AppKit
import Contacts
import NookCore

/// Your newest conversations in Messages, read from its own file on this Mac. Off until you turn it on:
/// macOS guards that file with Full Disk Access, which only you can give. Read only, kept in memory,
/// and watched only while Inbox is open or a dot by the camera needs it.
@Observable
final class ChatHistory {
    static let shared = ChatHistory()
    private(set) var rows: [Conversation] = []
    /// macOS hasn't given Full Disk Access (or it was taken away).
    private(set) var locked = false
    private(set) var loaded = false
    var unread: Int { rows.reduce(0) { $0 + $1.unread } }

    nonisolated static var file: URL { URL.homeDirectory.appending(path: "Library/Messages/chat.db") }
    var on: Bool { Pref.bool(Pref.chatHistory) }

    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var soon: DispatchWorkItem?
    @ObservationIgnored private var names: [String: String] = [:]

    /// Balanced calls: the file is watched while anyone needs it.
    func watch(_ wanted: Bool) {
        watchers = max(0, watchers + (wanted ? 1 : -1))
        if watchers > 0, on { load(); listen() } else { source?.cancel(); source = nil }
    }
    func settingChanged() {
        if on { load(); if watchers > 0 { listen() } } else { source?.cancel(); source = nil; (rows, loaded, locked) = ([], false, false) }
    }

    /// A new message touches the file beside the database; several at once are read together.
    private func listen() {
        guard source == nil else { return }
        let fd = open(Self.file.path + "-wal", O_EVTONLY)
        guard fd >= 0 else { return }
        let new = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        new.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let gone = self.source?.data, !gone.isDisjoint(with: [.delete, .rename]) { self.source?.cancel(); self.source = nil; self.listen() }
                self.soon?.cancel()
                let work = DispatchWorkItem { self.load() }
                self.soon = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            }
        }
        new.setCancelHandler { close(fd) }
        new.resume()
        source = new
    }

    func load() {
        guard on else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) { try MessagesFile.read(Self.file) }.result
            guard on else { return }
            switch result {
            case .success(let found): (rows, locked, loaded) = (named(found), false, true); Badges.shared.look()
            case .failure: (rows, locked, loaded) = ([], true, true)
            }
        }
    }

    // MARK: Names

    /// Your own name for them first, then Contacts if you allowed it, then the number.
    private func named(_ found: [Conversation]) -> [Conversation] {
        let contacts = CNContactStore.authorizationStatus(for: .contacts) == .authorized ? CNContactStore() : nil
        return found.map { row in
            guard row.name == row.members.joined(separator: ", ") else { return row }
            var row = row
            row.name = row.members.prefix(4).map { name($0, contacts) }.joined(separator: ", ")
            return row
        }
    }
    private func name(_ handle: String, _ contacts: CNContactStore?) -> String {
        if let known = Chats.shared.favourites.first(where: { $0.service == .messages && People.same($0.handle, handle) }) { return known.name }
        if let hit = names[handle] { return hit }
        guard let contacts else { return handle }
        let match = handle.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: handle) : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
        let found = try? contacts.unifiedContacts(matching: match, keysToFetch: [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]).first
        let name = found.flatMap { CNContactFormatter.string(from: $0, style: .fullName) } ?? handle
        names[handle] = name
        return name
    }
    func askForNames() {
        guard CNContactStore.authorizationStatus(for: .contacts) == .notDetermined else { return }
        CNContactStore().requestAccess(for: .contacts) { [weak self] _, _ in DispatchQueue.main.async { self?.names = [:]; self?.load() } }
    }

    static func openAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}
