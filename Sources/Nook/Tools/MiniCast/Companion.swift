import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Only the companion app manages its network, paired devices and permissions.
enum Companion {
    case clipSync, miniCast, tandem, flick

    var name: String {
        switch self {
        case .clipSync: "ClipSync"
        case .miniCast: "MiniCast Host"
        case .tandem: "Tandem"
        case .flick: "Flick"
        }
    }

    var identifier: String {
        switch self {
        case .clipSync: "com.srihariphs.clipsync"
        case .miniCast: "com.example.minicast.host"
        case .tandem: "com.srihari.tandem.mac"
        case .flick: "local.srihari.Flick"
        }
    }

    var guide: URL? {
        switch self {
        case .clipSync: URL(string: "https://github.com/SrihariPHS/clipsync")
        case .miniCast: URL(string: "https://github.com/SrihariPHS/minicast")
        case .flick: URL(string: "https://github.com/SrihariPHS/Flick")
        case .tandem: nil
        }
    }

    var notice: String {
        switch self {
        case .clipSync: "Launching ClipSync can resume clipboard sharing with saved devices. Use it only on a trusted network. Transfers are unencrypted."
        case .miniCast: "Launching the host can allow paired devices to see or control this Mac. Manage pairing and access in its menu."
        case .tandem: "For USB setup, enable USB debugging, approve this Mac on your phone, then select the phone in Tandem. For Wi-Fi, choose Add wireless phone."
        case .flick: "Control this Mac by talking or typing."
        }
    }

    var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
    }

    var url: URL? {
        if let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
           Bundle(url: url)?.bundleIdentifier == identifier {
            return url
        }
        let file = self == .miniCast ? "MiniCastHost.app" : "\(name).app"
        return [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
            .map { $0.appending(path: file) }.first { Bundle(url: $0)?.bundleIdentifier == identifier }
    }
    var status: String { running != nil ? "Running" : url != nil ? "Installed · Stopped" : "Not installed" }

    func report(json: Bool) -> CLIResult {
        guard json else { return .output("\(name) · \(status)") }
        let values = ["installed": url != nil, "running": running != nil]
        guard let data = try? JSONEncoder().encode(values) else { return .failure("Could not read app status.") }
        return .output(String(decoding: data, as: UTF8.self))
    }
}

struct CompanionControls: View {
    let app: Companion
    @State private var status = ""
    @State private var appURL: URL?
    @State private var running = false
    @State private var message: String?
    @State private var launching = false
    private let events = NSWorkspace.shared.notificationCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(app.name).font(.headline)
                Spacer()
                Text(status).foregroundStyle(.secondary).font(.callout)
            }
            if app != .tandem { Note(app.notice) }
            ViewThatFits(in: .horizontal) {
                HStack { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            if app == .tandem { Note(appURL != nil ? app.notice : "Install Tandem to see your phone and other computers here.") }
            if let message { Note(message).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, 10)
        .onAppear { refresh() }
        .onReceive(events.publisher(for: NSWorkspace.didLaunchApplicationNotification), perform: appChanged)
        .onReceive(events.publisher(for: NSWorkspace.didTerminateApplicationNotification), perform: appChanged)
    }

    @ViewBuilder private var actions: some View {
        if running && app != .tandem {
            Button("Open Menu") { openMenu() }
        } else if let appURL {
            Button(launching ? "Opening…" : app == .tandem ? "Open Tandem" : "Launch \(app.name)") { launch(appURL) }
                .disabled(launching)
        } else if !status.isEmpty {
            Button("Check Again") { refresh() }
        }
        if let guide = app.guide { Link("Setup Guide", destination: guide) }
    }

    private func appChanged(_ event: Notification) {
        guard let changed = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              changed.bundleIdentifier == app.identifier else { return }
        refresh()
    }

    private func refresh(clearMessage: Bool = true) {
        appURL = app.url
        running = app.running != nil
        status = running ? "Running" : appURL != nil ? "Installed · Stopped" : "Not installed"
        if clearMessage { message = nil }
    }

    private func launch(_ url: URL) {
        message = nil
        launching = true
        Task {
            defer { launching = false; refresh(clearMessage: false) }
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
            catch { message = "Couldn’t open \(app.name). \(error.localizedDescription)" }
        }
    }

    private func openMenu() {
        guard let running = app.running else { refresh(); return }
        if AXIsProcessTrusted(), let bar = AppModel.shared.tool("menubar") as? MenuBarTool {
            bar.refresh()
            if let item = bar.items.first(where: { $0.pid == running.processIdentifier }) {
                bar.open(item)
                return
            }
        }
        message = "Click the \(app.name) icon in the Mac menu bar. Opening it from Nook requires Accessibility access and a visible menu icon."
    }
}

final class MiniCastTool: NookTool {
    let id = "minicast"
    let name = "Tandem"
    let symbol = "macbook.and.iphone"
    var showsTile: Bool { Pref.bool(Pref.miniCastShow) }
    var hasPanel: Bool { true }
    var tint: Color { .indigo }
    func panel() -> AnyView { AnyView(MiniCastPanel()) }
    func settings() -> AnyView { AnyView(MiniCastSettings()) }
    func start() { TandemService.shared.start() }
    func willTerminate() { TandemService.shared.willTerminate() }

    private static let usage = "Usage: nook tandem [status|devices] [--json] | on | off | open <device> | add | unused <15m|1h|never> | app"
    func cli(_ cmd: NookCommand) -> CLIResult {
        let words = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "status" where cmd.tool == "minicast", "" where cmd.tool == "minicast": return Companion.miniCast.report(json: cmd.json)
        case "", "status", "tandem-status":
            let on = TandemService.listening, minutes = Pref.int(Pref.tandemUnused, 15)
            if cmd.json { return .output("{\"installed\":\(TandemService.installed),\"on\":\(on),\"unusedMinutes\":\(minutes)}") }
            return .output(!TandemService.installed ? "Tandem isn’t on this Mac." : on ? "Tandem is on" : "Tandem is off")
        case "devices":
            let seen = TandemDevice.remembered
            if cmd.json { return (try? JSONEncoder().encode(seen)).map { .output(String(decoding: $0, as: UTF8.self)) } ?? .failure("Could not read the devices.") }
            return .output(seen.isEmpty ? "No devices yet. Turn Tandem on and open its page once." : seen.map { $0.name + "  " + $0.detail }.joined(separator: "\n"))
        case "unused":
            guard let m = OnDemand.minutes(words) else { return .failure("Say how long: nook tandem unused 15m, 1h or never") }
            return .forward(m == 0 ? "Tandem stays on until you turn it off." : "Tandem turns itself off after \(Fmt.short(Double(m) * 60)) without use.")
        case "open" where !words.isEmpty:
            guard Self.device(words) != nil else { return .failure("No device called “\(words)”. See nook tandem devices.") }
            fallthrough
        case "on", "off", "add", "app", "open", "open-tandem":
            guard TandemService.installed else { return .failure("Tandem isn’t on this Mac.") }
            return .forward(["on": "Turning Tandem on.", "off": "Turning Tandem off.", "add": "Opening Add a device."][cmd.action.lowercased()] ?? (words.isEmpty ? "Opening Tandem." : "Opening \(words)."))
        default: return .failure(Self.usage)
        }
    }
    static func device(_ words: String) -> TandemDevice? {
        let all = TandemDevice.remembered, w = words.lowercased()
        return all.first { $0.name.lowercased() == w || $0.id == words } ?? all.first { $0.name.lowercased().hasPrefix(w) }
    }
    func perform(_ cmd: NookCommand) {
        let service = TandemService.shared, words = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "on": Task { if await !service.turnOn() { AppModel.shared.folder.open(select: "minicast") } }
        case "off": Task { await service.look(); await service.turnOff() }
        case "add": service.add()
        case "app", "open-tandem": service.setUp()
        case "unused": if let m = OnDemand.minutes(words) { UserDefaults.standard.set(m, forKey: Pref.tandemUnused); service.rest() }
        case "open", "devices", "": if let d = Self.device(words), !words.isEmpty { service.open(d) } else { AppModel.shared.folder.open(select: "minicast") }
        default: break
        }
    }

    var cliUsage: [String] {
        ["nook tandem on|off                       Turn Tandem on or off. It also turns itself off when unused",
         "nook tandem open <device>                Show a phone or computer in its own window",
         "nook tandem add                          Add a phone or computer",
         "nook tandem status|devices [--json]      Is it on, and what it last saw",
         "nook tandem unused 15m                   Turn off after this long without use: 15m, 1h, never",
         "nook tandem app                          Open the Tandem app to set up a phone or share this Mac",
         "nook minicast status [--json]            MiniCast Host installation and process status"]
    }
}

/// On or off, and when it stops by itself.
private struct TandemControls: View {
    @State private var service = TandemService.shared
    @AppStorage(Pref.tandemUnused) private var unused = 15
    var body: some View {
        Group {
            LabeledContent {
                Button(service.state == .on ? "Turn off" : service.state == .off ? "Turn on" : "One moment…") { Task { if service.state == .on { await service.turnOff() } else { await service.turnOn() } } }
                    .disabled(service.state == .starting || service.state == .stopping)
            } label: { Text(service.state == .on ? "Tandem is on" : "Tandem is off") }
            Note(service.problem ?? "While it’s off it uses no battery, and other devices can’t reach this Mac through Tandem.")
            Choose("Turn off when unused for", selection: $unused, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: unused) { service.rest() }
            if TandemService.hasJob {
                Toggle("Start when I log in", isOn: Binding(get: { service.always }, set: { on in Task { await service.startAtLogin(on) } }))
                Note("Keeps it on all day, so your phone and other computers can always reach this Mac. Uses a little battery.")
            }
        }
        .task { await service.look() }
    }
}

private struct MiniCastPanel: View {
    @State private var showViewer = MiniCastViewer.shared.active

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TandemControls()
            CompanionControls(app: .tandem)
            Divider()
            DisclosureGroup("MiniCast, the older way", isExpanded: $showViewer) {
                if showViewer { MiniCastControls().padding(.top, 8) }
            }
        }
        .padding(14)
        .panelFrame(.leading)
    }
}

private struct MiniCastSettings: View {
    @State private var old = MiniCastViewer.shared.active
    var body: some View {
        Form {
            Section("Tandem") { if TandemService.installed { TandemControls() } }
            Section("Set up a phone, or share this Mac") { CompanionControls(app: .tandem) }
            Section {
                DisclosureGroup("MiniCast, the older way", isExpanded: $old) {
                    CompanionControls(app: .miniCast)
                    MiniCastControls()
                }
            }
        }
    }
}
