import AppKit
#if !PORT
import ApplicationServices
#endif
import NookCore
import SwiftUI

/// Only the companion app manages its network, paired devices and permissions.
enum Companion {
    case clipSync, miniCast, tandem

    var name: String {
        switch self {
        case .clipSync: "ClipSync"
        case .miniCast: "MiniCast Host"
        case .tandem: "Tandem"
        }
    }

    var identifier: String {
        switch self {
        case .clipSync: "com.srihariphs.clipsync"
        case .miniCast: "com.example.minicast.host"
        case .tandem: "com.srihari.tandem.desktop"
        }
    }

    var guide: URL? {
        switch self {
        case .clipSync: URL(string: "https://github.com/SrihariPHS/clipsync")
        case .miniCast: URL(string: "https://github.com/SrihariPHS/minicast")
        case .tandem: nil
        }
    }

    var notice: String {
        switch self {
        case .clipSync: "Launching ClipSync can resume clipboard sharing with saved devices. Use it only on a trusted network. Transfers are unencrypted."
        case .miniCast: "Launching the host can allow paired devices to see or control this Mac. Manage pairing and access in its menu."
        case .tandem: ""
        }
    }

    #if PORT
    private var file: String { switch self { case .clipSync: "clipsync.exe"; case .miniCast: "MiniCastHost.exe"; case .tandem: "Tandem.exe" } }
    var running: NSRunningApplication? { Windows.values("process.find", ["name": file]).whole("id").flatMap { NSRunningApplication(processIdentifier: Int32($0)) } }
    var url: URL? { self == .clipSync ? SyncHost.installed : Windows.values("app.find", ["file": file]).text("path").map { URL(filePath: $0) } }
    #else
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
    #endif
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
            Note(app.notice)
            ViewThatFits(in: .horizontal) {
                HStack { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            if let message { Note(message).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, 10)
        .onAppear { refresh() }
        .onReceive(events.publisher(for: NSWorkspace.didLaunchApplicationNotification), perform: appChanged)
        .onReceive(events.publisher(for: NSWorkspace.didTerminateApplicationNotification), perform: appChanged)
    }

    @ViewBuilder private var actions: some View {
        if running {
            Button("Open Menu") { openMenu() }
        } else if let appURL {
            Button(launching ? "Opening…" : "Launch \(app.name)") { launch(appURL) }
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
        #if !PORT
        if AXIsProcessTrusted(), let bar = AppModel.shared.tool("menubar") as? MenuBarTool {
            bar.refresh()
            if let item = bar.items.first(where: { $0.pid == running.processIdentifier }) {
                bar.open(item)
                return
            }
        }
        #endif
        message = "Click the \(app.name) icon in the Mac menu bar. Opening it from Nook requires Accessibility access and a visible menu icon."
    }
}

final class MiniCastTool: NookTool {
    let id = "minicast"
    let name = "Tandem"
    let symbol = "macbook.and.iphone"
    var showsTile: Bool { Pref.bool(Pref.miniCastShow) }
    var tint: Color { .indigo }
    func settings() -> AnyView { AnyView(MiniCastSettings()) }
    func start() { TandemService.shared.start() }
    func willTerminate() { TandemService.shared.willTerminate() }

    private static let usage = "Usage: nook tandem [status|devices] [--json] | on | off | open <device> | add | disconnect | unused <15m|1h|never>"
    func cli(_ cmd: NookCommand) -> CLIResult {
        let words = cmd.args.joined(separator: " "), action = cmd.action.lowercased(), on = TandemService.wanted
        switch action {
        case "status" where cmd.tool == "minicast", "" where cmd.tool == "minicast": return Companion.miniCast.report(json: cmd.json)
        case "", "status", "tandem-status":
            let up = on && TandemService.listening
            if cmd.json { return .output("{\"on\":\(on),\"answering\":\(up),\"unusedMinutes\":\(Pref.int(Pref.tandemUnused, 0))}") }
            return .output(!on ? "Tandem is off" : up ? "Tandem is on" : Pref.int(Pref.tandemUnused, 0) > 0 ? "Tandem is on, and resting until you use it" : "Tandem is on, but isn’t answering. Is Nook open?")
        case "devices":
            let seen = TandemDevice.remembered
            if cmd.json { return (try? JSONEncoder().encode(seen)).map { .output(String(decoding: $0, as: UTF8.self)) } ?? .failure("Could not read the devices.") }
            return .output(seen.isEmpty ? "No devices yet. See nook tandem add" : seen.map { $0.name + "  " + $0.detail }.joined(separator: "\n"))
        case "unused":
            guard let m = OnDemand.minutes(words) else { return .failure("Say how long: nook tandem unused 15m, 1h or never") }
            return .forward(m == 0 ? "Tandem stays ready while it is on." : "Tandem rests after \(Fmt.short(Double(m) * 60)) without use. Your other devices can’t reach this Mac while it does.")
        case "on": return !TandemService.here ? .failure("Tandem isn’t on this Mac.") : .forward(Pref.bool(Pref.tandemBefore) ? "Turning Tandem on." : "Nook is showing the switch. The first time, turn it on there.")
        case "off": return .forward("Turning Tandem off.")
        case "open" where !words.isEmpty:
            guard on else { return .failure("Tandem is off. Turn it on with nook tandem on.") }
            guard Self.device(words) != nil else { return .failure("No device called “\(words)”. See nook tandem devices.") }
            return .forward("Opening \(words).")
        case "add", "disconnect":
            guard on else { return .failure("Tandem is off. Turn it on with nook tandem on.") }
            return .forward(action == "add" ? "Opening your devices." : "Disconnecting everyone from this Mac.")
        case "open", "app": return .forward("Opening Tandem.")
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
        // Web pages can open these links too, so the first time is always the switch itself.
        case "on": Pref.bool(Pref.tandemBefore) ? ConnectedApp.tandem.connect() : AppModel.shared.notch.reveal("minicast")
        case "off": service.turn(false)
        case "add": service.show(nil)
        case "disconnect": service.disconnect()
        case "unused": if let m = OnDemand.minutes(words) { UserDefaults.standard.set(m, forKey: Pref.tandemUnused); service.rest() }
        case "open", "devices", "app", "": if let d = Self.device(words), !words.isEmpty { service.show(d) } else { AppModel.shared.notch.reveal("minicast") }
        default: break
        }
    }

    var cliUsage: [String] {
        ["nook tandem on|off                       Use your other computers here, and this Mac from them. Off, nothing of it runs",
         "nook tandem open <device>                Show a computer or Android phone in its own window",
         "nook tandem add                          Add a device, and choose what each may do here",
         "nook tandem disconnect                   End every session with this Mac",
         "nook tandem status|devices [--json]      Is it on, and what it last saw",
         "nook tandem unused 15m                   Rest after this long without use: 15m, 1h, never",
         "nook minicast status [--json]            MiniCast Host installation and process status"]
    }
}

private struct TandemControls: View {
    @State private var service = TandemService.shared
    @AppStorage(Pref.tandemUnused) private var unused = 0
    var body: some View {
        Section {
            if let trouble = service.trouble {
                LabeledContent { Button(trouble.button, action: trouble.act) } label: { Text(trouble.text) }
            } else if let problem = service.problem { Note(problem) }
            LabeledContent { Button("Open") { service.show(nil) } } label: { Text("Your devices, and what each may do here") }
            if !service.sessions.isEmpty {
                LabeledContent { Button("Disconnect") { service.disconnect() } } label: { Text("Using this Mac now: " + Array(Set(service.sessions.map(\.name))).sorted().formatted(.list(type: .and))) }
            }
            if service.onlySeen { LabeledContent { Button("Allow it") { service.permit("askInput") } } label: { Text("Your devices can see this Mac but not use it, until macOS lets Nook control it") } }
            if !service.open { Note("This Mac lets nobody in at the moment. That is in Your devices, under This computer.") }
            if service.byApp { Note("The Tandem app is open too, so it does the work. Quit it, and Nook takes over with the same devices.") }
        } header: { Text("This Mac") } footer: { Note("Only devices you say yes to get in, and Nook always shows when one of them can see this screen. The first time, macOS asks whether Nook may record the screen and control this Mac: say yes for other devices to see and use it.") }
        Section {
            Text("A phone or tablet, to use this Mac: nothing but Tailscale. Open Your devices and scan the code.")
            Text("Another computer: Tandem too. On a Mac that is Nook with this switch on; on Windows and Linux, the Tandem app.")
            Text("An Android phone, to use it from here: the Tandem app on the phone.")
        } header: { Text("What the other device needs") } footer: { Note("Tailscale is free, and lets your own devices reach each other from anywhere, encrypted. Sign in to it with the same account on each.") }
        Section {
            Choose("Rest when unused for", selection: $unused, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: unused) { service.rest() }
            Note(unused == 0 ? "It waits quietly for your devices, and costs almost nothing while it does." : "While it rests your other devices can’t reach this Mac. Opening one of them here wakes it.")
        }
    }
}

private struct MiniCastSettings: View {
    #if !PORT
    @State private var old = MiniCastViewer.shared.active
    #endif
    @AppStorage(Pref.tandemOn) private var on = false
    var body: some View {
        Form {
            if on { TandemControls() }
            #if !PORT
            Section {
                DisclosureGroup("MiniCast, the older way", isExpanded: $old) {
                    CompanionControls(app: .miniCast)
                    MiniCastControls()
                }
            }
            #endif
        }
    }
}
