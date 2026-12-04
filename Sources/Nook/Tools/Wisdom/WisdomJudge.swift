import AppKit
import FoundationModels

@Generable
struct WisdomPicks {
    @Guide(description: "The numbers of the sentences that are wisdom; empty if none are")
    var keep: [Int]
}

/// The last sieve for lines found in books. The pattern filter (NookCore `Wisdom.aphorisms`)
/// finds sentences shaped like aphorisms; this keeps only the ones that read as wisdom.
/// Runs on this Mac, and only when a line is due.
enum WisdomJudge {
    static func pick(_ lines: [String]) async -> [String] {
        let lines = lines.filter(spelledRight)
        guard !lines.isEmpty, Pref.bool(Pref.useAI), SystemLanguageModel.default.isAvailable else { return lines }
        let numbered = lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
            You choose lines worth remembering. Keep only sentences that state a timeless, general \
            principle about life, work, wealth, character or the mind, and that make complete sense on \
            their own, out of context. Reject anything about a particular person, group or event, narration, \
            description, examples, remarks about the book itself, and anything ordinary.
            """)
        do {
            let picks = try await session.respond(to: "Sentences:\n\(numbered)\n\nWhich numbers are wisdom?",
                                                  generating: WisdomPicks.self).content.keep
            return Set(picks).sorted().compactMap { lines.indices.contains($0 - 1) ? lines[$0 - 1] : nil }
        } catch {
            return [] // the next line that's due tries again
        }
    }

    /// Some PDFs lose ligatures ("science ction"); a broken word means a broken line.
    static func spelledRight(_ s: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: s, startingAt: 0).location == NSNotFound
    }
}
