import NookCore

nonisolated enum RehideMode: String, Choice {
    case smart, timed, manual
    var label: String {
        switch self {
        case .smart: "When I'm done"
        case .timed: "After a while"
        case .manual: "When I click again"
        }
    }
    var policy: RehidePolicy { RehidePolicy(rawValue: rawValue)! }
}

nonisolated enum NewIcons: String, Choice {
    case shown, hidden
    var label: String { self == .shown ? "Shown" : "Hidden" }
}
