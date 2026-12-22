// The rest of AppKit that Nook's source mentions. Some of it does something here; some only has to exist, because the
// thing it belongs to (a menu bar, a camera housing) isn't on this system and is never reached.

// MARK: Pictures from vectors

/// A picture that is an outline, sharp at any size: the marks of the sites.
nonisolated final class Outline: Picture, @unchecked Sendable { let path: Path; init(_ p: Path, _ s: CGSize) { path = p; super.init(size: s) } }
extension Path {
    /// The `d` of an SVG path.
    init(svg d: String) {
        self.init()
        let u = Array(d.utf8)
        var i = 0, c = CGPoint.zero, start = CGPoint.zero, last = CGPoint.zero, cmd: UInt8 = 0
        func skip() { while i < u.count, u[i] == 32 || u[i] == 44 || u[i] == 10 || u[i] == 13 || u[i] == 9 { i += 1 } }
        func num() -> CGFloat {
            skip(); let s = i
            if i < u.count, u[i] == 45 || u[i] == 43 { i += 1 }
            var dot = false
            while i < u.count { let x = u[i]; if x >= 48, x <= 57 { i += 1 } else if x == 46, !dot { dot = true; i += 1 } else if x == 101 || x == 69 { i += 1; if i < u.count, u[i] == 45 { i += 1 } } else { break } }
            return CGFloat(Double(String(decoding: u[s..<i], as: UTF8.self)) ?? 0)
        }
        func flag() -> Bool { skip(); defer { i += 1 }; return i < u.count && u[i] == 49 }
        while true {
            skip()
            guard i < u.count else { break }
            if u[i] >= 65, u[i] != 101 { cmd = u[i]; i += 1 } else if cmd == 0 || cmd & 0xDF == 90 { break }
            let rel = cmd >= 97
            func pt() -> CGPoint { let x = num(), y = num(); return rel ? .init(x: c.x + x, y: c.y + y) : .init(x: x, y: y) }
            switch cmd & 0xDF {
            case 77: c = pt(); start = c; move(to: c); cmd = rel ? 108 : 76; last = c
            case 76: c = pt(); addLine(to: c); last = c
            case 72: let x = num(); c.x = rel ? c.x + x : x; addLine(to: c); last = c
            case 86: let y = num(); c.y = rel ? c.y + y : y; addLine(to: c); last = c
            case 67: let a = pt(), b = pt(), e = pt(); addCurve(to: e, control1: a, control2: b); c = e; last = b
            case 83: let a = CGPoint(x: 2 * c.x - last.x, y: 2 * c.y - last.y), b = pt(), e = pt(); addCurve(to: e, control1: a, control2: b); c = e; last = b
            case 81: let a = pt(), e = pt(); addQuadCurve(to: e, control: a); c = e; last = a
            case 65: let rx = abs(num()), ry = abs(num()); _ = num(); let big = flag(), sweep = flag(), e = pt(); arc(c, e, rx, ry, big, sweep); c = e; last = c
            case 90: closeSubpath(); c = start; last = c
            default: return
            }
        }
    }
    private mutating func arc(_ a: CGPoint, _ b: CGPoint, _ rx0: CGFloat, _ ry0: CGFloat, _ big: Bool, _ sweep: Bool) {
        guard a != b, rx0 > 0, ry0 > 0 else { return addLine(to: b) }
        var rx = rx0, ry = ry0
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2, l = dx * dx / (rx * rx) + dy * dy / (ry * ry)
        if l > 1 { rx *= sqrt(l); ry *= sqrt(l) }
        let top = rx * rx * ry * ry - rx * rx * dy * dy - ry * ry * dx * dx, k = sqrt(max(0, top / (rx * rx * dy * dy + ry * ry * dx * dx))) * (big == sweep ? -1 : 1)
        let cx = k * rx * dy / ry, cy = -k * ry * dx / rx, m = CGPoint(x: cx + (a.x + b.x) / 2, y: cy + (a.y + b.y) / 2), t0 = atan2((dy - cy) / ry, (dx - cx) / rx)
        var dt = atan2((-dy - cy) / ry, (-dx - cx) / rx) - t0
        if sweep, dt < 0 { dt += 2 * .pi }
        if !sweep, dt > 0 { dt -= 2 * .pi }
        let n = max(1, Int((abs(dt) / (.pi / 2) - 1e-6).rounded(.up))), s = dt / CGFloat(n), q = 4 / 3 * tan(s / 4)
        var t = t0
        for _ in 0..<n {
            let v = t + s
            func at(_ t: CGFloat, _ k: CGFloat) -> CGPoint { .init(x: m.x + rx * (cos(t) - k * sin(t)), y: m.y + ry * (sin(t) + k * cos(t))) }
            addCurve(to: at(v, 0), control1: at(t, q), control2: at(v, -q)); t = v
        }
    }
    static func outline(svg s: String) -> Outline? {
        func attr(_ n: String) -> [String] { s.components(separatedBy: " \(n)=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first } }
        var p = Path()
        for d in attr("d") { p.addPath(Path(svg: d)) }
        let box = attr("viewBox").first?.split(separator: " ").compactMap { Double($0) } ?? [0, 0, 24, 24]
        guard !p.isEmpty, box.count == 4 else { return nil }
        return Outline(p.applying(.init(translationX: -box[0], y: -box[1])), .init(width: box[2], height: box[3]))
    }
    /// Both, as one: their outlines run the same way round, so where they overlap stays filled.
    public func union(_ o: Path, eoFill: Bool = false) -> Path { var p = self.turned; p.addPath(o.turned); return p }
    private var turned: Path {
        var out = Path()
        for l in flat() where l.count > 2 {
            var area: CGFloat = 0
            for i in l.indices { let a = l[i], b = l[(i + 1) % l.count]; area += a.x * b.y - b.x * a.y }
            out.addLines(area < 0 ? l.reversed() : l); out.closeSubpath()
        }
        return out
    }
}
extension Pen {
    func picture(_ i: Picture, _ r: CGRect, tint: Paint?, smooth: Bool) {
        guard let o = i as? Outline else { return image(i, r, tint: tint, smooth: smooth) }
        save(); move(r.origin); concat(CGAffineTransform(scaleX: r.width / o.size.width, y: r.height / o.size.height))
        fill(o.path, tint ?? Paint(.black), in: CGRect(origin: .zero, size: o.size), eo: false); restore()
    }
    // For the few of Nook's views that draw for themselves.
    public func fill(_ p: Path, _ c: Color) { fill(p, Paint(c.resolve(EnvironmentValues())), in: p.boundingRect, eo: false) }
    public func fill(_ p: Path, _ g: LinearGradient, in r: CGRect) { fill(p, g._paint(EnvironmentValues()).paint, in: r, eo: false) }
    public func fill(_ p: Path, _ g: RadialGradient, in r: CGRect) { fill(p, g._paint(EnvironmentValues()).paint, in: r, eo: false) }
    public func stroke(_ p: Path, _ c: Color, width: CGFloat) { stroke(p, StrokeStyle(lineWidth: width), Paint(c.resolve(EnvironmentValues())), in: p.boundingRect) }
    public func draw(_ i: Picture, in r: CGRect) { image(i, r, tint: nil, smooth: true) }
    public func draw(_ i: CGImage?, in r: CGRect, opacity: Double = 1) { guard let i, let p = Self.kept(i) else { return }; faded(opacity, simple: true) { image(p, r, tint: nil, smooth: true) } }
    public func draw(_ i: NSImage, in r: CGRect, tint: Color? = nil) { if let p = i.picture { picture(p, r, tint: tint.map { Paint($0.resolve(EnvironmentValues())) }, smooth: true) } }
    /// Draws a view where its superview puts it.
    public func draw(_ v: NSView, in s: NSView) { v._drawIn(self, s.bounds.size, s.isFlipped) }
    public func within(_ p: Path, _ f: () -> Void) { save(); clip(p); f(); restore() }
    public func moved(_ t: CGAffineTransform, opacity: Double = 1, _ f: () -> Void) { guard opacity > 0.002 else { return }; save(); concat(t); if opacity < 0.999 { begin(opacity: opacity, blur: 0, saturation: 1, mask: nil); f(); end() } else { f() }; restore() }
    /// A word on its own, centred on a place.
    public func write(_ s: String, size: CGFloat, weight: NSFont.Weight, at p: CGPoint, scale: CGFloat = 1, opacity: Double = 1) {
        let t = TextCache.layout([TextRun(text: s, font: NSFont.systemFont(ofSize: size, weight: weight).resolved, color: nil)], TextShape(width: .infinity, lines: 1, align: .leading, cut: .tail, spacing: 0))
        save(); move(p); concat(CGAffineTransform(scaleX: scale, y: scale)); move(.init(x: -t.size.width / 2, y: -t.size.height / 2)); text(t, Paint(.init(1, 1, 1, opacity))); restore()
    }
    /// A picture from its pixels: blue, green, red and alpha already multiplied in.
    public static func picture(bgra d: Data, width: Int, height: Int) -> CGImage? {
        #if canImport(Darwin)
        CGDataProvider(data: d as CFData).flatMap { CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
        #else
        CGImage(width: width, height: height, pixels: d)
        #endif
    }
    private static var made: [ObjectIdentifier: (CGImage, Picture)] = [:]
    private static func kept(_ i: CGImage) -> Picture? { if let p = made[ObjectIdentifier(i)] { return p.1 }; if made.count > 12 { made = [:] }; let p = _Platform.picture(i); if let p { made[ObjectIdentifier(i)] = (i, p) }; return p }
}

// MARK: Asking for files

public struct NSApplicationModalResponse: Equatable, Sendable { let n: Int; public static let OK = Self(n: 1), cancel = Self(n: 0), alertFirstButtonReturn = Self(n: 1000), alertSecondButtonReturn = Self(n: 1001) }
extension NSApplication { public typealias ModalResponse = NSApplicationModalResponse }
public class NSSavePanel: NSObject {
    public var prompt: String! = "", message: String! = "", title: String! = "", directoryURL: URL?, allowedContentTypes: [UTType] = [], nameFieldStringValue = "", url: URL?, level = NSWindow.Level.normal, canCreateDirectories = true
    public var urls: [URL] = []
    public override init() {}
    func ask() -> Bool { url = _Platform.saveFile(title: message.isEmpty ? prompt : message, name: nameFieldStringValue, kinds: allowedContentTypes); return url != nil }
    public func runModal() -> NSApplicationModalResponse { ask() ? .OK : .cancel }
    public func begin(completionHandler f: @escaping (NSApplicationModalResponse) -> Void) { _Platform.soon { f(self.runModal()) } }
    public func beginSheetModal(for w: NSWindow, completionHandler f: @escaping (NSApplicationModalResponse) -> Void) { begin(completionHandler: f) }
}
public final class NSOpenPanel: NSSavePanel {
    public var allowsMultipleSelection = false, canChooseFiles = true, canChooseDirectories = false, resolvesAliases = true
    public var screen: NSScreen? { NSScreen.main }
    override func ask() -> Bool { urls = _Platform.openFiles(title: message.isEmpty ? prompt : message, many: allowsMultipleSelection, folders: canChooseDirectories && !canChooseFiles, kinds: allowedContentTypes, at: directoryURL); url = urls.first; return url != nil }
}
public final class NSAlert: NSObject {
    public enum Style: Sendable { case warning, informational, critical }
    public var messageText = "", informativeText = "", alertStyle = Style.warning, icon: NSImage?
    var buttons: [String] = []
    public override init() {}
    @discardableResult public func addButton(withTitle t: String) -> NSButton { buttons.append(t); return NSButton() }
    public func runModal() -> NSApplicationModalResponse { .init(n: 1000 + _Platform.ask(messageText, informativeText, buttons.isEmpty ? ["OK"] : buttons)) }
    public func beginSheetModal(for w: NSWindow, completionHandler f: ((NSApplicationModalResponse) -> Void)? = nil) { _Platform.soon { f?(self.runModal()) } }
}
open class NSButton: NSControl { public var title = "", image: NSImage?, isBordered = true, hasDestructiveAction = false, keyEquivalent = "", isEnabled = true; public func highlight(_ on: Bool) {} }

// MARK: Moving windows

public final class NSAnimationContext: NSObject {
    public var duration: TimeInterval = 0.25, timingFunction: CAMediaTimingFunction?, allowsImplicitAnimation = false, completionHandler: (() -> Void)?
    static var now: NSAnimationContext?
    public static var current: NSAnimationContext { now ?? NSAnimationContext() }
    public static func runAnimationGroup(_ f: (NSAnimationContext) -> Void, completionHandler: (() -> Void)? = nil) {
        let c = NSAnimationContext(), was = now
        now = c; f(c); now = was
        if let completionHandler { _Platform.later(c.duration) { completionHandler() } }
    }
}
public struct CAMediaTimingFunctionName: Hashable, Sendable { let n: Int; public static let linear = Self(n: 0), easeIn = Self(n: 1), easeOut = Self(n: 2), easeInEaseOut = Self(n: 3), `default` = Self(n: 4) }
public final class CAMediaTimingFunction: NSObject, @unchecked Sendable {
    let curve: UnitCurve
    public init(name: CAMediaTimingFunctionName) { switch name { case .linear: curve = .linear; case .easeIn: curve = .easeIn; case .easeOut: curve = .easeOut; default: curve = .easeInOut } }
    public init(controlPoints a: Float, _ b: Float, _ c: Float, _ d: Float) { curve = .bezier(startControlPoint: .init(x: CGFloat(a), y: CGFloat(b)), endControlPoint: .init(x: CGFloat(c), y: CGFloat(d))) }
}
/// What `animator()` gives back: the same names, going there instead of being there.
@MainActor @dynamicMemberLookup public struct _Animator<V: AnyObject> {
    let v: V
    public subscript<T>(dynamicMember p: ReferenceWritableKeyPath<V, T>) -> T {
        get { v[keyPath: p] }
        nonmutating set {
            guard let c = NSAnimationContext.now, c.duration > 0, let from = v[keyPath: p] as? CGFloat, let to = newValue as? CGFloat else { v[keyPath: p] = newValue; return }
            _Glide.run(v, c) { [weak v] t in v?[keyPath: p] = (from + (to - from) * t) as! T }
        }
    }
}
extension _Animator where V: NSWindow {
    public func setFrame(_ r: NSRect, display: Bool) {
        guard let c = NSAnimationContext.now, c.duration > 0 else { return v.setFrame(r, display: display) }
        let a = v.frame
        _Glide.run(v, c) { [weak v] t in v?.setFrame(.init(x: a.minX + (r.minX - a.minX) * t, y: a.minY + (r.minY - a.minY) * t, width: a.width + (r.width - a.width) * t, height: a.height + (r.height - a.height) * t), display: true) }
    }
    public func setFrameOrigin(_ p: NSPoint) { setFrame(.init(origin: p, size: v.frame.size), display: true) }
}
enum _Glide {
    private static var turns: [ObjectIdentifier: Int] = [:]
    static func run(_ o: AnyObject, _ c: NSAnimationContext, _ f: @escaping (CGFloat) -> Void) {
        let id = ObjectIdentifier(o), n = (turns[id] ?? 0) + 1, from = _Platform.clock(), long = c.duration, curve = c.timingFunction?.curve ?? .easeInOut
        turns[id] = n
        func step() { let t = min(1, (_Platform.clock() - from) / long); f(CGFloat(curve.value(at: t))); if t < 1 { _Platform.later(1.0 / 90) { if turns[id] == n { step() } } } else if turns[id] == n { turns[id] = nil } }
        step()
    }
}
extension NSView { public func animator() -> _Animator<NSView> { .init(v: self) } }
extension NSWindow { public func animator() -> _Animator<NSWindow> { .init(v: self) } }

// MARK: Things a window is made of

/// What is behind the window, blurred. The system does it; this says where.
public final class NSVisualEffectView: NSView {
    public enum Material: Int, Sendable { case hudWindow = 13, menu = 5, popover = 6, sidebar = 7, underWindowBackground = 21, fullScreenUI = 15, windowBackground = 12, headerView = 10, contentBackground = 18 }
    public enum BlendingMode: Int, Sendable { case behindWindow, withinWindow }
    public enum State: Int, Sendable { case followsWindowActiveState, active, inactive }
    public var material = Material.hudWindow, blendingMode = BlendingMode.behindWindow, state = State.followsWindowActiveState, isEmphasized = false, maskImage: NSImage?
    public override func portDraw(_ pen: Pen) { pen.backdrop(Path(CGRect(origin: .zero, size: bounds.size))) }
}
open class NSScrollView: NSView { public var documentView: NSView?; public var contentSize: NSSize { frame.size } }
extension NSView { public var enclosingScrollView: NSScrollView? { var v = superview; while let s = v { if let s = s as? NSScrollView { return s }; v = s.superview }; return nil } }
extension NSHostingView {
    /// Scrolls the first list that has more than it shows.
    public func _nudge(_ by: CGFloat, animated: Bool) { if let s = host.node.find({ ($0 as? ScrollNode).flatMap { $0.content.height > $0.size.height + 1 ? $0 : nil } }) { s.go(.init(x: s.offset.target.x, y: s.offset.target.y + by), animated ? .easeOut(duration: 0.22) : nil) } }
    /// The native view at a place, if there is one of this kind.
    public func _find<V: NSView>(_: V.Type, at p: NSPoint) -> V? { let q = convert(p, from: nil); for n in host.hit(q) { if let v = (n as? NativeNode)?.view as? V { return v } }; var out: V?; host.node.each { if let n = $0 as? NativeNode, let v = n.view as? V, n.globalFrame.contains(q) { out = v } }; return out }
    /// Whether whatever is under the pointer scrolls that way by itself.
    public func _scrolls(at p: NSPoint, sideways: Bool) -> Bool { host.hit(convert(p, from: nil)).contains { n in (n as? ScrollNode).map { sideways ? $0.content.width > $0.size.width + 1 : $0.content.height > $0.size.height + 1 } ?? false } }
}
public final class NSStatusBar: NSObject { public static let system = NSStatusBar(); public var thickness: CGFloat { 24 }; public func statusItem(withLength l: CGFloat) -> NSStatusItem { .init() }; public func removeStatusItem(_ i: NSStatusItem) {} }
public final class NSStatusItem: NSObject { public static let variableLength: CGFloat = -1, squareLength: CGFloat = -2; public var button: NSStatusBarButton?, length: CGFloat = 0, isVisible = false, menu: NSMenu?, autosaveName: String! = "" }
public final class NSStatusBarButton: NSButton { public enum Position: Sendable { case imageOnly, imageLeading, noImage }; public weak var target: AnyObject?; public var action: Selector?, imagePosition = Position.imageOnly, attributedTitle = NSAttributedString(string: ""); public func sendAction(on m: NSEvent.EventTypeMask) {}; public func performClick(_ s: Any?) {}; public func setAccessibilityHelp(_ s: String?) {}; public func setAccessibilityValue(_ s: String?) {}; public func setAccessibilityCustomActions(_ a: [NSAccessibilityCustomAction]?) {}; public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { nil } }
public final class NSAccessibilityCustomAction: NSObject { public let name: String; public init(name: String, handler: (() -> Bool)? = nil) { self.name = name } }
public final class NSTitlebarAccessoryViewController: NSObject { public var view = NSView(), layoutAttribute = NSLayoutConstraint.Attribute.trailing, fullScreenMinHeight: CGFloat = 0 }
public enum NSLayoutConstraint { public enum Attribute: Sendable { case leading, trailing, top, bottom } }
extension NSWindow {
    public func addTitlebarAccessoryViewController(_ c: NSTitlebarAccessoryViewController) {}
    public var contentLayoutRect: NSRect { NSRect(origin: .zero, size: frame.size) }
    public var contentResizeIncrements: NSSize { get { .init(width: 1, height: 1) } set {} }
    public var isMiniaturized: Bool { false }
    public func deminiaturize(_ s: Any?) { makeKeyAndOrderFront(s) }
    public func performMiniaturize(_ s: Any?) { miniaturize(s) }
    public func setAccessibilityElement(_ on: Bool) {}
}
public enum AccessibilityNotification { public struct Announcement { let s: String; public init(_ s: String) { self.s = s }; public func post() { _Platform.say(s) } } }
public final class NSText: NSView {}

// MARK: Drawing by hand

public final class NSBezierPath: NSObject {
    public var lineWidth: CGFloat = 1, lineCapStyle = CGLineCap.butt
    public override init() {}
    public init(rect: NSRect) {}
    public init(ovalIn: NSRect) {}
    public init(roundedRect: NSRect, xRadius: CGFloat, yRadius: CGFloat) {}
    public func appendArc(withCenter: NSPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool = false) {}
    public func fill() {}
    public func stroke() {}
    public func addClip() {}
}
extension NSColor { public func setFill() {}; public func setStroke() {}; public func set() {}; public static let tertiaryLabelColor = NSColor(RGBA(1, 1, 1, 0.25)), quaternaryLabelColor = NSColor(RGBA(1, 1, 1, 0.1)) }
extension NSImage {
    /// Only the menu bar's pictures are drawn this way, and there is none here.
    public convenience init(size: NSSize, flipped: Bool = false, drawingHandler: @escaping (NSRect) -> Bool) { self.init(picture: nil, size: size) }
    public convenience init(size: NSSize) { self.init(picture: nil, size: size) }
    public func draw(in r: NSRect) {}
    public func draw(at p: NSPoint, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat) {}
}
public enum NSCompositingOperation: Sendable { case sourceOver, sourceAtop, copy }
public struct NSStringDrawingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let usesLineFragmentOrigin = Self(rawValue: 1), truncatesLastVisibleLine = Self(rawValue: 32) }
extension NSAttributedString {
    @MainActor public func size() -> CGSize { NSString(string: string).size(withAttributes: length > 0 ? attributes(at: 0, effectiveRange: nil) : nil) }
    public func draw(with r: NSRect, options: NSStringDrawingOptions) {}
}
extension NSString { public func draw(at p: NSPoint, withAttributes: [NSAttributedString.Key: Any]? = nil) {} }

// MARK: Sending elsewhere

public protocol NSPasteboardWriting {}
extension NSURL: NSPasteboardWriting {}
extension NSString: NSPasteboardWriting {}
extension NSImage: NSPasteboardWriting {}
public final class NSSharingService: NSObject {
    public struct Name: Hashable, Sendable { let s: String; public static let sendViaAirDrop = Self(s: "near"), composeEmail = Self(s: "email"), composeMessage = Self(s: "message") }
    let name: Name
    public var recipients: [String]?, subject: String?
    public init?(named n: Name) { name = n; super.init(); if n == .composeMessage { return nil } }
    public func canPerform(withItems i: [Any]?) -> Bool { name == .sendViaAirDrop }
    /// Nearby Sharing takes AirDrop's place: the system's own Share window, with the files in it.
    public func perform(withItems i: [Any]) { _Platform.share(i.compactMap { $0 as? URL }) }
}

// MARK: Effects by geometry

nonisolated public struct ProjectionTransform: Equatable, Sendable { let t: CGAffineTransform; public init() { t = .identity }; public init(_ t: CGAffineTransform) { self.t = t } }
nonisolated public protocol GeometryEffect: Animatable, ViewModifier { func effectValue(size: CGSize) -> ProjectionTransform }
extension GeometryEffect { public func body(content: Content) -> some View { GeometryMoves(content: content, effect: self) } }
private struct GeometryMoves<C: View, E: GeometryEffect>: View {
    let content: C, effect: E
    @State private var motion = Held<Moving<E.AnimatableData>?>(nil)
    var body: some View {
        let effect = effect, motion = motion
        Around(content: content, make: EffectNode.init) { n, c, new in
            if new || motion.value == nil { motion.value = Moving(effect.animatableData) } else { motion.value!.go(effect.animatableData, c.tx.animation, n.host.now) }
            n.at = { s, pen in var e = effect; e.animatableData = motion.value!.value(pen.now); if motion.value!.isMoving { pen.moving = true }; return e.effectValue(size: s).t }
        }
    }
}
final class EffectNode: Node { var at: ((CGSize, Pen) -> CGAffineTransform)!; override func paint(_ pen: Pen, _ s: CGSize) { pen.save(); pen.concat(at(s, pen)); paintChildren(pen); pen.restore() } }

extension NSTextView {
    public func hasMarkedText() -> Bool { (self as? FieldEditor)?.field?.isComposing ?? false }
    public func selectedRange() -> NSRange { (self as? FieldEditor)?.field?.selection ?? NSRange(location: 0, length: 0) }
    public func setSelectedRange(_ r: NSRange) { (self as? FieldEditor)?.field?.select(r) }
}
extension FieldNode { var isComposing: Bool { !composing.isEmpty }; var selection: NSRange { NSRange(location: min(from, to), length: abs(from - to)) } }
extension NSMenu { public convenience init(items: [NSMenuItem]) { self.init(title: ""); self.items = items } }
extension NSMenu { public static let didBeginTrackingNotification = Notification.Name("NSMenuBegan"), didEndTrackingNotification = Notification.Name("NSMenuEnded") }
extension NSDraggingInfo { public var draggingDestinationWindow: NSWindow? { (self as? _Drag)?.window } }
/// Something being dragged over one of Nook's windows.
public final class _Drag: NSObject, NSDraggingInfo {
    public let draggingPasteboard: NSPasteboard, draggingSequenceNumber: Int
    public internal(set) var draggingLocation = NSPoint.zero, draggingSource: Any?, draggingSourceOperationMask = NSDragOperation.every
    public var numberOfValidItemsForDrop = 1
    weak var window: NSWindow?
    private static var count = 0
    init(text: String?, files: [URL], in w: NSWindow) { draggingPasteboard = NSPasteboard(.drag); draggingPasteboard.held = (text, files); Self.count += 1; draggingSequenceNumber = Self.count; window = w }
}

#if !canImport(Darwin)
extension _NotificationPublisher { public func receive(on: RunLoop) -> Self { self } }
#endif
