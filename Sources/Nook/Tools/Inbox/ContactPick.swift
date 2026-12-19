import AppKit
import Contacts
import ContactsUI
import NookCore

/// macOS's own contact list. You pick one number or address and Nook is given that and nothing else,
/// so it needs no access to your contacts.
final class ContactPick: NSObject, CNContactPickerDelegate {
    static let shared = ContactPick()
    private var picker: CNContactPicker?
    private var done: ((String, String) -> Void)?

    func show(for service: MessageService, _ done: @escaping (_ name: String, _ handle: String) -> Void) {
        guard let window = NSApp.windows.first(where: { $0.title == "Nook Notch" && $0.isVisible }), let view = window.contentView else { return }
        let picker = CNContactPicker()
        picker.displayedKeys = service == .teams || service == .email ? [CNContactEmailAddressesKey] : service == .messages ? [CNContactPhoneNumbersKey, CNContactEmailAddressesKey] : [CNContactPhoneNumbersKey]
        picker.delegate = self
        (self.picker, self.done) = (picker, done)
        AppModel.shared.notch.picking = true
        let p = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        picker.showRelative(to: NSRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16), of: view, preferredEdge: .maxY)
    }

    func contactPicker(_ picker: CNContactPicker, didSelect property: CNContactProperty) {
        let value = (property.value as? CNPhoneNumber)?.stringValue ?? property.value as? String ?? ""
        done?(CNContactFormatter.string(from: property.contact, style: .fullName) ?? "", value)
        picker.close()
    }
    func contactPickerDidClose(_ picker: CNContactPicker) {
        (self.picker, done) = (nil, nil)
        // The click that closed it may have been anywhere.
        DispatchQueue.main.async { AppModel.shared.notch.picking = false }
    }
}
