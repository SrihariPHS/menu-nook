import SwiftUI

/// One of today's events, for the agenda above Plan's list.
struct AgendaEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let color: Color
    /// Its call, if it has one.
    var join: URL? = nil
    /// From a little before it starts until it ends.
    var joinsNow: URL? { start.timeIntervalSinceNow < 15 * 60 && end > .now ? join : nil }
}
