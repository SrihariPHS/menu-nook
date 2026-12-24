import Foundation
import NookCore

/// `nook tray …`. Links on web pages can reach what it does in the app, so nothing here starts sharing: `share`
/// shows the switch, and you press it.
enum TrayCommand {
    static let usage = "Usage: nook tray [list [--json] | add <file…> | remove <name> | clear | share [off]]"

    static func cli(_ cmd: NookCommand) -> CLIResult {
        let files = JSONStore<FileTray>.appSupport("tray").load().value?.files ?? [], shared = Pref.bool(Pref.trayShare)
        func found(_ name: String) -> URL? { files.first { $0.lastPathComponent == name } ?? files.first { $0.lastPathComponent.localizedCaseInsensitiveContains(name) } }
        switch cmd.action.lowercased() {
        case "", "list", "status":
            if cmd.json {
                let all: [String: Any] = ["shared": shared, "files": files.map { ["name": $0.lastPathComponent, "path": $0.path] }]
                return .output(String(decoding: (try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8), as: UTF8.self))
            }
            return .output((files.isEmpty ? "Nothing in the tray" : files.map(\.lastPathComponent).joined(separator: "\n")) + (shared ? "\nShared with your devices" : ""))
        case "add":
            let paths = cmd.args.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }
            guard !paths.isEmpty else { return .failure("Say which file: nook tray add ~/Downloads/ticket.pdf") }
            if let gone = paths.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) { return .failure("There’s no file at \(gone.path)") }
            // The app starts somewhere else, so it needs whole paths.
            return .forward(paths.count == 1 ? "\(paths[0].lastPathComponent) is in the tray." : "\(paths.count) files are in the tray.", NookCommand(tool: "tray", action: "add", args: paths.map(\.path)))
        case "remove":
            let name = cmd.args.joined(separator: " ")
            guard !name.isEmpty, let file = found(name) else { return .failure(name.isEmpty ? "Say which one: nook tray remove ticket" : "Nothing in the tray is called “\(name)”") }
            return .forward("Took out \(file.lastPathComponent)." + (shared ? " It leaves your other devices too." : ""), NookCommand(tool: "tray", action: "remove", args: [file.path]))
        case "clear": return .forward("The tray is empty.")
        case "share":
            switch cmd.args.first?.lowercased() {
            case nil, "on": return .forward(shared ? "The tray is shared. Opening its devices." : "Turn it on in the notch, and add your phone or a computer there.")
            case "off": return .forward("The tray is only on this Mac again.")
            default: return .failure(usage)
            }
        default: return .failure(usage)
        }
    }

    static func perform(_ cmd: NookCommand) {
        let notch = AppModel.shared.notch, tray = notch.tray
        switch cmd.action.lowercased() {
        case "add":
            let files = cmd.args.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !files.isEmpty { notch.receiveFiles(files, on: nil) }
        case "remove": cmd.args.forEach { tray.items.remove(URL(fileURLWithPath: $0)) }
        case "clear": tray.items.clear()
        case "share":
            if cmd.args.first?.lowercased() == "off" { return SyncHost.shared.shareTray(false) }
            tray.asksToShare = true
            notch.select("tray")
        default: notch.select("tray")
        }
    }
}
