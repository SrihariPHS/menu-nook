import AppKit
import SwiftUI
let qaPasteboard = NSPasteboard.withUniqueName()
@MainActor var qaScrolling = false
@MainActor var qaPointer = NSPoint(x: 5, y: 5)
struct QAProbe: ViewModifier {
    final class Item { var frame = CGRect.zero, presses = 0, label = "", visible = true, enabled = true }
    @MainActor static var live: [UUID: Item] = [:]
    let pressed: Bool
    @State private var id = UUID()
    @State private var item = Item()
    @Environment(\.qaLabel) private var label
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { item.frame = $0 }
            .onAppear { item.label = label; item.enabled = enabled; Self.live[id] = item }.onDisappear { Self.live[id] = nil }
            .onChange(of: label) { item.label = label }.onChange(of: enabled) { item.enabled = enabled }
            .onChange(of: pressed) { if pressed { item.presses += 1 } }
    }
}
extension EnvironmentValues { @Entry var qaLabel = "" }
enum QATiles {
    @MainActor static func walk(_ v: NSView, _ f: (NSView) -> Void) { f(v); v.subviews.forEach { walk($0, f) } }
    @MainActor static func frame(_ id: String, in host: NSView, below: Bool = true) -> CGRect? {
        var found: [CGRect] = []
        walk(host) { v in if let c = v as? TileCatcher.CatcherView, c.handlers?.id == id, c.window != nil { let r = c.convert(c.bounds, to: nil); found.append(CGRect(x: r.minX, y: host.frame.height - r.maxY, width: r.width, height: r.height)) } }
        return found.sorted { $0.minY < $1.minY }.first { ($0.minY > AppModel.shared.notch.state.size.height - 4) == below }
    }
    @MainActor static func dial(in host: NSView) -> CGRect? {
        var found: CGRect?
        walk(host) { v in if let c = v as? ScrollCatcher.Catcher, c.sideways, !c.visibleRect.isEmpty { let r = c.convert(c.bounds, to: nil); found = CGRect(x: r.minX, y: Q.host.frame.height - r.maxY, width: r.width, height: r.height) } }
        return found
    }
    @MainActor static func clip(in host: NSView) -> CGRect? {
        var found: CGRect?
        walk(host) { v in if let c = v as? ScrollCatcher.Catcher, !c.sideways { let r = c.convert(c.bounds, to: nil); found = CGRect(x: r.minX, y: host.frame.height - r.maxY, width: r.width, height: r.height) } }
        return found
    }
}
extension NotchController { func pageEnter() { _ = keys["home"]?.enter?() } }
extension NotchHost {
    var qaMeasured: CGSize? { qaShown?.rootView.measured.size }
    var qaDrawn: CGSize { qaPath?.boundingBoxOfPath.size ?? .zero }
    var qaOffset: CGFloat { qaShown?.superview?.frame.origin.x ?? 0 }
}
