import Foundation
import NookCore

/// `nook …` — the same binary run with arguments. It never starts the UI: reads come from the
/// JSON state files, writes are validated here and forwarded to the running app as a
/// `nook://` URL (macOS launches Nook if it isn't running). Exit codes: 0 ok, 1 couldn't reach
/// the app, 2 bad input.
enum CLI {
    static func run(_ argv: [String]) -> Int32 {
        guard let cmd = NookCommand(argv: argv), !["help", "-h", "--help"].contains(cmd.tool) else {
            print(usage)
            return 0
        }
        switch cmd.tool {
        case "calc":
            let input = ([cmd.action] + cmd.args).joined(separator: " ")
            guard let answer = QuickAnswer.result(input) else {
                return fail("Try nook calc '120 * 15%' or nook calc '5 km to mi'.")
            }
            if cmd.json, let data = try? JSONEncoder().encode(["answer": answer]) {
                print(String(decoding: data, as: UTF8.self))
            } else { print(answer) }
            return 0
        case "folder":
            let done = ["": "Opened the Nook folder.", "close": "Closed the Nook folder."][cmd.action] ?? "Clicked the \(cmd.action) tile."
            return forward(cmd, done)
        case "notch":
            guard cmd.args.isEmpty, ["", "show", "toggle", "close"].contains(cmd.action) || NotchController.destination(cmd.action) != nil else {
                return fail("Usage: nook notch [show|toggle|close|today|media|tray|task|note|focus]")
            }
            return forward(cmd, "Updated Quick Actions.")
        case "settings": return forward(cmd, "Opened Nook settings.")
        case "quit": return forward(cmd, "Quit Nook.")
        case "tour": return forward(cmd, "Starting the tour.")
        case "update": return forward(cmd, "Checking for a newer Nook; it installs and restarts if there is one.")
        case "version", "--version":
            print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
            return 0
        default: break
        }
        guard let tool = Registry.makeTools().first(where: { $0.id == cmd.tool }) else {
            return fail("Unknown command '\(cmd.tool)'. Run `nook help`.")
        }
        switch tool.cli(cmd) {
        case .output(let text):
            print(text)
            return 0
        case .forward(let text, let corrected):
            return forward(corrected ?? cmd, text)
        case .failure(let text):
            return fail(text)
        }
    }

    private static func forward(_ cmd: NookCommand, _ message: String) -> Int32 {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", cmd.url.absoluteString] // -g: don't bring Nook forward
        do {
            try open.run()
            open.waitUntilExit()
        } catch {
            FileHandle.standardError.write(Data("Couldn't reach Nook: \(error.localizedDescription)\n".utf8))
            return 1
        }
        guard open.terminationStatus == 0 else {
            FileHandle.standardError.write(Data("Couldn't reach Nook. Is it in Applications?\n".utf8))
            return 1
        }
        if !message.isEmpty { print(message) }
        return 0
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 2
    }

    static var usage: String {
        let tools = Registry.makeTools().flatMap(\.cliUsage).map { "  " + $0 }.joined(separator: "\n")
        return """
        nook — control the Nook menu bar app

        Usage:
        \(tools)
          nook folder [close|<tool>]                open or close the folder, or click a tile
          nook calc '5 km to mi' [--json]          calculate locally or convert units
          nook notch [show|toggle|close]             open Quick Actions at the top of the display
          nook notch today|media|tray|task|note|focus      go straight to a section or draft
          nook settings [general|appearance|notch|<tool>|shortcuts|agents|advanced]
          nook tour                                 show the welcome tour again
          nook update                               install the newest release from GitHub
          nook version
          nook quit
          nook help

        Add --json to any read for machine-readable output.
        State files: ~/Library/Application Support/Nook/<tool>.json
        """
    }
}
