import AppKit
import Carbon.HIToolbox

// How macOS listens for shortcuts. Windows has its own of this file.

enum HotkeySystem {
    typealias Ref = EventHotKeyRef

    static func install() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
    }

    static func add(_ s: Shortcut, id: UInt32) -> Ref? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E4F_4F4B), id: id) // 'NOOK'
        let status = RegisterEventHotKey(s.keyCode, s.carbonModifiers, hotKeyID, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        return status == noErr ? ref : nil
    }

    static func remove(_ ref: Ref) { UnregisterEventHotKey(ref) }
}

private extension Shortcut {
    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

private nonisolated func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    MainActor.assumeIsolated { Hotkeys.fire(id) }
    return noErr
}

