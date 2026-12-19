import AppKit
import NookCore
import SwiftUI

/// Borderless, non-activating panel: takes keystrokes (Esc, typing a time) without stealing
/// focus from the app you're working in — the Spotlight trick.
class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// ⌘W, when it should differ from Esc (floating windows: Esc belongs to the page).
    var onClose: (() -> Void)?
    /// Keys before anything else sees them (a floating video's space, arrows, M). True: handled.
    var onKey: ((NSEvent) -> Bool)?
    var onScroll: ((NSEvent) -> Bool)?
    var onModifiersChanged: ((NSEvent.ModifierFlags) -> Void)?
    /// ⌘V with no text field focused (Float: a copied link floats at once). True: handled.
    var onPaste: (() -> Bool)?

    init(resizable: Bool = false) {
        var mask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        if resizable { mask.insert(.resizable) }
        super.init(contentRect: .zero, styleMask: mask, backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    /// Takes the keyboard only when Nook asks or you click in it. When one of Nook's windows closes (the reader),
    /// AppKit hands the keyboard to the next one it finds: the notch or a floating video must not take it from the app you're in.
    var keyOnlyWhenAsked = true
    private var asked = false

    override var canBecomeKey: Bool { !keyOnlyWhenAsked || asked }
    override var canBecomeMain: Bool { false }
    override func makeKey() { asked = true; super.makeKey() }
    override func makeKeyAndOrderFront(_ sender: Any?) { asked = true; super.makeKeyAndOrderFront(sender) }
    override func resignKey() { super.resignKey(); asked = false }

    /// Content for a window Nook sizes itself from the content's size (cards). The hosting
    /// view never resizes the window on its own (by default it does, at once and pinned top-left,
    /// fighting Nook's own timing), and the content sits pinned to the window's top in a frame
    /// exactly the window's size. Centred instead, every resize re-centred it: the content jumped
    /// half the change, slid back, and got clipped. Checked by scripts/frame-check.sh.
    func host(_ view: some View) {
        let host = NSHostingView(rootView: view.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = host
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// ⌘, opens Settings and ⌘W closes, from any Nook panel (Nook has no app menu to do it).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The page's own keys first: ⌘Z there can mean what was just deleted, not the empty search field.
        (event.type == .keyDown && onKey?(event) == true) || command(event) || super.performKeyEquivalent(with: event)
    }

    /// Nook is never the active app, so AppKit may skip the key-equivalent pass: catch them here too.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { asked = true }
        if event.type == .scrollWheel, onScroll?(event) == true { return }
        if event.type == .flagsChanged { onModifiersChanged?(event.modifierFlags) }
        if event.type == .keyDown, onKey?(event) == true || command(event) { return }
        super.sendEvent(event)
    }

    private func command(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Nook has no Edit menu, so cut, copy, paste (dictation apps paste), select all and undo
        // are sent to the focused field here.
        let edit: Selector? = switch (event.charactersIgnoringModifiers?.lowercased(), mods) {
        case ("x", .command): #selector(NSText.cut(_:))
        case ("c", .command): #selector(NSText.copy(_:))
        case ("v", .command): #selector(NSText.paste(_:))
        case ("a", .command): #selector(NSText.selectAll(_:))
        case ("z", .command): Selector(("undo:"))
        case ("z", [.command, .shift]): Selector(("redo:"))
        default: nil
        }
        if (edit == #selector(NSText.paste(_:)) || (mods == .control && event.keyCode == 9)), let onPaste {
            // Keep ordinary paste when the person is editing part of a link.
            let field = firstResponder as? NSTextView
            if (field == nil || field?.string.isEmpty == true || field?.selectedRange().length == field?.string.utf16.count),
               onPaste() { return true }
        }
        if let edit { return NSApp.sendAction(edit, to: nil, from: self) }
        guard mods == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case ",":
            AppModel.shared.settings.show()
        case "w":
            guard let close = onClose ?? onEscape else { return false }
            close()
        default: return false
        }
        return true
    }
}
