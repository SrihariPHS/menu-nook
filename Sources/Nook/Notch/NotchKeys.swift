import AppKit
import SwiftUI

/// What ↑, ↓ and Return do on a page. Left and right always change page.
struct PageKeys {
    /// +1 for down, -1 for up.
    let move: @MainActor (Int) -> Void
    /// False when there was nothing to do, so Return goes to whatever else wants it.
    var enter: (@MainActor () -> Bool)?
}

extension View {
    /// Registers this page's (or one Home tile's) up, down and Return.
    func pageKeys(_ id: String, move: @escaping @MainActor (Int) -> Void, enter: (@MainActor () -> Bool)? = nil) -> some View {
        modifier(TakesKeys(id: id, keys: PageKeys(move: move, enter: enter)))
    }
}

private struct TakesKeys: ViewModifier {
    let id: String, keys: PageKeys
    @Environment(\.previewing) private var previewing
    // A copy shown for arranging must not take Home's keys.
    func body(content: Content) -> some View { content.onAppear { if !previewing { AppModel.shared.notch.keys[id] = keys } } }
}

extension NSView {
    /// The first list inside that has somewhere to scroll.
    var scroller: NSScrollView? {
        if let s = self as? NSScrollView, let doc = s.documentView, doc.frame.height > s.contentSize.height + 1 { return s }
        for view in subviews { if let s = view.scroller { return s } }
        return nil
    }
}
