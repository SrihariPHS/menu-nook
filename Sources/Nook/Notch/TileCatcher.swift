import AppKit
import NookCore
import SwiftUI

/// AppKit view over a tile: one place that tells click, drag, right-click and file drop apart.
/// AppKit keeps sending `mouseDragged` to the view that got `mouseDown`, even outside the
/// window, which is what lets a timer drag continue across the whole screen.
struct TileCatcher: NSViewRepresentable {
    var id: String
    var enabled = true
    var onPress: (Bool) -> Void
    var onClick: (NSRect?) -> Void
    var menu: () -> NSMenu?
    var drag: (NSRect) -> (any DragHandler)?
    var acceptsDrop: ([URL]) -> Bool
    var drop: ([URL]) -> Void
    var receivesDrops = true
    var dragEnded: (() -> Void)?
    var dragFromPoint: ((NSPoint) -> (any DragHandler)?)?
    /// Pulled sideways instead, for what can be moved along a row.
    var slide: (() -> (any DragHandler)?)?

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) {
        if view.handlers?.id != id || view.handlers?.receivesDrops != receivesDrops {
            if receivesDrops { view.registerForDraggedTypes(id == "float" ? FloatDrop.types : [.fileURL]) }
            else { view.unregisterDraggedTypes() }
        }
        view.handlers = self
    }

    final class CatcherView: NSView {
        var handlers: TileCatcher?
        private var press: (point: NSPoint, tile: NSRect)?
        private var handler: (any DragHandler)?
        private var moved = false
        private var dragStarted = false, sliding = false
        private let dragThreshold: CGFloat = 4

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.fileURL])
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        private var screenRect: NSRect? { window.map { $0.convertToScreen(convert(bounds, to: nil)) } }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            handlers?.enabled == false ? nil : super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window, let tile = screenRect else { return }
            press = (window.convertPoint(toScreen: event.locationInWindow), tile)
            moved = false
            (dragStarted, sliding) = (false, false)
            handlers?.onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press, let point = window?.convertPoint(toScreen: event.locationInWindow) else { return }
            let dx = point.x - press.point.x
            let down = press.point.y - point.y
            if !moved, hypot(dx, down) > dragThreshold {
                moved = true
                handlers?.onPress(false)
            }
            // A sideways move cancels a Timer click, but only a downward pull starts the ruler.
            // Once pulling, sideways movement can still adjust the timer's scale.
            if moved, !dragStarted, abs(dx) > abs(down), let along = handlers?.slide?() {
                (dragStarted, handler, sliding) = (true, along, true)
            }
            if moved, !dragStarted,
               handlers?.id != "timer" || (down > dragThreshold && down >= abs(dx)) {
                dragStarted = true
                handler = handlers?.dragFromPoint?(press.point) ?? handlers?.drag(press.tile)
            }
            handler?.update(to: point)
        }

        override func mouseUp(with event: NSEvent) {
            guard let press, let point = window?.convertPoint(toScreen: event.locationInWindow) else { return }
            self.press = nil
            let handler = self.handler
            self.handler = nil
            handlers?.onPress(false)
            if let handler {
                handler.update(to: point)
                handler.end()
                if !sliding { handlers?.dragEnded?() }
            } else if !moved, hypot(point.x - press.point.x, point.y - press.point.y) <= dragThreshold {
                handlers?.onClick(screenRect)
            }
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, let handler { // Esc mid-drag
                handler.cancel()
                self.handler = nil
                if !sliding { handlers?.dragEnded?() }
            } else {
                super.keyDown(with: event)
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            guard let menu = handlers?.menu() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        private func urls(_ info: NSDraggingInfo) -> [URL] {
            if handlers?.id == "float" { return FloatDrop.links(info.draggingPasteboard) }
            return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            handlers?.acceptsDrop(urls(sender)) == true ? .copy : []
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let u = urls(sender)
            guard handlers?.acceptsDrop(u) == true else { return false }
            handlers?.drop(u)
            return true
        }
    }
}
