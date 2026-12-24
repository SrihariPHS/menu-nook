#if PORT
import AppKit
#endif
import Foundation
import NookCore

/// `nook …` — the same binary run with arguments. It never starts the UI: reads come from the
/// JSON state files, writes are validated here and forwarded to the running app as a
/// `nook://` URL (macOS launches Nook if it isn't running). Exit codes: 0 ok, 1 couldn't reach
/// the app, 2 bad input.
enum CLI {
    static func run(_ argv: [String]) -> Int32 {
        guard let cmd = NookCommand(argv: argv), !["help", "-h", "--help"].contains(cmd.tool) else {
            #if PORT
            print(Here.words(usage))
            #else
            print(usage)
            #endif
            return 0
        }
        switch cmd.tool {
        case "folder", "notch":
            guard cmd.args.isEmpty, ["", "show", "toggle", "close"].contains(cmd.action) || NotchController.commands.contains(cmd.action) || Registry.makeTools().contains(where: { $0.id == cmd.action }) else {
                return fail("Usage: nook notch [show|toggle|close|home|all|sky|settings|tray|media|task|note|<tool>]")
            }
            return forward(cmd, "Opened in the notch.")
        case "say":
            // Rebuilt as one action, since the line is free text and the parser splits words.
            let line = ([cmd.action] + cmd.args).filter { !$0.isEmpty }.joined(separator: " ")
            guard QuickCommand.parse(line, tools: [], now: .now) != nil else { return fail("Usage: nook say <25m tea | a link | call mum tomorrow 4pm | a tool’s name>") }
            return forward(NookCommand(tool: "say", action: "line", args: [line]), "Done.")
        case "live":
            if ["", "list", "status"].contains(cmd.action) {
                let on = Pref.bool(Pref.notchActivity), kinds = LiveKind.list().map(\.rawValue)
                if cmd.json {
                    let all: [String: Any] = ["on": on, "kinds": kinds, "shape": LiveShape.now.rawValue, "side": Pref.string(Pref.liveSide), "timers": Pref.string(Pref.liveTimers)]
                    print(String(decoding: (try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8), as: UTF8.self))
                } else { print("\(on ? "On" : "Off"): \(kinds.joined(separator: ", "))\nShape: \(LiveShape.now.rawValue)  Side: \(Pref.string(Pref.liveSide))  Timers: \(Pref.string(Pref.liveTimers))") }
                return 0
            }
            guard LiveCenter.valid(cmd) else { return fail(LiveCenter.usage) }
            return forward(cmd, "Done.")
        case "weather":
            switch cmd.action {
            case "", "open": return forward(cmd, "Opened the weather.")
            case "off": return forward(cmd, "Weather is off.")
            case "set" where !cmd.args.isEmpty: return forward(cmd, "Looking up \(cmd.args.joined(separator: " "))…")
            case "list", "status":
                guard let saved = JSONStore<WeatherStore.Saved>.appSupport("weather").load().value, let place = saved.place, let r = saved.report else {
                    return fail("No weather yet. Choose a city: nook weather set <city>")
                }
                if cmd.json {
                    let encoder = JSONEncoder()
                    (encoder.outputFormatting, encoder.dateEncodingStrategy) = ([.prettyPrinted, .sortedKeys], .iso8601)
                    print(String(decoding: (try? encoder.encode(saved)) ?? Data("{}".utf8), as: UTF8.self))
                    return 0
                }
                var day = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                day.timeZone = r.calendar.timeZone
                print("\(place.name)  \(WeatherStore.degrees(r.temperature)) \(SkyScene.words(r.code))  checked \(r.fetched.formatted(date: .omitted, time: .shortened))")
                for d in r.week(at: .now) {
                    let ahead = r.ahead(d, at: .now)
                    print("\(d.at.formatted(day))  \(WeatherStore.degrees(d.high)) / \(WeatherStore.degrees(d.low))  \(SkyScene.words(ahead.code))  rain \(ahead.rain)%")
                }
                return 0
            default: return fail("Usage: nook weather [open|list|off|set <city>]")
            }
        case "settings": return forward(cmd, "Opened Nook settings.")
        case "quit": return forward(cmd, "Quit Nook.")
        case "tour": return forward(cmd, "Starting the tour.")
        case "tips":
            switch cmd.action {
            case "", "now": return forward(cmd, "Showing the next thing to set up, if there is one.")
            case "on": return forward(cmd, "Nook will remind you about what isn’t set up, for a few days.")
            case "off": return forward(cmd, "No more reminders about setting things up.")
            default: return fail("Usage: nook tips [now|on|off]")
            }
        case "update": return forward(cmd, "Checking for a newer Nook; it installs and restarts if there is one.")
        case "version", "--version":
            let nook = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            if cmd.json {
                let all = Dictionary(Updater.parts.map { ($0.name.lowercased(), $0.version) }, uniquingKeysWith: { a, _ in a }).merging(["nook": nook]) { $1 }
                print(String(decoding: (try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8), as: UTF8.self))
            } else { print(nook) }
            return 0
        case "tray":
            switch TrayCommand.cli(cmd) {
            case .output(let text): print(text); return 0
            case .forward(let text, let corrected): return forward(corrected ?? cmd, text)
            case .failure(let text): return fail(text)
            }
        default: break
        }
        guard let tool = Registry.makeTools().first(where: { $0.id == (cmd.tool == "tandem" ? "minicast" : cmd.tool) }) else {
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

    #if PORT
    private static func forward(_ cmd: NookCommand, _ message: String) -> Int32 {
        guard Windows.call("app.go", ["to": cmd.url.absoluteString]) as? Bool == true else {
            FileHandle.standardError.write(Data("Couldn't reach Nook.\n".utf8))
            return 1
        }
        if !message.isEmpty { print(Here.words(message)) }
        return 0
    }
    #else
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
    #endif

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 2
    }

    #if PORT
    private static let kept = "%LOCALAPPDATA%\\Nook\\<tool>.json"
    #else
    private static let kept = "~/Library/Application Support/Nook/<tool>.json"
    #endif
    static var usage: String {
        let tools = Registry.makeTools().flatMap(\.cliUsage).map { "  " + $0 }.joined(separator: "\n")
        return """
        nook — control Nook

        Usage:
        \(tools)
          nook tray [list] [--json]                 files in the tray, and whether it is shared
          nook tray add <file…>|remove <name>|clear put files in, or take them out
          nook tray share                           choose which of your devices have the same tray; share off stops it
          nook notch [show|toggle|close]            open the notch
          nook notch home|all|sky|settings|tray|media|task|note|<tool>   open it on a page
          nook say <anything>                       like typing in the notch: "25m tea", a link, a to-do
          nook live [list|show|hide|shape|side|timers|dial|morph|on|off]  what shows by the camera while the notch is closed
          nook weather [open|list|off|set <city>]   weather for the week (Open-Meteo, off until you set a city)
          nook settings [home|tools|camera|look|opening|shortcuts|clipsync|<tool>|general|energy|agents]
          nook tour                                 show the welcome tour again
          nook tips [now|on|off]                    reminders about what isn’t set up yet, in the first days
          nook update                               install the newest release from GitHub
          nook version [--json]                     Nook, and the Flick and ClipSync inside it
          nook quit
          nook help

        Add --json to any read for machine-readable output.
        State files: \(Self.kept)
        """
    }
}
