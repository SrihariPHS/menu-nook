import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Only the companion app manages its network, paired devices and permissions.
enum Companion {
    case clipSync, miniCast, tandem

    // Tandem's All devices button opens this URL. Its setup screens have no deep links.
    static let tandemHome = URL(string: "http://localhost:48480")!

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
        case .tandem: "com.srihari.tandem.mac"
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
        case .tandem: "For USB setup, enable USB debugging, approve this Mac on your phone, then select the phone in Tandem. For Wi-Fi, choose Add wireless phone."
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
            if app == .tandem {
                if appURL != nil {
                    Note(app.notice).fixedSize(horizontal: false, vertical: true)
                } else if !status.isEmpty {
                    Note("Install Tandem to set up an Android phone on this Mac.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Note("To use your phone as a remote, choose Add a device → Phone in the browser. If the page is unavailable, open Tandem first, then reload it.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message { Note(message).fixedSize(horizontal: false, vertical: true) }
        }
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
        if app == .tandem {
            Button("All Devices in Browser") {
                message = NSWorkspace.shared.open(Companion.tandemHome) ? nil : "Couldn’t open Tandem in your browser."
            }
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
    let name = "MiniCast"
    let symbol = "display.2"
    var showsTile: Bool { Pref.bool(Pref.miniCastShow) }
    var hasPanel: Bool { true }
    var tint: Color { .indigo }
    func panel() -> AnyView { AnyView(MiniCastPanel()) }
    func settings() -> AnyView { AnyView(MiniCastSettings()) }
    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "status": return Companion.miniCast.report(json: cmd.json)
        case "tandem-status" where cmd.args.isEmpty: return Companion.tandem.report(json: cmd.json)
        case "open-tandem" where cmd.args.isEmpty && !cmd.json:
            guard Companion.tandem.url != nil else { return .failure("Tandem isn’t installed on this Mac.") }
            return .forward("Opening Tandem.")
        case "devices" where cmd.args.isEmpty && !cmd.json: return .forward("Opening Tandem All devices in your browser.")
        default: return .failure("Usage: nook minicast status [--json] | tandem-status [--json] | open-tandem | devices")
        }
    }
    func perform(_ cmd: NookCommand) {
        guard cmd.args.isEmpty, !cmd.json else { return }
        switch cmd.action.lowercased() {
        case "open-tandem":
            guard let url = Companion.tandem.url else {
                showHandoffError("Tandem isn’t installed on this Mac.")
                return
            }
            Task {
                do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
                catch { showHandoffError(error.localizedDescription) }
            }
        case "devices":
            if !NSWorkspace.shared.open(Companion.tandemHome) {
                showHandoffError("Your default browser couldn’t open Tandem’s All devices page.")
            }
        default: break
        }
    }

    var cliUsage: [String] {
        ["nook minicast status [--json]            MiniCast Host installation and process status",
         "nook minicast tandem-status [--json]     Tandem app installation and process status",
         "nook minicast open-tandem                Open Tandem for Android setup and Mac sharing",
         "nook minicast devices                    Open Tandem All devices in your browser"]
    }

    private func showHandoffError(_ detail: String) {
        Alerts.card(.init(symbol: symbol, tint: tint, title: "Couldn’t open Tandem", subtitle: detail,
                          actions: [.init(id: "dismiss", title: "OK")])) { _ in }
    }
}

private struct MiniCastPanel: View {
    @State private var showViewer = MiniCastViewer.shared.active

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CompanionControls(app: .tandem)
            Divider()
            DisclosureGroup("Legacy MiniCast Viewer", isExpanded: $showViewer) {
                if showViewer { MiniCastControls().padding(.top, 8) }
            }
        }
        .padding(14)
        .frame(width: FolderView.panelWidth, alignment: .leading)
    }
}

private struct MiniCastSettings: View {
    @AppStorage(Pref.miniCastShow) private var show = false
    var body: some View {
        Form {
            Toggle("Show the MiniCast tile", isOn: $show)
            Section("Devices and Phone Setup") { CompanionControls(app: .tandem) }
            Section("Legacy MiniCast Viewer") { MiniCastControls() }
            Section("Legacy MiniCast Remote Access") { CompanionControls(app: .miniCast) }
        }
    }
}
