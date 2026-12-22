import AppKit
import NookCore

// The Mac's on-device model has no counterpart that every Windows PC has. Nook works without it, as it does on a Mac
// where Apple Intelligence is off: answers are kept, and quotes from your books are chosen by their shape alone.

final class LanguageModelSession { func prewarm() {} }
enum SpeakCoach {
    static func session() -> LanguageModelSession { LanguageModelSession() }
    static var available: Bool { false }
    static var unavailableReason: String? { "Feedback needs a language model on the computer, which Windows doesn’t have yet. Your answers are still kept, and you can read them back in History." }
}
enum WisdomJudge {
    static func pick(_ lines: [String]) async -> [String] { lines }
    static func spelledRight(_ s: String) -> Bool { Windows.values("words.spelled", ["text": s])["ok"] == nil || Windows.values("words.spelled", ["text": s]).yes("ok") }
}
