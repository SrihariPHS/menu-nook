import NookCore

nonisolated enum ActivityPlace: String, Choice {
    case beside, below
    var label: String { self == .beside ? "Beside the camera" : "Below the camera" }
}

nonisolated enum NotchOpening: String, Choice {
    case pour, bloom
    var label: String { self == .pour ? "Pour down" : "Grow outward" }
    static var now: Hood.Opening { current(Pref.notchOpening) == .pour ? .pour : .bloom }
}
