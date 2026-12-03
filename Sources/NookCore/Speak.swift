import Foundation

/// Speaking practice: short questions that arrive on a schedule, answered by typing or dictating,
/// then coached toward calm, precise, professional wording.
public enum SpeakTopic: String, Codable, CaseIterable, Sendable {
    case wisdom, interview, senior, rephrase, explain, composure, persuade

    /// The calm, composed, big-picture ones, on until you choose otherwise.
    public static let defaults: [SpeakTopic] = [.wisdom, .senior, .composure]

    public var label: String {
        switch self {
        case .wisdom: "Big questions"
        case .interview: "Interview"
        case .senior: "Senior people"
        case .rephrase: "Rephrase it"
        case .explain: "Explain clearly"
        case .composure: "Stay composed"
        case .persuade: "Make a case"
        }
    }

    public var symbol: String {
        switch self {
        case .wisdom: "mountain.2"
        case .interview: "person.crop.rectangle"
        case .senior: "building.columns"
        case .rephrase: "arrow.triangle.2.circlepath"
        case .explain: "lightbulb"
        case .composure: "leaf"
        case .persuade: "hand.raised"
        }
    }
}

public struct SpeakPrompt: Equatable, Sendable, Identifiable {
    public let id: String
    public let topic: SpeakTopic
    public let text: String
    /// Openers and turns of phrase that suit this question.
    public let phrases: [String]

    public init(id: String, topic: SpeakTopic, text: String, phrases: [String]) {
        self.id = id; self.topic = topic; self.text = text; self.phrases = phrases
    }
}

public struct SpeakPhrase: Codable, Equatable, Sendable {
    public var term: String
    public var why: String
    public init(term: String, why: String) { self.term = term; self.why = why }
}

public struct SpeakAnswer: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var promptID: String
    public var topic: SpeakTopic
    public var question: String
    public var answer: String
    public var polished: String?
    public var phrases: [SpeakPhrase]
    public var tip: String?

    public init(prompt: SpeakPrompt, answer: String, date: Date) {
        id = UUID()
        self.date = date
        promptID = prompt.id
        topic = prompt.topic
        question = prompt.text
        self.answer = answer
        phrases = []
    }
}

public struct SpeakState: Codable, Equatable, Sendable {
    public var history: [SpeakAnswer]
    /// When each prompt was last asked, so questions rotate.
    public var asked: [String: Date]
    public init() { history = []; asked = [:] }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        history = try c.decodeIfPresent([SpeakAnswer].self, forKey: .history) ?? []
        asked = try c.decodeIfPresent([String: Date].self, forKey: .asked) ?? [:]
    }

    public static let historyLimit = 200

    public mutating func record(_ a: SpeakAnswer) {
        history.removeAll { $0.id == a.id }
        history.insert(a, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }
}

public enum Speak {
    /// The question least recently asked among the chosen topics (never-asked first), random among ties.
    public static func next(topics: Set<SpeakTopic>, asked: [String: Date],
                            using rng: inout some RandomNumberGenerator) -> SpeakPrompt {
        let pool = prompts.filter { topics.contains($0.topic) }
        let candidates = pool.isEmpty ? prompts : pool
        let oldest = candidates.map { asked[$0.id] ?? .distantPast }.min()!
        return candidates.filter { (asked[$0.id] ?? .distantPast) == oldest }.randomElement(using: &rng)!
    }

    /// Is `date` inside the daily window? Minutes after midnight; a window may cross midnight.
    public static func within(_ date: Date, from start: Int, to end: Int, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = c.hour! * 60 + c.minute!
        if start == end { return true }
        return start < end ? (start..<end).contains(m) : (m >= start || m < end)
    }

    public static func prompt(_ id: String) -> SpeakPrompt? { prompts.first { $0.id == id } }

    public static let prompts: [SpeakPrompt] = [
        // Big questions: open, reflective, answered with perspective rather than detail
        .init(id: "wis-wealth", topic: .wisdom, text: "“If money were no longer a concern, what would you do with your time?”",
              phrases: ["I think I’d still…", "What I’d protect most is…", "Money, in the end, is only…"]),
        .init(id: "wis-power", topic: .wisdom, text: "“What does real power look like to you?”",
              phrases: ["Real power, I’d say, is…", "It’s rarely loud.", "The people I’ve seen hold it well…"]),
        .init(id: "wis-success", topic: .wisdom, text: "“How would you define success, beyond money?”",
              phrases: ["For me, success is…", "It’s less about… and more about…", "I measure it by…"]),
        .init(id: "wis-younger", topic: .wisdom, text: "“What would you tell your younger self?”",
              phrases: ["I’d tell them to be patient with…", "Most of what worried me…", "What mattered more was…"]),
        .init(id: "wis-changed", topic: .wisdom, text: "“What have you changed your mind about?”",
              phrases: ["I used to believe…", "Over time, I’ve come to see…", "What changed it was…"]),
        .init(id: "wis-contrarian", topic: .wisdom, text: "“What do you believe that most people don’t?”",
              phrases: ["I suspect that…", "Most people assume…, but…", "Time will tell, but…"]),
        .init(id: "wis-calm", topic: .wisdom, text: "“How do you stay composed when everything is uncertain?”",
              phrases: ["I separate what I control from what I don’t.", "Uncertainty is…", "I return to…"]),
        .init(id: "wis-lesson", topic: .wisdom, text: "“What is the hardest lesson you’ve had to learn?”",
              phrases: ["The hardest lesson was…", "It cost me…, but it taught me…", "I carry it with me as…"]),
        .init(id: "wis-fail", topic: .wisdom, text: "“What would you attempt if you knew you couldn’t fail?”",
              phrases: ["I’d attempt…", "And honestly, the fear of failing…", "Perhaps the real question is…"]),
        .init(id: "wis-admire", topic: .wisdom, text: "“Who do you admire, and why?”",
              phrases: ["I admire… for…", "What strikes me most is…", "It reminds me that…"]),
        .init(id: "wis-remembered", topic: .wisdom, text: "“What would you like to be remembered for?”",
              phrases: ["I’d like to be remembered as someone who…", "Not for…, but for…", "That, to me, is…"]),
        .init(id: "wis-time", topic: .wisdom, text: "“How do you decide what is worth your time?”",
              phrases: ["I ask myself whether…", "Time is the one thing…", "So I say no to…"]),
        .init(id: "wis-finish", topic: .wisdom, text: "“Why do some people finish what they start, and others don’t?”",
              phrases: ["In my experience,…", "It comes down to…", "Discipline outlasts…"]),
        .init(id: "wis-ambition", topic: .wisdom, text: "“Is ambition a virtue or a burden?”",
              phrases: ["It can be both.", "Ambition serves us when…", "It becomes a burden when…"]),
        .init(id: "wis-good-life", topic: .wisdom, text: "“What does a good life mean to you?”",
              phrases: ["A good life, I think, is…", "It has less to do with… than with…", "I’d hope to look back and…"]),
        .init(id: "wis-influence", topic: .wisdom, text: "“If you were given great influence, what would you do with it?”",
              phrases: ["I’d use it carefully.", "The first thing I’d do is…", "Influence is only worth…"]),
        .init(id: "wis-luck", topic: .wisdom, text: "“How much of success is luck?”",
              phrases: ["More than we admit.", "Luck opens the door, but…", "What we control is…"]),
        .init(id: "wis-leader", topic: .wisdom, text: "“What makes someone worth following?”",
              phrases: ["People follow…", "Above all, it’s…", "The best leaders I’ve seen…"]),
        .init(id: "wis-failure", topic: .wisdom, text: "“How do you think about failure?”",
              phrases: ["I see failure as…", "It’s information, not…", "What matters is what you do next."]),
        .init(id: "wis-why", topic: .wisdom, text: "“Why do you do what you do?”",
              phrases: ["At its heart, it’s because…", "What keeps me going is…", "I hope it leads to…"]),
        .init(id: "wis-problem", topic: .wisdom, text: "“If you could solve one problem in the world, which would it be?”",
              phrases: ["I’d choose…", "Because so much else depends on it.", "The first step would be…"]),
        .init(id: "wis-future", topic: .wisdom, text: "“What do you think the world will look like in twenty years?”",
              phrases: ["I’m cautiously optimistic.", "I expect…", "What will matter most is…"]),
        .init(id: "wis-discipline", topic: .wisdom, text: "“What does discipline give you that motivation can’t?”",
              phrases: ["Motivation comes and goes;…", "Discipline is…", "It’s a quiet kind of freedom."]),
        .init(id: "wis-self", topic: .wisdom, text: "“When do you feel most like yourself?”",
              phrases: ["I feel most like myself when…", "There’s a stillness in…", "It tells me…"]),
        .init(id: "wis-trust", topic: .wisdom, text: "“How do you decide whom to trust?”",
              phrases: ["I watch what people do when…", "Trust is earned slowly…", "And I try to be worthy of it myself."]),
        .init(id: "wis-anyone", topic: .wisdom, text: "Someone says, “If anyone can do it, you can.” Respond with quiet grace.",
              phrases: ["That’s very kind of you.", "I’ll give it everything I have.", "And I won’t be doing it alone."]),
        // Interview
        .init(id: "int-about", topic: .interview, text: "“Tell me a little about yourself.”",
              phrases: ["At the moment I’m focused on…", "What drives me is…", "That’s led me to…"]),
        .init(id: "int-why", topic: .interview, text: "“Why are you interested in this opportunity?”",
              phrases: ["What drew me to this is…", "It aligns closely with…", "I’d welcome the chance to…"]),
        .init(id: "int-weak", topic: .interview, text: "“What would you say is your greatest weakness?”",
              phrases: ["Something I’ve been working on is…", "I’ve learnt to…", "As a result, I now…"]),
        .init(id: "int-strength", topic: .interview, text: "“What’s a strength you’d bring to the team?”",
              phrases: ["I’d say I’m particularly good at…", "For instance,…", "Which means I can…"]),
        .init(id: "int-challenge", topic: .interview, text: "“Describe a challenge you faced and how you handled it.”",
              phrases: ["The situation was…", "My approach was to…", "In the end,…, and I learnt…"]),
        .init(id: "int-disagree", topic: .interview, text: "“Tell me about a time you disagreed with someone. What happened?”",
              phrases: ["I understood their view, but…", "We found common ground by…", "Looking back,…"]),
        .init(id: "int-five", topic: .interview, text: "“Where do you see yourself in five years?”",
              phrases: ["I’d like to have developed…", "Ideally, I’ll be…", "Along the way, I hope to…"]),
        .init(id: "int-questions", topic: .interview, text: "“Do you have any questions for us?”",
              phrases: ["I’m curious about…", "How would you describe…", "What does success look like in…"]),
        .init(id: "int-proud", topic: .interview, text: "“What’s something you’re genuinely proud of?”",
              phrases: ["One thing I’m proud of is…", "It mattered to me because…", "It taught me…"]),
        // Senior people
        .init(id: "sen-intro", topic: .senior, text: "You’re introduced to a CEO at an event. Introduce yourself in two sentences.",
              phrases: ["It’s a pleasure to meet you.", "I’m… and I’m currently…", "I’ve followed your work on…"]),
        .init(id: "sen-ai", topic: .senior, text: "A senior executive asks: “What do you make of AI?” Give a calm, considered view.",
              phrases: ["On balance, I think…", "What interests me most is…", "The real question, I suspect, is…"]),
        .init(id: "sen-thanks", topic: .senior, text: "Thank someone important for their time at the end of a meeting.",
              phrases: ["Thank you for making the time.", "I found it genuinely valuable, particularly…", "I’ll follow up on…"]),
        .init(id: "sen-unknown", topic: .senior, text: "Someone senior asks you something you don’t know. Respond with poise.",
              phrases: ["That’s a good question — I’m not certain.", "My understanding is…, but I’d want to confirm.", "Let me find out and come back to you."]),
        .init(id: "sen-follow", topic: .senior, text: "Ask a thoughtful follow-up question to someone who has just told you about their career.",
              phrases: ["What prompted you to…?", "Looking back, what would you…?", "How did you decide…?"]),
        .init(id: "sen-opinion", topic: .senior, text: "You’re asked for your honest opinion on a plan you have doubts about. Share it tactfully.",
              phrases: ["I can see the appeal of…", "My one reservation is…", "Would it be worth considering…?"]),
        .init(id: "sen-small", topic: .senior, text: "Start a conversation with a guest speaker after their talk.",
              phrases: ["I really enjoyed your point about…", "It made me wonder…", "May I ask…?"]),
        // Rephrase
        .init(id: "rep-dunno", topic: .rephrase, text: "Say this professionally: “I dunno, it’s kinda not my thing.”",
              phrases: ["I’m less familiar with that area.", "It isn’t my particular strength, but…", "I’d be glad to learn."]),
        .init(id: "rep-late", topic: .rephrase, text: "Say this professionally: “Sorry I’m late, the train was a mess.”",
              phrases: ["My apologies for the delay.", "I was held up by…", "Thank you for your patience."]),
        .init(id: "rep-wrong", topic: .rephrase, text: "Say this tactfully: “That’s wrong.”",
              phrases: ["I see it slightly differently.", "I wonder whether…", "Could we look at…?"]),
        .init(id: "rep-busy", topic: .rephrase, text: "Say this professionally: “I can’t, I’ve got too much on.”",
              phrases: ["I’d like to help, but my plate is full at the moment.", "Could we revisit this on…?", "If it helps, I could…"]),
        .init(id: "rep-like", topic: .rephrase, text: "Say this without fillers: “So, like, basically, it was, um, really good?”",
              phrases: ["It was excellent.", "What stood out was…", "In short,…"]),
        .init(id: "rep-help", topic: .rephrase, text: "Say this confidently: “Um, sorry, could you maybe help me with this, if that’s okay?”",
              phrases: ["Would you be able to help me with…?", "I’d appreciate your input on…", "When you have a moment,…"]),
        .init(id: "rep-nope", topic: .rephrase, text: "Say this graciously: “Nah, I don’t want to.”",
              phrases: ["Thank you for thinking of me, but…", "I’ll have to decline this time.", "I hope it goes well."]),
        // Explain
        .init(id: "exp-study", topic: .explain, text: "Explain what you’re studying to someone outside the field in 30 seconds.",
              phrases: ["In essence, it’s about…", "Think of it as…", "The reason it matters is…"]),
        .init(id: "exp-book", topic: .explain, text: "Summarise the last book you read in three sentences.",
              phrases: ["The central argument is…", "The author illustrates this through…", "What stayed with me was…"]),
        .init(id: "exp-idea", topic: .explain, text: "Explain an idea you find fascinating so that anyone could follow it.",
              phrases: ["Here’s the simple version:…", "For example,…", "Which is why…"]),
        .init(id: "exp-decision", topic: .explain, text: "Explain a decision you made recently and the reasoning behind it.",
              phrases: ["I weighed up…", "Ultimately, I chose… because…", "In hindsight,…"]),
        .init(id: "exp-steps", topic: .explain, text: "Explain how to do something you’re good at, in clear steps.",
              phrases: ["First,…", "Once that’s done,…", "The key thing to remember is…"]),
        // Composure
        .init(id: "com-challenge", topic: .composure, text: "Someone sharply challenges your idea in a meeting. Respond calmly.",
              phrases: ["That’s a fair challenge.", "Let me explain my thinking.", "I’m open to adjusting it if…"]),
        .init(id: "com-mistake", topic: .composure, text: "You’ve made a mistake that affected others. Own it, briefly and calmly.",
              phrases: ["That was my oversight.", "Here’s what I’ve done to fix it:…", "Going forward, I’ll…"]),
        .init(id: "com-interrupt", topic: .composure, text: "You keep being interrupted. Politely hold the floor.",
              phrases: ["If I could just finish this point…", "I’ll be brief.", "I’d love to hear your thoughts in a moment."]),
        .init(id: "com-blank", topic: .composure, text: "Your mind goes blank mid-answer. Recover gracefully.",
              phrases: ["Let me gather my thoughts for a moment.", "To put it another way,…", "The key point is…"]),
        .init(id: "com-criticism", topic: .composure, text: "You receive blunt criticism. Respond with composure.",
              phrases: ["Thank you for being direct.", "Could you tell me more about…?", "That’s useful — I’ll work on it."]),
        // Persuade
        .init(id: "per-tool", topic: .persuade, text: "Convince a group to try a new way of doing something.",
              phrases: ["What I’m proposing is…", "The main benefit is…", "Could we trial it for…?"]),
        .init(id: "per-extension", topic: .persuade, text: "Ask a teacher or manager for more time on something, persuasively.",
              phrases: ["I want to do this properly, so…", "Would it be possible to…?", "In return, I can…"]),
        .init(id: "per-you", topic: .persuade, text: "In 20 seconds, make the case for why you should be chosen.",
              phrases: ["What I’d bring is…", "I’ve already shown this by…", "You can count on me to…"]),
        .init(id: "per-cause", topic: .persuade, text: "Persuade someone to support a cause you care about.",
              phrases: ["This matters because…", "Even a small step, like…, makes a difference.", "Would you consider…?"]),
    ]
}
