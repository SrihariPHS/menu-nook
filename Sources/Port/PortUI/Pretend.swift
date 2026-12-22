#if os(Linux)
import Foundation

/// Stands in for `nookhost.dll` where there is no Windows, so everything above it can be run and tested: one screen, windows that
/// are never seen, and frames that are asked for and thrown away. Only `scripts/windows/pretend.sh` uses it.
nonisolated enum Pretend {
    nonisolated(unsafe) static var heard: HostDLL.Heard?, paint: HostDLL.Paint?, dirty: Set<Int32> = [], frames = 0, bytes = 0, clip = "", clips = 0, pictures: [Int64: (Int32, Int32)] = [:]
    nonisolated(unsafe) static var asked: [String: Int] = [:]
    static let loud = ProcessInfo.processInfo.environment["NOOK_LOG"] == "2"

    static func answer(_ name: String, _ v: [String: Any]) -> Any? {
        asked[name, default: 0] += 1
        if loud { print("host", name, v) }
        switch name {
        case "screens": return [["id": 1, "px": [0, 0, 1920, 1080], "work": [0, 0, 1920, 1040], "scale": 1.25, "name": "Pretend", "hertz": 60, "builtin": true]]
        case "window.dirty", "window.show": if let i = v["id"] as? Int { dirty.insert(Int32(i)) }; return nil
        case "window.close": if let i = v["id"] as? Int { dirty.remove(Int32(i)) }; return nil
        case "clip.set": clips += 1; if let t = v["text"] as? String { clip = t }; return ["ok": true]
        case "clip.count": return clips
        case "clip.text": return clip
        case "clip.types": return ["text"]
        case "app.shoot": return ["ok": true]
        case "app.front": return ["id": 77, "path": "/apps/Browser.exe", "name": "Browser"]
        case "app.running": return [["id": 77, "path": "/apps/Browser.exe", "name": "Browser"]]
        case "app.quit": report(); return nil
        case "picture.size": return pictures[Int64(v["picture"] as? Int ?? 0)].map { ["w": Int($0.0), "h": Int($0.1)] }
        default: return nil
        }
    }
    static func report() { print("frames", frames, "bytes", bytes); if loud { for (k, n) in asked.sorted(by: { $0.value > $1.value }) { print(" ", n, k) } } }
    /// Sends what the host would, as if somebody had done it.
    static func send(_ name: String, _ v: [String: Any]) {
        let n = Array(name.utf8), j = [UInt8]((try? JSONSerialization.data(withJSONObject: v)) ?? Data())
        _ = heard?(n, n.count, j, j.count)
    }
    /// Acts out a line of steps: `link=nook://notch`, `key=27`, `type=25m tea`, `wait=1`, and `say` for how things stand.
    @MainActor static func act(_ play: String) async {
        try? await Task.sleep(for: .seconds(2))
        for step in play.split(separator: ";") {
            let p = step.split(separator: "=", maxSplits: 1).map(String.init), a = p.count > 1 ? p[1] : ""
            func key(_ vk: Int, _ text: String) { for down in [true, false] { send("key", ["id": NSApp.keyWindow?.windowNumber ?? 0, "down": down, "vk": vk, "mods": 0, "text": text, "plain": text]) } }
            switch p[0] {
            case "link": send("link", ["url": a])
            case "key": key(Int(a) ?? 0, "")
            case "type": for c in a { key(Int(c.uppercased().utf8.first ?? 0), String(c)); try? await Task.sleep(for: .milliseconds(40)) }
            case "write": for c in a { send("commit", ["id": NSApp.keyWindow?.windowNumber ?? 0, "text": String(c)]); try? await Task.sleep(for: .milliseconds(40)) }
            case "click", "right":
                // Points across and down from the middle of the top of the screen, or of the window in front.
                let q = a.split(separator: ",").compactMap { Double($0) }, w = NSApp.keyWindow
                let x = ((w?.frame.width ?? 0) / 2 + q[0]) * 1.25, y = q[1] * 1.25
                for kind in p[0] == "click" ? ["move", "down", "up"] : ["move", "right", "rightUp"] {
                    send("mouse", ["id": w?.windowNumber ?? 0, "kind": kind, "x": x, "y": y, "sx": x, "sy": y, "buttons": kind == "down" ? 1 : 0, "mods": 0, "clicks": 1])
                    try? await Task.sleep(for: .milliseconds(60))
                }
            case "wait": try? await Task.sleep(for: .seconds(Double(a) ?? 1))
            case "quit": send("quit", [:])
            default: print("now", NSWindow.all.filter(\.isVisible).map { "\($0.title) \($0.frame) key:\($0.isKeyWindow) typing:\(($0.firstResponder as? FieldEditor) != nil)" })
            }
        }
    }
    static func draw() {
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1e9, l = dirty
        dirty = []
        for i in l { paint?(i, now) }
    }
    static func host(_ h: inout HostDLL) {
        h.start = { a, b, _ in Pretend.heard = a; Pretend.paint = b; return 1 }
        h.call = { name, n, json, m, size in
            let name = String(decoding: UnsafeBufferPointer(start: name, count: n), as: UTF8.self)
            let v = m > 0 ? (try? JSONSerialization.jsonObject(with: Data(bytes: json!, count: m))) as? [String: Any] ?? [:] : [:]
            guard let r = Pretend.answer(name, v), let d = try? JSONSerialization.data(withJSONObject: r, options: .fragmentsAllowed) else { return nil }
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: p, count: d.count); size?.pointee = d.count
            return p
        }
        h.free = { p, _ in p?.deallocate() }
        h.frame = { id, p, n, more in
            Pretend.frames += 1; Pretend.bytes += n
            if more != 0 { Pretend.dirty.insert(id) }
        }
        h.picture = { _, _, w, t, ow, oh in
            let id = Int64(Pretend.pictures.count + 1), w = w > 0 ? w : 64, t = t > 0 ? t : 64
            Pretend.pictures[id] = (w, t); ow?.pointee = w; oh?.pointee = t
            return id
        }
        h.drop = { _ in }
        h.run = {
            if let play = ProcessInfo.processInfo.environment["NOOK_PLAY"] { Task { @MainActor in await Pretend.act(play) } }
            Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in Pretend.draw() }
            RunLoop.main.run()
        }
    }
}
#endif
