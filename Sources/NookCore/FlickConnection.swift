/// How far Nook has got with Flick.
/// `old` is one from before it could be shown here. `asking` waits for you to allow Nook in Flick. `stuck` is open and doesn't answer.
public enum FlickStage: Equatable, Sendable { case missing, off, opening, old, stuck, asking, refused, on }

/// The state shown for Flick on its card. Connected is only ever said once the two have spoken.
public enum FlickConnectionState: Equatable, Sendable {
    case closed, opening, waiting, refused, stuck, old, on

    public init(_ stage: FlickStage, settingUp: Bool) {
        self = switch stage {
        case .on: .on
        case .old: .old
        case .stuck: .stuck
        case .refused: .refused
        case .asking: .waiting
        case .opening: settingUp ? .waiting : .opening
        case .off, .missing: .closed
        }
    }
}

public enum FlickReach {
    /// How long to leave between tries while Flick starts. The first start after an update can take ten seconds, while macOS looks it over.
    public static let waits = [0.15, 0.3, 0.6, 1.2, 2.4, 4, 6]
    /// The next wait, or none when it has been given long enough. One that is older than Nook's own isn't waited for as long.
    public static func wait(after tries: Int, outdated: Bool) -> Double? {
        tries >= 0 && tries < (outdated ? 5 : waits.count) ? waits[tries] : nil
    }
    /// Whether the open one is older than the one Nook brought. The first ones didn't say which they were.
    public static func outdated(_ open: String?, than brought: String?) -> Bool {
        guard let brought else { return false }
        guard let open else { return true }
        func parts(_ v: String) -> [Int] { v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let a = parts(open), b = parts(brought)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}
