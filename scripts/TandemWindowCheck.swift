import AppKit
import WebKit
// Goes into the window program for checks only (scripts/notch-check.sh): looks inside a page, says which window it is, closes it
// as a person would, and keeps every window out of sight unless pictures are wanted.

extension Nook {
    func checked(_ d: [String: Any]) {
        let n = d["n"] as? Int ?? 0, screen = TandemScreen.screen(d["id"] as? String ?? "")
        func answer(_ v: String) { say(["event": "ran", "n": n, "value": v]) }
        switch d["do"] as? String {
        case "run": if let page = screen?.page { page.evaluateJavaScript("String(\(d["code"] as? String ?? ""))") { v, _ in answer(v as? String ?? "") } } else { answer("") }
        case "number": answer("\(screen?.window.windowNumber ?? 0)")
        case "close": screen?.window.performClose(nil); answer("")
        default: break
        }
    }
}
func hush() {
    guard ProcessInfo.processInfo.environment["OUT"] == nil else { return }
    Task { while true { for w in NSApp.windows where w.alphaValue > 0.02 { w.alphaValue = 0.01; w.ignoresMouseEvents = true }; try? await Task.sleep(for: .milliseconds(16)) } }
}
