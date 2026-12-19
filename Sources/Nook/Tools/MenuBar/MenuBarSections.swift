import AppKit
import NookCore

/// Nook's dividers, left of its own icon: `[always hidden] ‖ [hidden] ‹ [shown] Nook`.
///
/// Hiding is the technique Ice, Hidden Bar and MenubarHide use: a divider grows wide, so the menu
/// bar has no room for the icons to its left and macOS leaves them off (on macOS 27, in its own «
/// overflow). Shown, it shrinks to a small chevron. Nothing is ever hidden while a divider is
/// right of Nook's own icon (it would hide Nook).
///
/// macOS 27 drops a status item outright once it's half the display wide (older systems clamp
/// it), so a divider stays just under that, and a few spacers widen with the leftmost wide
/// divider until together they cover the widest display. Spacers exist only while something is
/// tucked: even at zero length macOS gives each one a gap.
///
/// Battery: no timers. Lengths change only when you show or hide icons.
final class MenuBarSections {
    enum Level: Int, Comparable {
        /// Hidden and always-hidden icons tucked away.
        case tucked
        /// Hidden icons shown; always-hidden ones still tucked.
        case hidden
        /// Everything shown.
        case all
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    private(set) var hiddenDivider: NSStatusItem?
    /// Where Nook's own icon would be, when the notch stands in for it: something has to stay in view to bring hidden icons back.
    private(set) var arrow: NSStatusItem?
    private(set) var alwaysDivider: NSStatusItem?
    private var spacers: [NSStatusItem] = []
    private(set) var level: Level = .all
    private var nookHidden: NSObjectProtocol?
    /// Called when the divider is clicked (the tool decides what showing means).
    var onClick: ((_ option: Bool) -> Void)?

    var isOn: Bool { hiddenDivider != nil }
    var isTucked: Bool { isOn && level < .all }
    static let smallLength: CGFloat = 22
    /// The divider while icons show: a chevron, or only a thin line when the arrow is there to click.
    private var shortLength: CGFloat { arrow == nil ? Self.smallLength : 10 }

    /// Just under half the narrowest display.
    private var piece: CGFloat {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 1440
        return max(200, floor(narrowest / 2 - 64))
    }

    // MARK: Setup

    /// Creates or removes the dividers to match Settings. Made after Nook's own icon, so a new
    /// divider lands just left of it (macOS remembers where you ⌘-drag them after that).
    func sync() {
        if Pref.bool(Pref.menuBarHide) {
            if hiddenDivider == nil {
                // The arrow first, so the divider lands to its left.
                syncArrow(making: true)
                hiddenDivider = makeDivider(autosave: "Nook.tuck", label: "Show or hide menu bar icons")
                hiddenDivider?.length = shortLength
                watchNookIcon()
            }
            if Pref.bool(Pref.menuBarAlways), alwaysDivider == nil {
                set(.all)
                alwaysDivider = makeDivider(autosave: "Nook.always", label: "Show always-hidden menu bar icons")
            } else if !Pref.bool(Pref.menuBarAlways), let a = alwaysDivider {
                set(.all)
                NSStatusBar.system.removeStatusItem(a)
                alwaysDivider = nil
            }
            drawGlyphs()
        } else {
            nookHidden.map(NotificationCenter.default.removeObserver)
            nookHidden = nil
            removeSpacers()
            [hiddenDivider, alwaysDivider, arrow].compactMap { $0 }.forEach(NSStatusBar.system.removeStatusItem)
            hiddenDivider = nil
            alwaysDivider = nil
            arrow = nil
            level = .all
        }
    }

    private func makeDivider(autosave: String, label: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: Self.smallLength)
        item.autosaveName = autosave
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseUp])
            b.setAccessibilityLabel(label)
            b.toolTip = "Command-drag icons to the left to hide them. Option-click to show all."
        }
        return item
    }

    @objc private func clicked() { onClick?(NSEvent.modifierFlags.contains(.option)) }

    /// The arrow is there while Nook's own icon isn't (the notch stands in for it).
    private func syncArrow(making: Bool = false) {
        guard making || hiddenDivider != nil else { return }
        if AppModel.shared.status.hiddenForNotch, arrow == nil {
            arrow = makeDivider(autosave: "Nook.arrow", label: "Show or hide hidden menu bar icons")
            arrow?.button?.toolTip = "Show or hide hidden icons. Option-click to show every icon."
        } else if !AppModel.shared.status.hiddenForNotch, let a = arrow {
            NSStatusBar.system.removeStatusItem(a)
            arrow = nil
        }
        if level == .all { hiddenDivider?.length = shortLength }
        drawGlyphs()
    }

    /// Hiding the launcher by choice is not menu bar overflow. When the launcher
    /// returns, attach to its current AppKit window and make room if necessary.
    func launcherChanged() {
        syncArrow()
        nookHidden.map(NotificationCenter.default.removeObserver)
        nookHidden = nil
        guard isOn, !AppModel.shared.status.hiddenForNotch else { return }
        if isTucked && !isPlacedRight { set(.all) }
        watchNookIcon()
    }

    /// Give the main Nook item its space back if a divider pushes it off the bar.
    private func watchNookIcon() {
        guard !AppModel.shared.status.hiddenForNotch, let icon = AppModel.shared.status.buttonWindow else { return }
        nookHidden = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: icon, queue: .main
        ) { [weak self, weak icon] _ in
            MainActor.assumeIsolated {
                guard let self, let icon, self.isTucked, !icon.occlusionState.contains(.visible) else { return }
                DispatchQueue.main.async {
                    guard !AppModel.shared.status.hiddenForNotch, self.isTucked, !icon.occlusionState.contains(.visible) else { return }
                    if self.spacers.isEmpty { self.set(.all) }
                    else {
                        self.removeSpacers()
                        DispatchQueue.main.async {
                            if !AppModel.shared.status.hiddenForNotch, self.isTucked, !icon.occlusionState.contains(.visible) { self.set(.all) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Showing and hiding

    /// Sets how much is shown. Never tucks while a divider is out of place (the mover fixes that).
    func set(_ new: Level) {
        guard let hiddenDivider else { level = .all; return }
        let target = isPlacedRight && !(new == .hidden && alwaysDivider == nil) ? new : .all
        guard target != level else { return }
        removeSpacers()
        let piece = piece
        hiddenDivider.length = target == .tucked ? piece : shortLength
        alwaysDivider?.length = target < .all ? piece : Self.smallLength
        level = target
        drawGlyphs()
        // Spacers only left of the leftmost wide divider, laid out once the bar has placed them.
        guard target < .all, let edgeItem = target == .tucked ? (alwaysDivider ?? hiddenDivider) : alwaysDivider else { return }
        let edge = edgeItem.button?.window?.frame.minX ?? 0
        let fresh = (0..<spacerCount(piece: piece, from: edgeItem)).map { _ in NSStatusBar.system.statusItem(withLength: 0) }
        spacers = fresh
        DispatchQueue.main.async { [self] in
            for s in fresh where spacers.contains(where: { $0 === s }) {
                if (s.button?.window?.frame.maxX ?? .infinity) <= edge + 1 {
                    s.length = piece
                } else {
                    NSStatusBar.system.removeStatusItem(s)
                    spacers.removeAll { $0 === s }
                }
            }
        }
    }

    /// Spacers needed so the wide dividers fill the room left of Nook's icon on every display:
    /// from the icon to the notch, or to the screen's edge where there's no notch. Usually none (a
    /// laptop screen's room is far less than a divider), which matters: with any spacer, a menu
    /// bar item appearing (the microphone dot) makes macOS 27 hide Nook's own icon.
    private func spacerCount(piece: CGFloat, from item: NSStatusItem) -> Int {
        let launcher = AppModel.shared.status
        let reference = launcher.hiddenForNotch ? item.button?.nookScreenRect : launcher.buttonRect
        guard let nook = reference,
              let home = NSScreen.screens.first(where: { $0.frame.intersects(nook) }) else { return 0 }
        let fromRight = home.frame.maxX - nook.minX
        let room = NSScreen.screens.map { s in s.frame.maxX - fromRight - (s.auxiliaryTopRightArea?.minX ?? s.frame.minX) }.max() ?? 0
        let wide = CGFloat([hiddenDivider, alwaysDivider].compactMap { $0 }.filter { $0.length > Self.smallLength }.count) * piece
        return min(6, max(0, Int(ceil((room - wide) / piece))))
    }

    private func removeSpacers() {
        spacers.forEach(NSStatusBar.system.removeStatusItem)
        spacers = []
    }

    private func drawGlyphs() {
        func glyph(_ name: String) -> NSImage? {
            let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            img?.isTemplate = true
            return img
        }
        if let arrow {
            // The arrow stays in view; the divider is only a thin line marking where hidden icons start.
            arrow.button?.image = glyph(level == .tucked ? "chevron.left" : "chevron.right")
            hiddenDivider?.button?.image = level == .tucked ? nil : line()
        } else {
            hiddenDivider?.button?.image = level == .tucked ? nil : glyph("chevron.left")
        }
        alwaysDivider?.button?.image = level < .all ? nil : glyph("chevron.left.2")
        hiddenDivider?.button?.appearsDisabled = false
    }

    /// A short upright line, where the divider is while icons show.
    private func line() -> NSImage {
        let image = NSImage(size: NSSize(width: 2, height: 14), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: Where things are

    /// Screen points from the top left, as events and accessibility use.
    static func fromTop(_ f: CGRect) -> CGRect {
        CGRect(x: f.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - f.maxY, width: f.width, height: f.height)
    }

    var hiddenRect: CGRect? { trueFrame(hiddenDivider) }
    var alwaysRect: CGRect? { trueFrame(alwaysDivider) }

    /// Where the bar really draws one of Nook's items: the scanned frame nearest its window's left
    /// edge (that edge is right; a stretched item's width isn't). Falls back to the window.
    private func trueFrame(_ item: NSStatusItem?) -> CGRect? {
        guard let w = (item?.button?.window?.frame).map(Self.fromTop) else { return nil }
        if let best = BarScanner.ownFrames.first(where: { abs($0.minX - w.minX) <= 2 && abs($0.midY - w.midY) < w.height / 2 }) {
            // Stretched, it claims to run on past the screen. Only where it starts means anything.
            return CGRect(x: best.minX, y: best.minY, width: min(best.width, 30), height: best.height)
        }
        // Not drawn (a stretched divider sits in macOS's « overflow): only its left edge counts.
        return CGRect(x: w.minX, y: w.minY, width: min(w.width, 30), height: w.height)
    }
    /// Nook's own icon, or the arrow standing in for it: shown icons go between it and the divider.
    var nookRect: CGRect? { AppModel.shared.status.buttonRect.map(Self.fromTop) ?? arrow.flatMap(trueFrame) }

    /// Dividers in order, left of Nook's icon: `always` left of `hidden` left of Nook.
    var isPlacedRight: Bool {
        // A stretched divider isn't drawn, so where it is can't be read: it was in place when it was stretched.
        if level < .all { return wasPlacedRight }
        wasPlacedRight = placedRightNow
        return wasPlacedRight
    }
    private var wasPlacedRight = false

    private var placedRightNow: Bool {
        guard let h = hiddenRect else { return false }
        if let nook = nookRect {
            guard abs(h.midY - nook.midY) < nook.height / 2, h.midX < nook.minX else { return false }
        } else if !AppModel.shared.status.hiddenForNotch { return false }
        if alwaysDivider != nil {
            guard let a = alwaysRect, abs(a.midY - h.midY) < h.height / 2, a.midX < h.minX else { return false }
        }
        return true
    }

    /// For `nook://debug/status`.
    var debugLines: [String] {
        ([("hidden", hiddenDivider), ("always", alwaysDivider), ("arrow", arrow)] + spacers.map { ("spacer", $0) }).map { name, item in
            let w = item?.button?.window
            return "\(name) len=\(item?.length ?? -1) frame=\(w?.frame ?? .zero) onscreen=\(w?.occlusionState.contains(.visible) ?? false)"
        } + ["level=\(level) placedRight=\(isPlacedRight)", "drawn hidden=\(hiddenRect.map { "\($0.minX),\($0.width)" } ?? "-") arrow=\(arrow.flatMap(trueFrame).map { "\($0.minX),\($0.width)" } ?? "-")"]
    }
}
