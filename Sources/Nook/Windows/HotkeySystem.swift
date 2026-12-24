import AppKit

// How Windows listens for shortcuts: the Mac's `App/HotkeySystem.swift`, over here. ⌘ is Ctrl, ⌥ is Alt and ⌃ is the Windows key.

enum HotkeySystem {
    typealias Ref = Int
    static func install() { ear = Windows.on("hotkey") { if let id = $0.whole("id") { Hotkeys.fire(UInt32(id)) } } }
    private static var ear: Windows.Ear?
    static func add(_ s: Shortcut, id: UInt32) -> Ref? {
        Windows.values("hotkey.add", ["id": Int(id), "vk": Keys.windows(s.keyCode) ?? 0, "ctrl": s.modifiers.contains(.command), "alt": s.modifiers.contains(.option), "shift": s.modifiers.contains(.shift), "win": s.modifiers.contains(.control)]).whole("ref")
    }
    static func remove(_ ref: Ref) { Windows.call("hotkey.remove", ["ref": ref]) }
}
