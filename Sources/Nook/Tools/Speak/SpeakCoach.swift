import Foundation
import FoundationModels
import NookCore

/// Coaching runs on Apple's on-device model: private, free, offline, and it only wakes when
/// you submit an answer (nothing runs in the background).
@Generable
struct SpeakFeedback {
    @Guide(description: "The answer rewritten as the speaker could say it aloud, in the voice and form the instructions describe: same meaning and facts, natural spoken English, no jargon or clichés, at most about 90 words")
    var polished: String
    @Guide(description: "Two to four words or short phrases taken from the rewrite that are worth adopting", .count(2...4))
    var phrases: [SpeakFeedbackPhrase]
    @Guide(description: "One specific, kind suggestion for next time about structure, tone, pace or filler words, in one sentence")
    var tip: String
}

@Generable
struct SpeakCheck {
    @Guide(description: "Four questions that pin down what they mean and how they want it to sound, each about a different part of their answer", .count(4))
    var questions: [SpeakCheckQuestion]
}

@Generable
struct SpeakCheckQuestion {
    @Guide(description: "A plain, everyday question under 12 words, like: Which is closest to why people quit?")
    var question: String
    @Guide(description: "Sayings: each a complete sentence of 7 to 16 plain words that someone could say aloud and quote, putting that part of their point. Every one agrees with them; they differ in emphasis and feel", .count(2...3))
    var choices: [String]
}

@Generable
struct SpeakFeedbackPhrase {
    @Guide(description: "A word or short phrase from the rewrite")
    var term: String
    @Guide(description: "Why it works, under 12 words")
    var why: String
}

enum SpeakCoach {
    static var available: Bool { Pref.bool(Pref.useAI) && SystemLanguageModel.default.isAvailable }

    /// Why coaching can't run, in plain words, or nil if it can.
    static var unavailableReason: String? {
        if !Pref.bool(Pref.useAI) { return "Apple Intelligence is off in Settings › Advanced." }
        return switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings to get coaching."
        case .unavailable(.modelNotReady): "Apple Intelligence is still getting ready. Try again soon."
        case .unavailable: "Apple Intelligence isn't available right now."
        }
    }

    static func instructions(_ tone: SpeakTone, _ rewrite: SpeakRewrite) -> String {
        let shared = """
        They answered a practice question by typing or dictating, so expect missing punctuation, \
        misspellings and filler words. Rewrite the answer as they could say it aloud. Keep their \
        meaning, views and facts; never invent achievements or details they didn't give. Agree with \
        their view and make it stronger: never argue with it, soften it, hedge it or turn it around. \
        If they picked sayings, match their meaning and feel. Be warm and specific.
        """
        let close = """
        Stay close to their own words: keep their ideas in their order, keep the words and images \
        that work, and stay near their length. Say it the way they would on their best day: fix \
        grammar, spelling and filler, untangle awkward sentences, replace misused or clumsy words \
        with the plain word they were reaching for, and make the point land. Add no new ideas, \
        metaphors, examples or claims. Never hand back a sentence unchanged if it could be said \
        better. Someone who knows them should hear them, only clearer.
        """
        let saying = """
        Turn their main idea into a saying they could say in an interview and be quoted on: their \
        idea, cleaned, sharpened and lifted to a principle, said as a general truth. Two to four \
        short sentences, five at most, under 50 words in all. Speak with quiet certainty and punch: short declarative \
        sentences, plain strong words, no hedging. Make it quotable with one or two of these moves, \
        built from their own idea: a sharp contrast between two kinds of people or choices; two \
        lines that mirror each other; a turn that flips the expected; a dare or a condition and its \
        result. End on the line most worth remembering. Keep their key words where they work, add \
        no new claims or facts, and never copy these instructions or the example's words. \
        For example, someone who said "people who read a lot just know more and the ones who \
        don't kind of stay the same" might say: "Readers keep growing. Everyone else stays where \
        they stopped. Show me what you read, and I'll show you who you'll become."
        """
        let voice = switch tone {
        case .wise: """
            You coach someone learning to speak with calm, measured wisdom: the composed, unhurried \
            voice of someone who knows what they're doing and doesn't need to prove it. Speak with \
            quiet certainty: declarative sentences, no hedging (no "I think", "maybe", "kind of"). \
            Words should be precise and quietly elevated, never grand: no hype, slang or clichés.
            """
        case .crisp: """
            You coach someone practising how to speak clearly and professionally, as they would in an \
            interview or with senior, high-profile people. Prefer short, well-shaped sentences and \
            precise, natural words; lead with the point.
            """
        }
        let free = tone == .crisp ? "" : """
            Prefer principles to specifics; keep it compressed and a little open-ended, like an \
            aphorism that rewards a second thought. If the answer is short or a single line, keep its \
            spirit and extrapolate it into two to four sentences: state the principle, turn it once \
            (a contrast, an inversion or a consequence), and land on a line worth remembering. If they \
            echo a famous saying, keep the idea but make the words their own.
            """
        return switch rewrite {
        case .saying: "\(voice) \(saying) \(shared)"
        case .close: "\(voice) \(close) \(shared)"
        case .free: "\(voice) \(free) \(shared)"
        }
    }

    static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: instructions(
            SpeakTone(rawValue: Pref.string(Pref.speakTone)) ?? .wise,
            SpeakRewrite(rawValue: Pref.string(Pref.speakRewrite)) ?? .saying))
    }

    /// Before rewriting: what could their answer mean? Asked so the rewrite says what they meant.
    static func checkPrompt(question: String, answer: String) -> String {
        """
        Practice question: \(question)

        Their answer: \(answer)

        Don't rewrite yet. Ask four short, plain questions that show you what they're getting at \
        and how they want it to sound. For each, offer two or three sayings: complete, memorable \
        sentences in plain words, each putting one part of their point, all on their side, each \
        with a different emphasis or feel.
        """
    }

    /// The rewrite, with whatever they said they meant.
    static func prompt(question: String, answer: String, meant: [(String, String)] = []) -> String {
        let notes = meant.map { "- \($0.0) \($0.1)" }.joined(separator: "\n")
        return "Practice question: \(question)\n\nTheir answer: \(answer)"
            + (notes.isEmpty ? "" : "\n\nThe sayings they picked as closest to what they mean:\n\(notes)\n\nRewrite their answer so it says that and sounds like that: weave the spirit and best words of these sayings into one flowing answer that follows their own line of thought. Don't list the sayings one after another, and stay near the length of their answer.")
    }

    static func describe(_ error: any Error) -> String {
        switch error as? LanguageModelSession.GenerationError {
        case .guardrailViolation?: "The coach couldn't respond to that one. Try rewording it."
        case .exceededContextWindowSize?: "That answer is too long to coach in one go. Try a shorter one."
        default: "Couldn't coach this answer: \(error.localizedDescription)"
        }
    }
}
