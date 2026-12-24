import AppKit
import NookCore
import SwiftUI

/// Wipe the keyboard without typing. While it's on, key presses go nowhere; a click, the time
/// running out, or quitting Nook ends it. An event tap exists only for those seconds.
@Observable
final class CleanTool: NookTool {
    let id = "clean"
    let name = "Clean"
    var symbol: String { until == nil ? "keyboard" : "lock.fill" }
    var tint: Color { Color(red: 0.36, green: 0.72, blue: 0.78) }
    var showsTile: Bool { Pref.bool(Pref.cleanShow) }

    private(set) var until: Date?
    private(set) var refused = false
    /// A key was pressed and swallowed: the drawing on the page answers it.
    private(set) var presses = 0
    #if PORT
    @ObservationIgnored private var ear: Windows.Ear?
    #else
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    #endif
    @ObservationIgnored private var end: DispatchWorkItem?
    static let seconds = 60.0

    func lock() {
        guard until == nil else { return }
        guard AXIsProcessTrusted() else { refused = true; return }
        refused = false
        #if PORT
        guard Windows.values("keys.lock", ["on": true]).yes("ok") || !Windows.isHere else { refused = true; return }
        ear = Windows.on("keys.pressed") { [weak self] _ in self?.presses += 1 }
        #else
        // Key down, key up, modifiers, and the media keys (system-defined, type 14).
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue | 1 << CGEventType.flagsChanged.rawValue | 1 << 14)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { (AppModel.shared.tool("clean") as? CleanTool)?.unlock() }
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown { DispatchQueue.main.async { (AppModel.shared.tool("clean") as? CleanTool)?.presses += 1 } }
            return nil
        }, userInfo: nil) else { refused = true; return }
        let loop = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, .commonModes)
        (tap, source) = (port, loop)
        #endif
        withAnimation(Motion.page) { until = .now.addingTimeInterval(Self.seconds) }
        let work = DispatchWorkItem { [weak self] in self?.unlock() }
        end = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds, execute: work)
    }

    func unlock() {
        end?.cancel()
        #if PORT
        if ear != nil { Windows.call("keys.lock", ["on": false]); Windows.stop(ear); ear = nil }
        #else
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        (tap, source) = (nil, nil)
        #endif
        end = nil
        withAnimation(Motion.page) { until = nil }
    }

    func willTerminate() { unlock() }
    func panel() -> AnyView { AnyView(CleanPanel(tool: self)) }
    func settings() -> AnyView { AnyView(CleanSettings()) }
    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "off": unlock()
        default: AppModel.shared.notch.reveal(id); lock()
        }
    }
    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "on": .forward("Keyboard locked for a minute. Click Unlock, or run: nook clean off")
        case "off": .forward("Keyboard unlocked.")
        default: .failure("Usage: nook clean [on|off]")
        }
    }
    var cliUsage: [String] { ["nook clean [on|off]                      lock the keyboard for a minute so you can wipe it"] }
}

private struct CleanPanel: View {
    let tool: CleanTool
    private static let rows = [13, 13, 12, 11]

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 5) {
                ForEach(Self.rows.indices, id: \.self) { r in
                    HStack(spacing: 5) {
                        ForEach(0..<Self.rows[r], id: \.self) { c in
                            // A different key glints each time one is wiped.
                            let hit = tool.presses > 0 && (tool.presses * 17 + 5) % 49 == Self.rows.prefix(r).reduce(0, +) + c
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(hit ? 1 : tool.until == nil ? 0.2 : 0.42))
                                .frame(width: 24, height: 17)
                        }
                    }
                }
            }
            .animation(Motion.hover, value: tool.presses)
            .accessibilityHidden(true)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.until == nil ? "Clean your keyboard" : "Keyboard is locked").font(.system(size: 17, weight: .semibold))
                    if let until = tool.until {
                        Text(timerInterval: Date.now...until, countsDown: true).font(.system(size: 13, weight: .semibold)).monospacedDigit().opacity(0.7)
                    } else {
                        Text(tool.refused ? "Allow Nook under Privacy & Security → Accessibility first." : "Locks the keyboard for a minute so you can wipe it. The trackpad still works.")
                            .font(.system(size: 12, weight: .medium)).opacity(0.7)
                    }
                }
                Spacer()
                if tool.refused {
                    HoodButton(title: "Open Settings", symbol: "gearshape.fill", label: true) {
                        Allow.ask(.access)
                    }
                }
                HoodButton(title: tool.until == nil ? "Lock keyboard" : "Unlock", symbol: tool.until == nil ? "lock.fill" : "lock.open.fill", filled: true, label: true) {
                    tool.until == nil ? tool.lock() : tool.unlock()
                }
            }
        }
        .padding(14)
        .panelFrame()
        .onDisappear { tool.unlock() }
    }
}

private struct CleanSettings: View {
    var body: some View {
        Form {
            Note("Locks the keyboard for a minute so you can wipe it. Click Unlock to end early; closing the notch ends it too. Holding keys back needs Accessibility access.")
        }
    }
}
