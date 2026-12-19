import Foundation

/// How a few typed letters find a thing by name. The same letters always give the same answer, and
/// what you picked for them last time comes first.
public enum TypedSearch {
    /// Letters and numbers only, without case or accents.
    static func words(_ text: String) -> [Substring] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }
    }

    /// How well a name answers what was typed, or nil when it doesn't. `also` is other names for it.
    public static func score(_ typed: String, name: String, also: [String] = []) -> Int? {
        let want = words(typed), parts = words(name), others = also.map(words)
        let whole = want.joined(), plain = parts.joined()
        guard !whole.isEmpty else { return nil }
        if plain == whole { return 100 }
        if others.contains(where: { $0.joined() == whole }) { return 95 }
        if plain.hasPrefix(whole) { return 90 }
        func all(_ list: [Substring]) -> Bool { want.allSatisfy { w in list.contains { $0.hasPrefix(w) } } }
        if all(parts) { return 75 }
        if whole.count > 1, String(parts.compactMap(\.first)).hasPrefix(whole) { return 65 }
        if others.contains(where: { $0.joined().hasPrefix(whole) }) { return 60 }
        if all(parts + others.flatMap { $0 }) { return 40 }
        if whole.count > 2, plain.contains(whole) { return 20 }
        return nil
    }
}

/// What was chosen for what was typed, kept on this Mac.
public struct TypedHabits: Codable, Equatable, Sendable {
    public private(set) var picks: [String: String] = [:]
    /// Oldest first, so the list can't grow for ever.
    private var order: [String] = []
    static let most = 300
    public init() {}

    private static func key(_ typed: String) -> String { TypedSearch.words(typed).joined(separator: " ") }
    public mutating func chose(_ id: String, for typed: String) {
        let key = Self.key(typed)
        guard !key.isEmpty else { return }
        picks[key] = id
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.most { picks[order.removeFirst()] = nil }
    }
    /// The same letters, or the most of them that were typed before, so it doesn't lose its place
    /// as you keep typing.
    public func choice(for typed: String) -> String? {
        var key = Self.key(typed)
        while !key.isEmpty { if let id = picks[key] { return id }; key.removeLast() }
        return nil
    }
    /// What was picked last, newest first, each once, with letters that find it.
    public func recent(_ most: Int) -> [(id: String, typed: String)] {
        var seen = Set<String>(), out: [(id: String, typed: String)] = []
        for key in order.reversed() { if let id = picks[key], seen.insert(id).inserted { out.append((id, key)); if out.count == most { break } } }
        return out
    }
}

/// "12*4.5", "20% of 80", "(3+4)/2".
public enum Sum {
    public static func answer(_ raw: String) -> Double? {
        var text = raw.lowercased().replacingOccurrences(of: "of", with: "*").replacingOccurrences(of: ",", with: "")
        for (a, b) in [("×", "*"), ("÷", "/"), ("−", "-"), ("x", "*")] { text = text.replacingOccurrences(of: a, with: b) }
        if text.hasSuffix("=") { text.removeLast() }
        let chars = Array(text.filter { !$0.isWhitespace })
        guard chars.contains(where: \.isNumber), chars.dropFirst().contains(where: { "+-*/^%".contains($0) }), chars.allSatisfy({ $0.isNumber && $0.isASCII || "+-*/^%().".contains($0) }) else { return nil }
        var parser = Parser(chars: chars)
        guard let value = parser.sum(), parser.at == chars.count, value.isFinite else { return nil }
        return value
    }
    public static func text(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...12)).grouping(.never)) }

    private struct Parser {
        let chars: [Character]
        var at = 0, depth = 0
        init(chars: [Character]) { self.chars = chars }
        private var next: Character? { at < chars.count ? chars[at] : nil }
        private mutating func take(_ c: Character) -> Bool { if next == c { at += 1; return true }; return false }
        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while true {
                if take("+") { guard let r = product() else { return nil }; v += r } else if take("-") { guard let r = product() else { return nil }; v -= r } else { return v }
            }
        }
        private mutating func product() -> Double? {
            guard var v = power() else { return nil }
            while true {
                if take("*") { guard let r = power() else { return nil }; v *= r } else if take("/") { guard let r = power() else { return nil }; v /= r } else { return v }
            }
        }
        private mutating func power() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { return nil }
            if take("-") { return power().map { -$0 } }
            guard let base = atom() else { return nil }
            return take("^") ? power().map { pow(base, $0) } : base
        }
        private mutating func atom() -> Double? {
            var v: Double
            if take("(") { guard let inner = sum(), take(")") else { return nil }; v = inner } else {
                let start = at
                while let c = next, c.isNumber || c == "." { at += 1 }
                guard let n = Double(String(chars[start..<at])) else { return nil }
                v = n
            }
            while take("%") { v /= 100 }
            return v
        }
    }
}
