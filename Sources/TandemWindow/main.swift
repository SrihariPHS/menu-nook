import AppKit
import NookCore

// Tandem's windows, in a program that lives only while one is open. The web view, its helpers and all they hold go with it, so
// Nook is as small after using Tandem as before. Nook starts it, tells it what to show on its input, and hears back a line at a
// time. When that input closes it ends, so nothing outlives Nook either.
//   in   {"do":"show","id":"","name":"Tandem","phone":false}   an empty id is this Mac and the list
//        {"do":"ready","home":"http://…","key":"…"}, {"do":"trouble","text":"…"}
//   out  {"event":"need"}, {"event":"windows","ids":[…],"shown":2}, {"event":"learned"|"forgot","id":"…"}

final class Nook: TandemScreens {
    private var shown = 0
    private var lines = LineReader()

    func say(_ d: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: d) else { return }
        try? FileHandle.standardOutput.write(contentsOf: data + Data("\n".utf8))
    }
    func need() { say(["event": "need"]) }
    /// With how many it was asked for, so Nook can tell "all closed" from "not opened yet".
    func changed() { say(["event": "windows", "ids": TandemScreen.open, "shown": shown]) }
    func learned(_ id: String) { say(["event": "learned", "id": id]) }
    func forgot(_ id: String) { say(["event": "forgot", "id": id]) }

    func hear(_ data: Data) {
        guard !data.isEmpty else { return leave() }
        for line in lines.add(data) ?? [] {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            switch d["do"] as? String {
            case "show": shown += 1; TandemScreen.show(d["id"] as? String ?? "", name: d["name"] as? String ?? "Tandem", phone: d["phone"] as? Bool ?? false); changed()
            case "ready": TandemScreen.ready(d["home"] as? String ?? "", key: d["key"] as? String ?? "")
            case "trouble": TandemScreen.trouble(d["text"] as? String ?? "")
            default: break
            }
        }
    }
    private func leave() {
        FileHandle.standardInput.readabilityHandler = nil
        TandemScreen.closeAll()
        exit(0)
    }
}

let nook = Nook()
TandemScreen.nook = nook
signal(SIGPIPE, SIG_IGN)
FileHandle.standardInput.readabilityHandler = { handle in
    let data = handle.availableData
    if data.isEmpty { handle.readabilityHandler = nil }
    DispatchQueue.main.async { nook.hear(data) }
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
