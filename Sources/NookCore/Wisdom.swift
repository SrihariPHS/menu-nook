import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Short lines of wisdom: timeless classics, lines found in the books you're reading, and lines
/// you keep yourself. Shown now and then, quietly, like a margin note.
public struct WisdomLine: Codable, Equatable, Identifiable, Sendable {
    public enum Origin: String, Codable, Sendable { case classic, book, saved }

    public var id: String
    public var text: String
    /// Who said it, or the book it came from.
    public var source: String
    /// Page in the book, from 1.
    public var page: Int?
    public var origin: Origin

    public init(id: String = UUID().uuidString, text: String, source: String, page: Int? = nil, origin: Origin) {
        self.id = id; self.text = text; self.source = source; self.page = page; self.origin = origin
    }

    public var attribution: String { page.map { "\(source), p. \($0)" } ?? source }
}

public struct WisdomState: Codable, Equatable, Sendable {
    /// Lines you kept: typed, or selected in the reader.
    public var saved: [WisdomLine]
    /// Lines found in pages you've read. A cache, capped.
    public var found: [WisdomLine]
    public var shown: [String: Date]
    /// "Not for me": never shown again.
    public var hidden: Set<String>

    public init() { saved = []; found = []; shown = [:]; hidden = [] }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        saved = try c.decodeIfPresent([WisdomLine].self, forKey: .saved) ?? []
        found = try c.decodeIfPresent([WisdomLine].self, forKey: .found) ?? []
        shown = try c.decodeIfPresent([String: Date].self, forKey: .shown) ?? [:]
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
    }

    public static let foundLimit = 300

    /// Adds lines found in a book, skipping ones already known. Returns the new ones.
    @discardableResult
    public mutating func addFound(_ lines: [WisdomLine]) -> [WisdomLine] {
        let known = Set((found + saved).map { Wisdom.key($0.text) })
        var seen = known
        let fresh = lines.filter { seen.insert(Wisdom.key($0.text)).inserted }
        found.append(contentsOf: fresh)
        if found.count > Self.foundLimit {
            // Drop the longest-shown first; never-shown lines stay.
            found.sort { (shown[$0.id] ?? .distantFuture) > (shown[$1.id] ?? .distantFuture) }
            found.removeLast(found.count - Self.foundLimit)
        }
        return fresh
    }
}

public enum Wisdom {
    /// The line least recently shown (never-shown first), random among ties.
    public static func next(from pool: [WisdomLine], shown: [String: Date], hidden: Set<String> = [],
                            using rng: inout some RandomNumberGenerator) -> WisdomLine? {
        let candidates = pool.filter { !hidden.contains($0.id) }
        guard let oldest = candidates.map({ shown[$0.id] ?? .distantPast }).min() else { return nil }
        return candidates.filter { (shown[$0.id] ?? .distantPast) == oldest }.randomElement(using: &rng)
    }

    /// The same line all day, a different one tomorrow.
    public static func ofTheDay(_ pool: [WisdomLine], hidden: Set<String> = [], on date: Date,
                                calendar: Calendar = .current) -> WisdomLine? {
        let lines = pool.filter { !hidden.contains($0.id) }.sorted { $0.id < $1.id }
        guard !lines.isEmpty else { return nil }
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return lines[(day &* 7919) % lines.count] // a prime stride, so neighbours don't follow each other
    }

    /// Self-contained, quotable sentences in a page of text: short, general statements that make
    /// sense on their own. Anecdotes, questions, numbers and back-references are left out.
    public static func aphorisms(in page: String) -> [String] {
        // Drop running heads and page numbers (lines with no lowercase letters), rejoin words
        // hyphenated across lines, and drop citation marks like [12].
        let lines = page.components(separatedBy: .newlines).filter { $0.contains(where: \.isLowercase) }
        let text = clean(lines.joined(separator: "\n"))
        var out: [String] = []
        for s in sentences(in: text) where isAphorism(s) { out.append(s) }
        return out
    }

    private static func sentences(in text: String) -> [String] {
        var out: [String] = []
        #if canImport(NaturalLanguage)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            out.append(text[range].trimmingCharacters(in: .whitespaces))
            return true
        }
        #else
        // A full stop, question or exclamation mark, any closing quote, then a space.
        var from = text.startIndex
        for match in text.matches(of: /[.!?]["”’)]*\s+/) {
            out.append(text[from..<match.range.upperBound].trimmingCharacters(in: .whitespaces))
            from = match.range.upperBound
        }
        out.append(text[from...].trimmingCharacters(in: .whitespaces))
        #endif
        return out
    }

    /// PDF text made readable: words hyphenated across lines rejoined, citation marks like [12]
    /// dropped, and line breaks turned into spaces.
    public static func clean(_ text: String) -> String {
        text.replacing(/(\p{Ll})-\n(\p{Ll})/) { "\($0.output.1)\($0.output.2)" }
            .replacing(/\[\d+\]/, with: "")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    public static func isAphorism(_ s: String) -> Bool {
        let words = s.split(separator: " ")
        guard (5...30).contains(words.count),
              let first = s.first, first.isUppercase || first == "“",
              s.hasSuffix(".") || s.hasSuffix(".”") || s.hasSuffix("!"),
              !s.contains(where: \.isNumber), !s.contains("?"), !s.contains("@"), !s.contains("http")
        else { return false }
        let plain = words.map { $0.lowercased().replacing("’", with: "'").trimmingCharacters(in: .punctuationCharacters) }
        // First and third person and the past tense all mean a story, not a principle;
        // these openers lean on the sentence before.
        if plain.contains(where: narrative.contains) { return false }
        if leaning.contains(plain[0]) || (plain.count > 1 && plain[0] == "for" && plain[1] == "example") { return false }
        // Names, places and many capitalised words mean an anecdote, not a principle.
        return words.dropFirst().count { $0.first?.isUppercase == true } <= 2 && !namesSomeone(s)
    }

    private static func namesSomeone(_ s: String) -> Bool {
        #if canImport(NaturalLanguage)
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = s
        var found = false
        tagger.enumerateTags(in: s.startIndex..<s.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, _ in
            found = [.personalName, .placeName, .organizationName].contains(tag)
            return !found
        }
        return found
        #else
        // Nobody to tell names from words here: a capital inside the sentence is taken for one, and so is
        // a first word that did something ("Elon developed…").
        let words = s.split(separator: " ")
        return words.dropFirst().contains { $0.first?.isUppercase == true } || words.count > 1 && words[1].hasSuffix("ed")
        #endif
    }

    private static let narrative: Set<String> = [
        "i", "i'm", "i've", "i'd", "i'll", "me", "my", "mine", "myself",
        "he", "she", "him", "his", "her", "hers", "himself", "herself", "he's", "she's",
        "they", "them", "their", "theirs", "themselves", "they're", "they'd", "they'll", "they've",
        "was", "were", "had", "did", "said", "told", "asked",
        // Verbs that are only ever simple past; ones like "kept" or "lost" also make present
        // passives ("Trust is lost in seconds"), so they stay.
        "became", "began", "came", "went", "took", "gave", "knew", "saw", "wrote", "grew", "fell",
        "ran", "rose", "chose", "spoke", "broke", "drove", "drew", "flew", "forgot", "threw", "wore",
    ]
    private static let leaning: Set<String> = [
        "and", "but", "so", "or", "then", "because", "this", "that", "these", "those", "it", "it's",
        "they", "he", "she", "his", "her", "also", "yes", "no", "well", "obviously", "basically",
        "here", "there", "now", "which", "such", "if", "when", "as", "again", "still", "anyway",
        "first", "second", "third", "finally", "however", "meanwhile", "later", "today", "once", "like",
    ]

    /// For spotting the same line twice whatever its quotes and spacing.
    public static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Timeless lines, all long in the public domain.
    public static let classics: [WisdomLine] = ([
        ("Very little is needed to make a happy life; it is all within yourself, in your way of thinking.", "Marcus Aurelius"),
        ("You have power over your mind, not outside events. Realise this, and you will find strength.", "Marcus Aurelius"),
        ("The best revenge is not to be like your enemy.", "Marcus Aurelius"),
        ("Waste no more time arguing about what a good man should be. Be one.", "Marcus Aurelius"),
        ("The impediment to action advances action. What stands in the way becomes the way.", "Marcus Aurelius"),
        ("We suffer more often in imagination than in reality.", "Seneca"),
        ("It is not that we have a short time to live, but that we waste a lot of it.", "Seneca"),
        ("While we are postponing, life speeds by.", "Seneca"),
        ("He who is brave is free.", "Seneca"),
        ("It's not what happens to you, but how you react to it that matters.", "Epictetus"),
        ("No man is free who is not master of himself.", "Epictetus"),
        ("First say to yourself what you would be; and then do what you have to do.", "Epictetus"),
        ("Knowing others is intelligence; knowing yourself is true wisdom.", "Lao Tzu"),
        ("A journey of a thousand miles begins with a single step.", "Lao Tzu"),
        ("He who knows that enough is enough will always have enough.", "Lao Tzu"),
        ("Nature does not hurry, yet everything is accomplished.", "Lao Tzu"),
        ("It does not matter how slowly you go, so long as you do not stop.", "Confucius"),
        ("The man who moves a mountain begins by carrying away small stones.", "Confucius"),
        ("Give me a place to stand, and I will move the earth.", "Archimedes"),
        ("No man ever steps in the same river twice.", "Heraclitus"),
        ("Character is destiny.", "Heraclitus"),
        ("All of humanity's problems stem from man's inability to sit quietly in a room alone.", "Blaise Pascal"),
        ("Well done is better than well said.", "Benjamin Franklin"),
        ("An investment in knowledge pays the best interest.", "Benjamin Franklin"),
        ("What lies behind us and what lies before us are tiny matters compared to what lies within us.", "Ralph Waldo Emerson"),
        ("The mass of men lead lives of quiet desperation.", "Henry David Thoreau"),
        ("He who has a why to live can bear almost any how.", "Friedrich Nietzsche"),
    ] + moreClassics).enumerated().map { i, line in WisdomLine(id: "classic-\(i)", text: line.0, source: line.1, origin: .classic) }
}
