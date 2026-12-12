import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Only the companion app manages its network, paired devices and permissions.
enum Companion {
    case clipSync, miniCast

    var name: String { self == .clipSync ? "ClipSync" : "MiniCast Host" }
    var identifier: String { self == .clipSync ? "com.srihariphs.clipsync" : "com.example.minicast.host" }
    var guide: URL { URL(string: "https://github.com/SrihariPHS/" + (self == .clipSync ? "clipsync" : "minicast"))! }
    var notice: String {
        switch self {
        case .clipSync: "Launching ClipSync can resume clipboard sharing with saved devices. Use it only on a trusted network. Transfers are unencrypted."
        case .miniCast: "Launching the host can allow paired devices to see or control this Mac. Manage pairing and access in its menu."
        }
    }

    var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
    }
    var url: URL? {
        if let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) { return url }
        let file = self == .clipSync ? "ClipSync.app" : "MiniCastHost.app"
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
            HStack {
                if app.running != nil {
                    Button("Open menu") { openMenu() }
                } else if let url = app.url {
                    Button(launching ? "Launching…" : "Launch \(app.name)") { launch(url) }
                        .disabled(launching)
                }
                Link("Setup guide", destination: app.guide)
            }
            if let message { Note(message) }
        }
        .onAppear { status = app.status }
        .onReceive(events.publisher(for: NSWorkspace.didLaunchApplicationNotification), perform: refresh)
        .onReceive(events.publisher(for: NSWorkspace.didTerminateApplicationNotification), perform: refresh)
    }

    private func refresh(_ event: Notification) {
        guard let changed = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              changed.bundleIdentifier == app.identifier else { return }
        message = nil
        status = app.status
    }

    private func launch(_ url: URL) {
        launching = true
        Task {
            defer { launching = false; status = app.status }
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
            catch { message = error.localizedDescription }
        }
    }

    private func openMenu() {
        guard let running = app.running else { status = app.status; return }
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
    func panel() -> AnyView {
        AnyView(MiniCastControls().padding(14).frame(width: FolderView.panelWidth))
    }
    func settings() -> AnyView { AnyView(MiniCastSettings()) }
    func cli(_ cmd: NookCommand) -> CLIResult {
        guard ["", "status"].contains(cmd.action.lowercased()) else { return .failure("Usage: nook minicast status [--json]") }
        return Companion.miniCast.report(json: cmd.json)
    }
    var cliUsage: [String] { ["nook minicast status [--json]            MiniCast Host installation and process status"] }
}

private struct MiniCastSettings: View {
    @AppStorage(Pref.miniCastShow) private var show = false
    var body: some View {
        Form {
            Toggle("Show MiniCast in the folder", isOn: $show)
            Section("Viewer") { MiniCastControls() }
            Section("Remote access · Beta") { CompanionControls(app: .miniCast) }
        }
    }
}
