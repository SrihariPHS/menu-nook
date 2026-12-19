import Foundation

/// Where a menu bar icon lives, like Ice: always on the bar, shown when you ask, or only when
/// you ask for everything.
public enum BarSection: String, Codable, CaseIterable, Sendable {
    case shown, hidden, alwaysHidden

    public var label: String {
        switch self {
        case .shown: "Shown"
        case .hidden: "Hidden"
        case .alwaysHidden: "Always hidden"
        }
    }
}

/// One icon on the bar: its stable key and where it is, in points from the left of the screen.
public struct BarSlot: Equatable, Sendable {
    public var key: String
    public var minX: Double
    public var width: Double
    public var midX: Double { minX + width / 2 }
    public var maxX: Double { minX + width }

    public init(key: String, minX: Double, width: Double) {
        self.key = key
        self.minX = minX
        self.width = width
    }
}

/// The pure part of laying out the menu bar: which section an icon is in, and which icons have to
/// move. Nook's dividers sit left of its own icon: `[always hidden] ‖ [hidden] | [shown] Nook`.
public enum MenuBarLayout {
    /// The section an icon on the bar is in, from the dividers' frames. A divider that's off (nil)
    /// takes its section with it: no always-hidden divider, nothing is always hidden.
    public static func section(of item: BarSlot, hidden: BarSlot?, always: BarSlot?) -> BarSection {
        if let always, item.midX < always.midX { return .alwaysHidden }
        if let hidden, item.midX < hidden.midX { return .hidden }
        return .shown
    }

    /// Whether anything is to be hidden at all. Until you hide something, every icon stays in view, wherever the dividers are.
    public static func hides(_ wanted: [String: BarSection]) -> Bool { wanted.values.contains { $0 != .shown } }

    /// Icons you have said nothing about stay shown, so hiding one never takes its neighbours with it.
    public static func settled(_ wanted: [String: BarSection], items: [String]) -> [String: BarSection] {
        wanted.merging(items.map { ($0, .shown) }) { yours, _ in yours }
    }

    /// Your choices after a look at the bar: only icons that changed sides since the last look count, because you moved those.
    /// Where the rest stand says nothing, as macOS puts new icons wherever it likes.
    public static func learned(_ wanted: [String: BarSection], before: [String: BarSection], now: [String: BarSection]) -> [String: BarSection] {
        wanted.merging(now.filter { key, side in before[key].map { $0 != side } ?? false }) { $1 }
    }

    /// Icons in the wrong section, in the order to move them: closest to their target first, so
    /// one move doesn't shift the next icon's spot. Only icons listed in `wanted` or `fallback`
    /// are moved; `alwaysHidden` falls back to `hidden` when that section is off.
    public static func moves(items: [BarSlot], hidden: BarSlot?, always: BarSlot?,
                             wanted: [String: BarSection], fallback: BarSection?) -> [(key: String, to: BarSection)] {
        guard hidden != nil else { return [] }
        var out: [(key: String, to: BarSection, distance: Double)] = []
        for item in items {
            guard var want = wanted[item.key] ?? fallback else { continue }
            if want == .alwaysHidden, always == nil { want = .hidden }
            let now = section(of: item, hidden: hidden, always: always)
            guard now != want else { continue }
            let target = dropX(for: want, hidden: hidden!, always: always, nookMinX: nil)
            out.append((item.key, want, abs(item.midX - target)))
        }
        return out.sorted { $0.distance < $1.distance }.map { ($0.key, $0.to) }
    }

    /// Where to let go of a ⌘-dragged icon so it lands in `section`: just left of the divider that
    /// starts the section to its right, or just right of the hidden divider for shown icons.
    public static func dropX(for section: BarSection, hidden: BarSlot, always: BarSlot?, nookMinX: Double?) -> Double {
        switch section {
        case .shown: return nookMinX.map { $0 - 3 } ?? hidden.maxX + 3
        case .hidden: return hidden.minX - 3
        case .alwaysHidden: return (always ?? hidden).minX - 3
        }
    }

    /// A stable key for an icon: the app's bundle id, then `#2`, `#3` for its later icons, or the
    /// system's own id for macOS's icons (`com.apple.menuextra.wifi`).
    public static func key(bundleID: String, index: Int) -> String {
        index == 0 ? bundleID : "\(bundleID)#\(index + 1)"
    }

    /// The bundle id part of a key.
    public static func bundleID(ofKey key: String) -> String {
        key.split(separator: "#", maxSplits: 1).first.map(String.init) ?? key
    }
}

/// When hidden icons go away again after being shown.
public enum RehidePolicy: String, Codable, CaseIterable, Sendable {
    /// When the folder closes, or once the pointer has left the menu bar and no menu is open.
    case smart
    /// After a set number of seconds (still never while a menu is open).
    case timed
    /// Only when you click Nook or the divider again.
    case manual

    /// Whether shown icons may go away now.
    public static func mayRehide(policy: RehidePolicy, pointerInBar: Bool, menuOpen: Bool, mouseDown: Bool,
                                 shownFor: TimeInterval, delay: TimeInterval) -> Bool {
        if menuOpen || mouseDown { return false }
        switch policy {
        case .smart: return !pointerInBar
        case .timed: return shownFor >= delay && !pointerInBar
        case .manual: return false
        }
    }
}
