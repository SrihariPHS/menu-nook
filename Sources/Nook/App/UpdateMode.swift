import NookCore

nonisolated enum UpdateMode: String, Choice {
    case automatic, notify, off
    var label: String { ["Automatically", "Tell me", "Off"][Self.allCases.firstIndex(of: self)!] }
}
