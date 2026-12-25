import Foundation

/// How a few typed letters find a thing by name. The same letters always give the same answer, and
/// what you picked for them last time comes first.
public enum TypedSearch {
    /// Letters and numbers only, without case or accents.
    static func words(_ text: String) -> [Substring] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }
    }

    /// What was typed, taken apart once for all the names it is compared with.
    public struct Typed: Sendable {
        fileprivate let plain: Letters<UInt8>?, any: Letters<Character>
        public init(_ text: String) { (plain, any) = (Letters(bytes: text), Letters(text)) }

        /// The same as `TypedSearch.score`.
        public func score(name: String, also: [String] = []) -> Int? {
            // Every name is compared on every key press, and nearly all are plain letters, where bytes do instead of characters.
            if let plain, let main = Letters<UInt8>(bytes: name), let others = Letters<UInt8>(bytes: also) { return TypedSearch.score(plain, main, others) }
            return TypedSearch.score(any, Letters(name), Letters(also))
        }
    }

    /// How well a name answers what was typed, or nil when it doesn't. `also` is other names for it.
    public static func score(_ typed: String, name: String, also: [String] = []) -> Int? { Typed(typed).score(name: name, also: also) }

    private static func score<L: Letter>(_ want: Letters<L>, _ main: Letters<L>, _ others: Letters<L>) -> Int? {
        let whole = want.all[...], plain = main.all[...]
        guard !whole.isEmpty else { return nil }
        if plain == whole { return 100 }
        if others.names.contains(where: { others.all[$0] == whole }) { return 95 }
        // The name itself, give or take its ending: "timers" is Timer, before anything that merely starts with it.
        if whole.count >= 4, stem(whole) == stem(plain) { return 92 }
        if plain.starts(with: whole) { return 90 }
        func among(_ list: Letters<L>, _ fits: (ArraySlice<L>) -> Bool) -> Bool { list.words.contains { fits(list.all[$0]) } }
        func every(_ fits: (ArraySlice<L>) -> Bool) -> Bool { want.words.allSatisfy { fits(want.all[$0]) } }
        if every({ w in among(main) { $0.starts(with: w) } }) { return 75 }
        if whole.count > 1, main.words.count >= whole.count, zip(main.words, whole).allSatisfy({ main.all[$0.lowerBound] == $1 }) { return 65 }
        if others.names.contains(where: { others.all[$0].starts(with: whole) }) { return 60 }
        if every({ w in among(main) { $0.starts(with: w) } || among(others) { $0.starts(with: w) } }) { return 40 }
        // Near enough: a word that only differs by its ending (timers, timer) or by a slip of a key.
        if every({ w in let end = stem(w); return among(main) { close(w, end, $0) } }) { return 35 }
        if every({ w in let end = stem(w); return among(main) { close(w, end, $0) } || among(others) { close(w, end, $0) } }) { return 30 }
        if whole.count > 2, holds(plain, whole) { return 20 }
        // The letters in order, as people abbreviate: clpbrd, sttngs. Only from the first letter, and not spread thin.
        if whole.count > 2, want.words.count == 1, let span = inOrder(whole, plain), span <= whole.count + whole.count / 2 + 1 { return 15 }
        return nil
    }

    /// Below this a match is a guess (a slip of a key, letters in order): fine for a word, not ahead of a sentence.
    public static let sure = 40

    /// The same word, its ending aside, or one slip away from how it starts: a letter wrong, missing, doubled or two
    /// swapped (two for long words). Short words must be exact, or anything would match. `end` is `stem(w)`.
    private static func close<L: Letter>(_ w: ArraySlice<L>, _ end: Stem<L>, _ target: ArraySlice<L>) -> Bool {
        if target.starts(with: w) { return true }
        guard w.count >= 4 else { return false }
        if end == stem(target) { return true }
        let allowed = w.count >= 8 ? 2 : 1
        // Against the start of the word, as long as what was typed (give or take one), since people stop early.
        let shortest = max(1, w.count - allowed), longest = min(target.count, w.count + 1)
        return shortest <= longest && slips(w, target, from: shortest, to: longest, allowed: allowed)
    }

    /// Whether `w` is that few edits from the first letters of `target`, for any length in the range. A swap of neighbours
    /// counts as one. Each length only adds a row to the one before, so they are all answered in one go.
    private static func slips<L: Letter>(_ w: ArraySlice<L>, _ target: ArraySlice<L>, from shortest: Int, to longest: Int, allowed: Int) -> Bool {
        let wide = w.count + 1, a = w.startIndex - 1, t = target.startIndex - 1
        return withUnsafeTemporaryAllocation(of: Int.self, capacity: wide * 3) { cell in
            var before = 0, row = wide, now = wide * 2
            for i in 0..<wide { cell[before + i] = 0; cell[row + i] = i }
            for j in 1...longest {
                cell[now] = j
                var best = j
                for i in 1..<wide {
                    var least = min(cell[row + i] + 1, cell[now + i - 1] + 1, cell[row + i - 1] + (w[a + i] == target[t + j] ? 0 : 1))
                    if i > 1, j > 1, w[a + i] == target[t + j - 1], w[a + i - 1] == target[t + j] { least = min(least, cell[before + i - 2] + 1) }
                    cell[now + i] = least
                    best = min(best, least)
                }
                if j >= shortest, cell[now + wide - 1] <= allowed { return true }
                if best > allowed { return false }
                (before, row, now) = (row, now, before)
            }
            return false
        }
    }

    /// A word without its ending. "ies" goes back to "y".
    private struct Stem<L: Letter>: Equatable { let start: ArraySlice<L>, y: Bool
        static func == (a: Self, b: Self) -> Bool {
            if a.y == b.y { return a.start == b.start }
            let (short, long) = a.y ? (a.start, b.start) : (b.start, a.start)
            return long.count == short.count + 1 && long.last == L.y && long.starts(with: short)
        }
    }
    private static func stem<L: Letter>(_ w: ArraySlice<L>) -> Stem<L> {
        for (i, ending) in L.endings.enumerated() where w.count > ending.count + 2 && w.suffix(ending.count) == ending[...] {
            return Stem(start: w.dropLast(ending.count), y: i == 2)
        }
        return Stem(start: w, y: false)
    }

    private static func holds<L: Letter>(_ text: ArraySlice<L>, _ part: ArraySlice<L>) -> Bool {
        text.count >= part.count && (text.startIndex...text.endIndex - part.count).contains { text[$0...].starts(with: part) }
    }

    /// How far into `text` the letters of `typed` run, in order and starting with its first letter, or nil.
    private static func inOrder<L: Letter>(_ typed: ArraySlice<L>, _ text: ArraySlice<L>) -> Int? {
        guard let first = typed.first, text.first == first else { return nil }
        var at = text.startIndex
        for c in typed {
            guard let found = text[at...].firstIndex(of: c) else { return nil }
            at = found + 1
        }
        return at - text.startIndex
    }
}

/// What names are compared by: a byte while they are plain letters, a whole character otherwise.
private protocol Letter: Equatable, Sendable {
    /// ings, ing, ies, es, ed, s: in the order they are tried.
    static var endings: [[Self]] { get }
    static var y: Self { get }
}
private let endings = ["ings", "ing", "ies", "es", "ed", "s"]
extension UInt8: Letter { fileprivate static let endings = NookCore.endings.map { Array($0.utf8) }, y = UInt8(ascii: "y") }
extension Character: Letter { fileprivate static let endings = NookCore.endings.map { Array($0) }, y: Character = "y" }

/// The words of one name or several, their letters end to end.
private struct Letters<L: Letter>: Sendable {
    var all: [L] = [], words: [Range<Int>] = [], names: [Range<Int>] = []
}
extension Letters<Character> {
    init(_ name: String) { add(name) }
    init(_ list: [String]) { list.forEach { add($0) } }
    private mutating func add(_ name: String) {
        let start = all.count
        for w in TypedSearch.words(name) { let from = all.count; all += w; words.append(from..<all.count) }
        names.append(start..<all.count)
    }
}
extension Letters<UInt8> {
    /// nil when there is a letter in it that isn't one byte.
    init?(bytes name: String) { if !add(name) { return nil } }
    init?(bytes list: [String]) { for name in list where !add(name) { return nil } }
    private mutating func add(_ name: String) -> Bool {
        let start = all.count
        var name = name
        let done = name.withUTF8 { text in
            guard text.allSatisfy({ $0 < 128 }) else { return false }
            all.reserveCapacity(start + text.count)
            var from = start
            for b in text {
                switch b {
                case 97...122, 48...57: all.append(b)
                case 65...90: all.append(b + 32)
                default: if all.count > from { words.append(from..<all.count); from = all.count }
                }
            }
            if all.count > from { words.append(from..<all.count) }
            return true
        }
        // An accent or a curly quote: often plain once it is folded.
        if !done {
            for w in TypedSearch.words(name) {
                guard w.utf8.allSatisfy({ $0 < 128 }) else { return false }
                let from = all.count; all += w.utf8; words.append(from..<all.count)
            }
        }
        names.append(start..<all.count)
        return true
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
