import Foundation
import FoundationModels
import NookCore

/// Coaching runs on Apple's on-device model: private, free, offline, and it only wakes when
/// you submit an answer (nothing runs in the background).
@Generable
struct SpeakFeedback {
    @Guide(description: "The answer rewritten as the speaker could say it aloud, in the voice the instructions describe: same meaning and facts, first person, natural spoken English, no jargon or clichés, at most about 90 words")
    var polished: String
    @Guide(description: "Two to four words or short phrases taken from the rewrite that are worth adopting", .count(2...4))
    var phrases: [SpeakFeedbackPhrase]
    @Guide(description: "One specific, kind suggestion for next time about structure, tone, pace or filler words, in one sentence")
    var tip: String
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

    static func instructions(_ tone: SpeakTone) -> String {
        let shared = """
        They answered a practice question by typing or dictating, so expect missing punctuation and \
        filler words. Rewrite the answer as they could say it aloud. Keep their meaning, views and \
        facts; never invent achievements or details they didn't give. Be warm and specific.
        """
        return switch tone {
        case .wise: """
            You coach someone learning to speak with calm, measured wisdom: the composed, unhurried \
            voice of someone who knows what they're doing and doesn't need to prove it. Speak with \
            quiet certainty: declarative sentences, no hedging (no "I think", "maybe", "kind of"). \
            Prefer principles to specifics; keep it compressed and a little open-ended, like an \
            aphorism that rewards a second thought: vague, but solid. If the answer is short or a \
            single line, keep its spirit and extrapolate it into two to four sentences: state the \
            principle, turn it once (a contrast, an inversion or a consequence), and land on a line \
            worth remembering. If they echo a famous saying, keep the idea but make the words their \
            own. Words should be precise and quietly elevated, never grand: no hype, slang or \
            clichés. \(shared)
            """
        case .crisp: """
            You coach someone practising how to speak clearly and professionally, as they would in an \
            interview or with senior, high-profile people. Prefer short, well-shaped sentences and \
            precise, natural words; lead with the point. \(shared)
            """
        }
    }

    static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: instructions(SpeakTone(rawValue: Pref.string(Pref.speakTone)) ?? .wise))
    }

    static func prompt(question: String, answer: String) -> String {
        "Practice question: \(question)\n\nTheir answer: \(answer)"
    }

    static func describe(_ error: any Error) -> String {
        switch error as? LanguageModelSession.GenerationError {
        case .guardrailViolation?: "The coach couldn't respond to that one. Try rewording it."
        case .exceededContextWindowSize?: "That answer is too long to coach in one go. Try a shorter one."
        default: "Couldn't coach this answer: \(error.localizedDescription)"
        }
    }
}
