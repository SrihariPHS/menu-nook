import Foundation

// MARK: - People you write to

/// Where a conversation happens. Each can open one person's chat directly; what else it allows differs.
public enum MessageService: String, Codable, Sendable, CaseIterable {
    case messages, whatsapp, telegram, messenger, instagram, teams, email, link

    public var name: String {
        switch self {
        case .messages: "Messages"
        case .whatsapp: "WhatsApp"
        case .telegram: "Telegram"
        case .messenger: "Messenger"
        case .instagram: "Instagram"
        case .teams: "Teams"
        case .email: "Email"
        case .link: "Another app"
        }
    }
    /// What to type so Nook finds them there.
    public var asks: String {
        switch self {
        case .messages: "Phone number or Apple Account email"
        case .whatsapp: "Phone number"
        case .telegram, .messenger, .instagram: "Username"
        case .teams, .email: "Email address"
        case .link: "Paste the link to your chat"
        }
    }
    /// The words you wrote arrive in the chat, ready to send. Elsewhere you paste them.
    public var carriesText: Bool { [.messages, .whatsapp, .telegram, .teams, .email].contains(self) }
    /// macOS can attach files for you. Elsewhere you paste them.
    public var carriesFiles: Bool { self == .messages || self == .email }
    /// The apps it can open, best first.
    public var apps: [String] {
        switch self {
        case .messages: ["com.apple.MobileSMS"]
        case .whatsapp: ["net.whatsapp.WhatsApp"]
        case .telegram: ["ru.keepcoder.Telegram", "org.telegram.desktop"]
        case .teams: ["com.microsoft.teams2"]
        case .email: ["com.apple.mail"]
        case .messenger, .instagram, .link: []
        }
    }
    public var site: FeedSite? {
        switch self {
        case .whatsapp: .whatsapp
        case .telegram: .telegram
        case .messenger: .messenger
        case .instagram: .instagram
        default: nil
        }
    }
}

/// Someone you write to often, with what you were in the middle of saying.
public struct Person: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var service: MessageService
    public var handle: String
    /// Kept until it is sent or cleared, through quits and restarts.
    public var draft: String
    public var files: [String]
    /// The last thing handed to another app, so it can be put back if it didn't go.
    public var handed: String?
    public var handedAt: Date?
    /// Messages' own id for your chat, once Nook has seen it. Groups have only this.
    public var chat: String?
    /// A favourite. Someone you're only answering stays just until you have.
    public var kept = true

    public init(id: UUID = UUID(), name: String, service: MessageService, handle: String) {
        (self.id, self.name, self.service, self.handle) = (id, name, service, handle)
        (draft, files) = ("", [])
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        service = try c.decodeIfPresent(MessageService.self, forKey: .service) ?? .messages
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        draft = try c.decodeIfPresent(String.self, forKey: .draft) ?? ""
        files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
        handed = try c.decodeIfPresent(String.self, forKey: .handed)
        handedAt = try c.decodeIfPresent(Date.self, forKey: .handedAt)
        chat = try c.decodeIfPresent(String.self, forKey: .chat)
        kept = try c.decodeIfPresent(Bool.self, forKey: .kept) ?? true
    }
    public var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }
}

public struct PeopleState: Codable, Equatable, Sendable {
    public var people: [Person]
    public init(people: [Person] = []) { self.people = people }
    public init(from d: Decoder) throws {
        people = try d.container(keyedBy: CodingKeys.self).decodeIfPresent([Person].self, forKey: .people) ?? []
    }
}

public enum People {
    /// How a person is reached, tidied: "@ana" and "instagram.com/ana" are both "ana". Nil when it can't be one.
    public static func handle(_ raw: String, on service: MessageService, region: String? = nil) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        switch service {
        case .messages:
            return text.contains("@") ? email(text) : phone(text, region: region)
        case .whatsapp: return phone(text, region: region)
        case .teams, .email: return email(text)
        case .link:
            guard let url = FloatURL.pastedLink(text) ?? URL(string: text), ["https", "http"].contains(url.scheme ?? "") || text.contains("://"), !["file", "javascript", "data"].contains(url.scheme ?? "") else { return nil }
            return url.absoluteString
        case .telegram, .messenger, .instagram:
            if service == .telegram, text.hasPrefix("+") { return phone(text, region: region) }
            var name = text
            if let url = FloatURL.pastedLink(text), let last = url.pathComponents.last(where: { $0 != "/" }) { name = last }
            if name.hasPrefix("@") { name.removeFirst() }
            return !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) } ? name : nil
        }
    }

    private static func email(_ text: String) -> String? {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains(where: \.isWhitespace) ? text : nil
    }

    /// With its country code, which WhatsApp and Telegram need. A local number gets this Mac's region's.
    public static func phone(_ raw: String, region: String? = nil) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.allSatisfy({ $0.isNumber || "+-(). \u{a0}".contains($0) }) else { return nil }
        let digits = text.filter { $0.isASCII && $0.isNumber }
        guard (5...15).contains(digits.count) else { return nil }
        if text.hasPrefix("+") { return "+" + digits }
        if digits.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        guard let region, let code = codes[region] else { return digits }
        // Italy keeps its leading zero; most places drop it abroad.
        return "+" + code + (region != "IT" && digits.hasPrefix("0") ? String(digits.dropFirst()) : digits.hasPrefix(code) && digits.count > 10 ? String(digits.dropFirst(code.count)) : digits)
    }
    private static let codes = ["AU": "61", "NZ": "64", "US": "1", "CA": "1", "GB": "44", "IE": "353", "IN": "91", "LK": "94", "PK": "92", "BD": "880", "NP": "977", "SG": "65", "MY": "60", "ID": "62",
                                "PH": "63", "TH": "66", "VN": "84", "JP": "81", "KR": "82", "CN": "86", "HK": "852", "TW": "886", "AE": "971", "SA": "966", "QA": "974", "IL": "972", "TR": "90",
                                "ZA": "27", "NG": "234", "KE": "254", "GH": "233", "EG": "20", "FR": "33", "DE": "49", "ES": "34", "IT": "39", "PT": "351", "NL": "31", "BE": "32", "CH": "41",
                                "AT": "43", "SE": "46", "NO": "47", "DK": "45", "FI": "358", "PL": "48", "GR": "30", "RO": "40", "UA": "380", "BR": "55", "MX": "52", "AR": "54", "CL": "56", "CO": "57"]

    /// The same person, however the number was written.
    public static func same(_ a: String, _ b: String) -> Bool {
        if a.contains("@") || b.contains("@") { return a.lowercased() == b.lowercased() }
        let x = a.filter(\.isNumber), y = b.filter(\.isNumber)
        return min(x.count, y.count) >= 7 && x.suffix(9) == y.suffix(9)
    }

    /// Opens their conversation. `app`: for the service's own Mac app. `web`: for a browser or Quick View.
    public static func links(to person: Person, text: String = "") -> (app: URL?, web: URL?) {
        let h = person.handle, words = text.trimmingCharacters(in: .whitespacesAndNewlines), number = h.filter(\.isNumber)
        func url(_ base: String, _ query: [(String, String)]) -> URL? {
            guard !query.isEmpty else { return URL(string: base) }
            // Encoded by hand: a bare "+" or "&" in a message must arrive as itself.
            let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            return URL(string: base + "?" + query.map { $0.0 + "=" + ($0.1.addingPercentEncoding(withAllowedCharacters: safe) ?? "") }.joined(separator: "&"))
        }
        let said = words.isEmpty ? [] : [("text", words)]
        switch person.service {
        case .messages:
            let to = h.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? h
            return (url("imessage://" + to, []), nil)
        case .whatsapp: return (url("whatsapp://send", [("phone", number)] + said), url("https://web.whatsapp.com/send", [("phone", number)] + said))
        case .telegram:
            return h.hasPrefix("+") ? (url("tg://resolve", [("phone", number)] + said), url("https://t.me/+" + number, []))
                : (url("tg://resolve", [("domain", h)] + said), url("https://t.me/" + h, said))
        case .messenger: return (nil, url("https://m.me/" + h, []))
        case .instagram: return (nil, url("https://ig.me/m/" + h, []))
        case .teams:
            let query = [("users", h)] + (words.isEmpty ? [] : [("message", words)])
            return (url("msteams:/l/chat/0/0", query), url("https://teams.microsoft.com/l/chat/0/0", query))
        case .email: return (url("mailto:" + h, words.isEmpty ? [] : [("body", words)]), nil)
        case .link:
            let link = URL(string: h)
            return ["http", "https"].contains(link?.scheme ?? "") ? (nil, link) : (link, nil)
        }
    }

    /// "mum running late" → (Mum, "running late"). The longest name wins.
    public static func find(_ line: String, in people: [Person]) -> (person: Person, text: String)? {
        let words = line.trimmingCharacters(in: .whitespacesAndNewlines), lower = words.lowercased()
        let hits = people.filter { p in
            let name = p.name.lowercased()
            return !name.isEmpty && lower.hasPrefix(name) && (lower.count == name.count || !(lower.dropFirst(name.count).first?.isLetter ?? false))
        }
        if let hit = hits.max(by: { $0.name.count < $1.name.count }) {
            return (hit, words.dropFirst(hit.name.count).trimmingCharacters(in: CharacterSet(charactersIn: " ,:")))
        }
        // "sam" finds "Sam Lee" when there is only one Sam.
        guard let first = lower.split(separator: " ").first else { return nil }
        let near = people.filter { $0.name.lowercased().split(separator: " ").first == first }
        guard near.count == 1 else { return nil }
        return (near[0], words.dropFirst(first.count).trimmingCharacters(in: CharacterSet(charactersIn: " ,:")))
    }
}

// MARK: - Unread counts

public enum Unread {
    /// What an app's Dock badge says: "3" is three, "•" is something without a number.
    public static func badge(_ label: String) -> Int? {
        let text = label.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let digits = text.filter(\.isNumber)
        return digits.isEmpty ? 1 : Int(digits).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Sites put the count in their title: "(3) WhatsApp", "Inbox (12) - me@mail.com". Nil: it doesn't say.
    public static func title(_ title: String) -> Int? {
        guard let open = title.firstIndex(of: "("), let close = title[open...].firstIndex(of: ")") else { return nil }
        let digits = title[title.index(after: open)..<close].filter { $0 != "," && $0 != "+" }
        // "(500) Days of Summer" is a title; counts come first or after a mailbox's name.
        guard (1...5).contains(digits.count), digits.allSatisfy(\.isNumber), let n = Int(digits), n > 0 else { return nil }
        return n
    }
}

// MARK: - Messages on this Mac

public struct Conversation: Identifiable, Equatable, Sendable {
    /// Messages' own id for the chat, which is what a reply is sent to.
    public var id: String
    public var name: String
    /// Phone numbers or emails in it.
    public var members: [String]
    public var last: String
    public var mine: Bool
    public var at: Date
    public var unread: Int
    public init(id: String, name: String, members: [String], last: String, mine: Bool, at: Date, unread: Int) {
        (self.id, self.name, self.members, self.last, self.mine, self.at, self.unread) = (id, name, members, last, mine, at, unread)
    }
}

public enum MessageBody {
    /// Messages keeps most text in an archived rich string rather than as plain text. This reads only
    /// the words, without unarchiving: after "NSString" comes a short header, a length, then UTF-8.
    public static func text(_ archived: Data) -> String? {
        let bytes = [UInt8](archived), mark = Array("NSString".utf8)
        guard let at = bytes.indices.first(where: { bytes[$0...].starts(with: mark) }) else { return nil }
        guard let plus = bytes[(at + mark.count)...].prefix(12).firstIndex(of: 0x2b), plus + 1 < bytes.count else { return nil }
        var i = plus + 1, length = Int(bytes[i])
        i += 1
        func read(_ n: Int) -> Int? {
            guard i + n <= bytes.count else { return nil }
            defer { i += n }
            return (0..<n).reduce(0) { $0 | Int(bytes[i + $1]) << (8 * $1) }
        }
        if length == 0x81 { guard let n = read(2) else { return nil }; length = n } else if length == 0x82 { guard let n = read(4) else { return nil }; length = n }
        guard length > 0, i + length <= bytes.count else { return nil }
        // Pictures and files leave a placeholder character where they sit.
        let text = String(decoding: bytes[i..<(i + length)], as: UTF8.self).replacingOccurrences(of: "\u{fffc}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Nanoseconds since 2001, or seconds on very old messages.
    public static func date(_ raw: Int64) -> Date { Date(timeIntervalSinceReferenceDate: raw > 1_000_000_000_000 ? Double(raw) / 1e9 : Double(raw)) }
}
