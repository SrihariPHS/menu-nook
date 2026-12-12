import AppKit
import Carbon.HIToolbox
import NookCore
import SwiftUI

/// A recorded key combo, stored in UserDefaults as `keyCode:modifiers:display`.
nonisolated struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags
    var display: String

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
        self.display = display
    }

    init?(stored: String) {
        let parts = stored.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let code = UInt32(parts[0]), let mods = UInt(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: NSEvent.ModifierFlags(rawValue: mods), display: parts[2])
    }

    var stored: String { "\(keyCode):\(modifiers.rawValue):\(display)" }

    var label: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + display
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func from(_ event: NSEvent) -> Shortcut? {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard !mods.isEmpty else { return nil } // needs ⌘, ⌥ or ⌃ so it can't hijack typing
        let names: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6"]
        let display = names[event.keyCode] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        return Shortcut(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags, display: display)
    }
}

/// Global hotkeys through Carbon's RegisterEventHotKey: the system does the listening, so
/// there's no polling, no key monitoring and no Accessibility permission.
final class Hotkeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var observer: NSObjectProtocol?
    private var lastStored: [String] = []

    static let bindings: [(id: UInt32, key: String, action: () -> Void)] = [
        (1, Pref.shortcutBook, { AppModel.shared.tool("book")?.perform(NookCommand(tool: "book", action: "toggle", args: ["hotkey"])) }),
        (2, Pref.shortcutTimer, { AppModel.shared.folder.open(select: "timer", focusInput: true) }),
        (3, Pref.shortcutFolder, { AppModel.shared.folder.toggle() }),
        (4, Pref.shortcutPlan, { AppModel.shared.folder.open(select: "plan", focusInput: true) }),
        (5, Pref.shortcutSpeak, { AppModel.shared.tool("speak")?.perform(NookCommand(tool: "speak", action: "now")) }),
        (6, Pref.shortcutWisdom, { AppModel.shared.tool("wisdom")?.perform(NookCommand(tool: "wisdom", action: "now")) }),
        (7, Pref.shortcutMenuBar, { AppModel.shared.tool("menubar")?.perform(NookCommand(tool: "menubar", action: "toggle")) }),
        (8, Pref.shortcutAwake, { AppModel.shared.tool("awake")?.perform(NookCommand(tool: "awake", action: "toggle")) }),
        (9, Pref.shortcutFloat, { AppModel.shared.tool("float")?.perform(NookCommand(tool: "float", action: "toggle")) }),
    ]

    func install() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
        reload()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    /// Re-register only when a binding actually changed.
    func reload() {
        let stored = Self.bindings.map { Pref.string($0.key) }
        guard stored != lastStored else { return }
        lastStored = stored
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        for b in Self.bindings {
            guard let s = Shortcut(stored: Pref.string(b.key)) else { continue }
            if let ref = Self.register(s, id: b.id) {
                refs[b.id] = ref
                Self.actions[b.id] = b.action
            }
        }
    }

    /// Is this combo free system-wide? (Another app may hold it.)
    func isAvailable(_ s: Shortcut, ignoring key: String) -> Bool {
        if let current = Shortcut(stored: Pref.string(key)), current == s { return true }
        guard let ref = Self.register(s, id: 99) else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    private static func register(_ s: Shortcut, id: UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E4F_4F4B), id: id) // 'NOOK'
        let status = RegisterEventHotKey(s.keyCode, s.carbonModifiers, hotKeyID, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        return status == noErr ? ref : nil
    }

    fileprivate static func fire(_ id: UInt32) { actions[id]?() }
}

private nonisolated func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    MainActor.assumeIsolated { Hotkeys.fire(id) }
    return noErr
}

/// Click, then press a combo. Esc cancels, Delete clears.
struct ShortcutRecorder: View {
    let key: String
    @AppStorage private var stored: String
    @State private var recording = false
    @State private var message: String?
    @State private var monitor: Any?

    init(key: String) {
        self.key = key
        _stored = AppStorage(wrappedValue: "", key)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Press keys…" : (Shortcut(stored: stored)?.label ?? "Record"))
                    .font(.system(.body, design: .rounded).monospaced())
                    .frame(minWidth: 96)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            if !stored.isEmpty, !recording {
                Button { stored = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear shortcut")
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.red).transition(.opacity)
            }
        }
        .animation(Motion.exit, value: message)
        .onDisappear(perform: stop)
    }

    private func start() {
        message = nil
        recording = true
        // Every key goes to the recorder while it's listening, so the closure always swallows it.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        if event.keyCode == 53 { return stop() }                  // Esc
        if event.keyCode == 51 { stored = ""; return stop() }     // Delete
        guard let s = Shortcut.from(event) else {
            message = "Include ⌘, ⌥ or ⌃"
            return
        }
        if AppModel.shared.hotkeys.isAvailable(s, ignoring: key) {
            stored = s.stored
        } else {
            message = "In use by another app"
        }
        stop()
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
