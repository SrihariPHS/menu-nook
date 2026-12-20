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
@Observable
final class Hotkeys {
    private(set) var unavailable = Set<String>()
    private static var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var observer: NSObjectProtocol?
    private var lastStored: [String] = []

    static let bindings: [(id: UInt32, key: String, action: () -> Void)] = [
        (1, Pref.shortcutBook, { (AppModel.shared.tool("book") as? BookTool)?.toggleFromKeyboard() }),
        (2, Pref.shortcutTimer, { AppModel.shared.notch.reveal("timer", typing: true) }),
                (4, Pref.shortcutPlan, { AppModel.shared.notch.reveal("plan", typing: true) }),
        (5, Pref.shortcutSpeak, { AppModel.shared.tool("speak")?.perform(NookCommand(tool: "speak", action: "now")) }),
        (6, Pref.shortcutWisdom, { AppModel.shared.tool("wisdom")?.perform(NookCommand(tool: "wisdom", action: "now")) }),
        (7, Pref.shortcutMenuBar, { AppModel.shared.tool("menubar")?.perform(NookCommand(tool: "menubar", action: "toggle")) }),
        (8, Pref.shortcutAwake, { AppModel.shared.tool("awake")?.perform(NookCommand(tool: "awake", action: "toggle")) }),
        (9, Pref.shortcutFloat, { (AppModel.shared.tool("float") as? FloatTool)?.toggleFloat() }),
        (10, Pref.shortcutX, { (AppModel.shared.tool("float") as? FloatTool)?.toggleFeed(FeedsTool.primary) }),
        (12, Pref.shortcutNotch, { AppModel.shared.notch.toggle(keyboard: true) }),
        (11, Pref.shortcutInbox, { flip("inbox") }),
        (13, "shortcut.clipboard", { flip("clipboard") }),
        (14, "shortcut.tray", { flip("tray") }),
        (15, "shortcut.media", { flip("media") }),
        (16, "shortcut.stats", { flip("stats") }),
        (17, "shortcut.mirror", { flip("mirror") }),
        (18, "shortcut.minicast", { flip("minicast") }),
        (21, "shortcut.flick", { flip("flick") }),
        (19, "shortcut.clean", { flip("clean") }),
        (20, "shortcut.remind", { Remind.about(Remind.inFront()) }),
    ]
    /// Opens a tool's page, or closes it if it's the one showing.
    private static func flip(_ id: String) {
        let notch = AppModel.shared.notch
        // A tool you turned off comes back on when you ask for it by its own shortcut.
        if !Strip.reachable(id) { Strip.set(id, true) }
        notch.flip(id)
    }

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
        nine(Pref.bool(Pref.clipboardQuick) && Pref.bool(Pref.clipboardShow))
        guard stored != lastStored else { return }
        lastStored = stored
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        Self.actions.removeAll()
        unavailable.removeAll()
        for b in Self.bindings {
            guard let s = Shortcut(stored: Pref.string(b.key)) else { continue }
            if let ref = Self.register(s, id: b.id) {
                refs[b.id] = ref
                Self.actions[b.id] = b.action
            } else { unavailable.insert(b.key) }
        }
    }

    /// Is this combo free system-wide? (Another app may hold it.)
    func isAvailable(_ s: Shortcut, ignoring key: String) -> Bool {
        if let current = Shortcut(stored: Pref.string(key)), current == s, !unavailable.contains(key) { return true }
        guard let ref = Self.register(s, id: 99) else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    private var numbers: [EventHotKeyRef] = []
    /// ⌃⌘1–9, while asked for.
    private func nine(_ on: Bool) {
        guard on == numbers.isEmpty else { return }
        numbers.forEach { UnregisterEventHotKey($0) }
        numbers.removeAll()
        guard on else { return }
        for (i, code) in [UInt32(18), 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {
            Self.digits[300 + UInt32(i)] = { (AppModel.shared.tool("clipboard") as? ClipboardTool)?.quick(i + 1) }
            if let ref = Self.register(Shortcut(keyCode: code, modifiers: [.control, .command], display: ""), id: 300 + UInt32(i)) { numbers.append(ref) }
        }
    }
    private static var digits: [UInt32: () -> Void] = [:]

    private var borrowed: [EventHotKeyRef] = []
    /// Takes the four bare arrow keys while `action` is set, and gives them back on nil.
    func arrows(_ action: (@MainActor (UInt16) -> Void)?) {
        guard (action != nil) != !borrowed.isEmpty else { return }
        borrowed.forEach { UnregisterEventHotKey($0) }
        borrowed.removeAll()
        for code in UInt32(123)...126 {
            Self.actions[200 + code] = action.map { act in { act(UInt16(code)) } }
            if action != nil, let ref = Self.register(Shortcut(keyCode: code, modifiers: [], display: ""), id: 200 + code) { borrowed.append(ref) }
        }
    }

    private var escapeRef: EventHotKeyRef?
    private(set) var escapeArmed = false
    /// The checks' own copies leave your real Esc key alone while they run.
    static let takesRealEscape = true
    /// Takes the bare Esc key while `action` is set, and gives it back on nil: the open notch closes with it even
    /// when the app you are in still has the keyboard.
    func escape(_ action: (@MainActor () -> Void)?) {
        guard (action != nil) != escapeArmed else { return }
        if let escapeRef { UnregisterEventHotKey(escapeRef) }
        escapeRef = nil
        Self.actions[250] = action
        escapeArmed = action != nil
        if action != nil, Self.takesRealEscape { escapeRef = Self.register(Shortcut(keyCode: 53, modifiers: [], display: ""), id: 250) }
    }

    /// What pressing the borrowed Esc does (for the checks, which never press real keys).
    func pressEscape() { Self.actions[250]?() }

    private static func register(_ s: Shortcut, id: UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E4F_4F4B), id: id) // 'NOOK'
        let status = RegisterEventHotKey(s.keyCode, s.carbonModifiers, hotKeyID, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        return status == noErr ? ref : nil
    }

    fileprivate static func fire(_ id: UInt32) { (actions[id] ?? digits[id])?() }
}

private nonisolated func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    MainActor.assumeIsolated { Hotkeys.fire(id) }
    return noErr
}

/// Listens for one combo at a time. Esc cancels, Delete clears.
@Observable
final class KeyRecorder {
    let key: String
    private(set) var recording = false
    private(set) var message: String?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var others: [NSObjectProtocol] = []

    init(key: String) { self.key = key }

    var suggested: Shortcut? {
        let combo: (UInt32, String)
        switch key {
        case Pref.shortcutX: return Shortcut(keyCode: 126, modifiers: [.option], display: "↑")
        case Pref.shortcutNotch: combo = (45, "N")
        case Pref.shortcutInbox: combo = (34, "I")
        case Pref.shortcutBook: combo = (11, "B")
        case Pref.shortcutFloat: combo = (3, "F")
        case Pref.shortcutTimer: combo = (17, "T")
        case Pref.shortcutPlan: combo = (35, "P")
        case "shortcut.clipboard": return Shortcut(keyCode: 9, modifiers: [.control, .command], display: "V")
        default: return nil
        }
        return Shortcut(keyCode: combo.0, modifiers: [.command, .option], display: combo.1)
    }

    func start() {
        NotificationCenter.default.post(name: .nookRecordShortcut, object: nil)
        message = nil
        recording = true
        // Another recorder starting, or the window losing the keyboard, ends this one.
        others = [NSWindow.didResignKeyNotification, .nookRecordShortcut].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        }
        // Every key goes to the recorder while it's listening, so the closure always swallows it.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        if event.keyCode == 53 { message = nil; return stop() }                  // Esc
        if event.keyCode == 51 { return clear() }                                // Delete
        guard let s = Shortcut.from(event) else {
            message = "Include ⌘, ⌥ or ⌃"
            return
        }
        assign(s)
    }

    func assign(_ s: Shortcut) {
        if AppModel.shared.hotkeys.isAvailable(s, ignoring: key) {
            UserDefaults.standard.set(s.stored, forKey: key)
            message = nil
        } else {
            message = "Already in use. Try another."
        }
        stop()
    }

    func clear() { UserDefaults.standard.set("", forKey: key); message = nil; stop() }

    func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        others.forEach(NotificationCenter.default.removeObserver)
        others = []
    }
}

/// Click, then press a combo.
struct ShortcutRecorder: View {
    let key: String
    @AppStorage private var stored: String
    @State private var recorder: KeyRecorder

    init(key: String) {
        self.key = key
        _stored = AppStorage(wrappedValue: "", key)
        _recorder = State(initialValue: KeyRecorder(key: key))
    }

    var body: some View {
        let recording = recorder.recording
        HStack(spacing: 8) {
            if !recording, stored.isEmpty, let suggested = recorder.suggested {
                Button("Use " + suggested.label) { recorder.assign(suggested) }
                    .buttonStyle(.borderless)
            }
            Button {
                if recording { recorder.stop() } else { recorder.start() }
            } label: {
                Text(recording ? "Press keys…" : (Shortcut(stored: stored)?.label ?? "Record"))
                    .font(.system(.body, design: .rounded).monospaced())
                    .frame(minWidth: 96)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            .help(recording ? "Press a shortcut, or Esc to cancel" : "Record a new shortcut")
            .accessibilityLabel(recording ? "Listening for shortcut" : "Record shortcut")
            if !stored.isEmpty, !recording {
                Button { recorder.clear() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear shortcut")
            }
            if !recording && AppModel.shared.hotkeys.unavailable.contains(key) {
                Label("In use", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).help("macOS couldn’t register this shortcut. Record another one.")
            }
        }
        .padding(.bottom, recorder.message == nil ? 0 : 15)
        .overlay(alignment: .bottomTrailing) {
            if let message = recorder.message {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize()
            }
        }
        .animation(Motion.exit, value: recorder.message)
        .onDisappear { recorder.stop() }
    }
}

/// The shortcuts worth having first, in two ready-made sets.
enum ShortcutSet: String, CaseIterable {
    case letters = "Letters", arrows = "Arrow keys"
    static let keys = [Pref.shortcutNotch, Pref.shortcutX, Pref.shortcutBook, "shortcut.clipboard", Pref.shortcutTimer, Pref.shortcutPlan]
    private static let sides = [Pref.shortcutX: (UInt32(126), "↑"), Pref.shortcutBook: (123, "←"), "shortcut.clipboard": (124, "→")]
    /// What a key is in this set. The arrows are only for what you open again and again.
    func keys(for key: String) -> Shortcut? {
        if self == .arrows, let side = Self.sides[key] { return Shortcut(keyCode: side.0, modifiers: [.option], display: side.1) }
        return KeyRecorder(key: key).suggested
    }
    /// The set you have, if it is one of these untouched.
    static var now: ShortcutSet? { allCases.first { set in [Pref.shortcutX, Pref.shortcutBook].allSatisfy { Pref.string($0) == set.keys(for: $0)?.stored } } }
    @MainActor func use() {
        for key in Self.sides.keys { if let new = keys(for: key), AppModel.shared.hotkeys.isAvailable(new, ignoring: key) { UserDefaults.standard.set(new.stored, forKey: key) } }
    }
}

/// A shortcut drawn as the keys it is, which go down as you would press them.
struct KeyCaps: View {
    let shortcut: Shortcut
    var down = false
    var side: CGFloat = 38
    var body: some View {
        HStack(spacing: side * 0.14) {
            ForEach(Array(shortcut.label.enumerated()), id: \.offset) { _, key in
                Text(String(key)).font(.system(size: side * 0.46, weight: .semibold))
                    .foregroundStyle(down ? .black : .white)
                    .frame(width: side, height: side)
                    .background(.white.opacity(down ? 0.95 : 0.16), in: .rect(cornerRadius: side * 0.28, style: .continuous))
                    .scaleEffect(down && Motion.moves ? 0.9 : 1)
            }
        }
        .animation(down ? Motion.press : Motion.rebound, value: down)
        .accessibilityElement().accessibilityLabel(shortcut.label)
    }
}

/// The same, in the notch.
struct HoodRecorder: View {
    let key: String
    @AppStorage private var stored: String
    @State private var recorder: KeyRecorder

    init(key: String) {
        self.key = key
        _stored = AppStorage(wrappedValue: "", key)
        _recorder = State(initialValue: KeyRecorder(key: key))
    }

    var body: some View {
        let recording = recorder.recording, taken = AppModel.shared.hotkeys.unavailable.contains(key)
        HStack(spacing: 6) {
            HoodButton(title: recording ? "Press the keys" : Shortcut(stored: stored)?.label ?? "Set a shortcut", symbol: recording ? "record.circle" : stored.isEmpty ? "command" : "keyboard", filled: recording, label: true) {
                if recording { recorder.stop() } else { if AppModel.shared.notch.isOpen { AppModel.shared.notch.pin() }; recorder.start() }
            }
            if !stored.isEmpty, !recording { HoodButton(title: "Clear the shortcut", symbol: "xmark") { recorder.clear() } }
            if let words = recorder.message ?? (taken && !recording ? "Another app has it" : nil) {
                Text(words).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.orange).lineLimit(1).transition(.blurFade)
            }
        }
        .animation(Motion.page, value: recorder.message)
        .animation(Motion.page, value: recording)
        .onDisappear { recorder.stop() }
    }
}

private extension Notification.Name {
    static let nookRecordShortcut = Notification.Name("NookRecordShortcut")
}
