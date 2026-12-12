import Foundation

/// One subtitle line on screen from `start` to `end` (seconds).
public struct Cue: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// SubRip (.srt) and WebVTT (.vtt) files, read into cues sorted by start.
public enum Subtitles {
    public static func parse(_ raw: String) -> [Cue] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timing].components(separatedBy: "-->")
            guard parts.count == 2, let start = time(parts[0]),
                  let end = time(parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "") else { continue }
            let body = lines[(timing + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            cues.append(Cue(start: start, end: end, text: clean(body)))
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// `00:01:02,500`, `01:02.500`, `1:02:03.5`.
    static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = t.split(separator: ":").map(String.init)
        guard (2...3).contains(parts.count), let sec = Double(parts.last!) else { return nil }
        let nums = parts.dropLast().compactMap(Int.init)
        guard nums.count == parts.count - 1 else { return nil }
        return nums.reduce(0) { $0 * 60 + Double($1) } * 60 + sec
    }

    /// Drops styling tags (`<i>`, `<c.yellow>`, `{\an8}`), keeps line breaks.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
    }

    /// The text showing at `t` (several overlapping cues are joined), or "".
    public static func text(at t: Double, in cues: [Cue]) -> String {
        // Cues start in order: find the last one starting at or before t, then look back a little
        // for overlaps (long cues that are still showing).
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= t { lo = mid + 1 } else { hi = mid }
        }
        var shown: [String] = []
        var i = lo - 1
        while i >= 0, lo - i <= 8 {
            if cues[i].start <= t, t < cues[i].end { shown.insert(cues[i].text, at: 0) }
            i -= 1
        }
        return shown.joined(separator: "\n")
    }

    /// Every moment the text can change, for a player that only wakes at those times.
    public static func boundaries(_ cues: [Cue]) -> [Double] {
        Array(Set(cues.flatMap { [$0.start, $0.end] })).sorted()
    }
}
