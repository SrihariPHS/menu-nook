import AppKit
import NookCore
import SwiftUI

/// On a Mac this is Plan's connection to Reminders and Calendar. Windows gives apps no such list to join, so Plan keeps
/// everything itself.
@Observable
final class PlanLinks {
    let agenda: [AgendaEvent] = [], problem: String? = nil
    @ObservationIgnored let applying = false
    func start(_ plan: PlanTool) {}
    func syncSoon(_ delay: Double = 0.8) {}
    func removed(_ item: PlanItem) {}
    static func join(_ url: URL) { AppModel.shared.notch.hide(); NSWorkspace.shared.open(url) }
    static func openInCalendar(_ event: AgendaEvent) {}
    static func link(_ id: UUID) -> URL? { URL(string: "nook://plan/open?arg=\(id.uuidString)") }
    var debugLines: [String] { [] }
}
