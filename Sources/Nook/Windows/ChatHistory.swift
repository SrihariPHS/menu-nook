import AppKit
import NookCore

/// The Mac reads Messages' own file. Windows has no Messages, so there is never anything here.
@Observable
final class ChatHistory {
    static let shared = ChatHistory()
    let rows: [Conversation] = [], locked = false, loaded = false
    var unread: Int { 0 }
    var on: Bool { false }
    func watch(_ wanted: Bool) {}
    func settingChanged() {}
    func load() {}
    func askForNames() {}
    static func openAccess() {}
}
/// Windows' own list of people. You pick one, and Nook is given that and nothing else.
final class ContactPick: NSObject {
    static let shared = ContactPick()
    func show(for service: MessageService, _ done: @escaping (_ name: String, _ handle: String) -> Void) {
        AppModel.shared.notch.picking = true
        Windows.ask("people.pick", ["email": service == .teams || service == .email]) { found in
            AppModel.shared.notch.picking = false
            if let v = found as? [String: Any], let handle = v.text("handle") { done(v.text("name") ?? "", handle) }
        }
    }
}
