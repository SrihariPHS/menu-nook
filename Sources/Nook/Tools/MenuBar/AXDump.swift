import AppKit
import ApplicationServices

/// `nook://debug/ax?arg=<file>`: the accessibility tree of every menu bar extra, for diagnosing
/// what macOS reports for shown, tucked and overflowed icons.
enum AXDump {
    static func write(to path: String) {
        var out: [String] = ["trusted=\(AXIsProcessTrusted())"]
        func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
        func line(_ e: AXUIElement, _ depth: Int) {
            var names: CFArray?
            AXUIElementCopyAttributeNames(e, &names)
            let all = (names as? [String]) ?? []
            var p = CGPoint.zero, s = CGSize.zero
            if let v = attr(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
            if let v = attr(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
            var acts: CFArray?
            AXUIElementCopyActionNames(e, &acts)
            let info = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXIdentifier", "AXHelp", "AXValue", "AXEnabled", "AXSelected"].compactMap { k in
                attr(e, k).map { "\(k.dropFirst(2))=\($0)" }
            }.joined(separator: " ")
            out.append(String(repeating: "  ", count: depth) + "\(info) pos=\(p) size=\(s) actions=\((acts as? [String]) ?? []) attrs=\(all.count)")
            if depth < 5, let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] { kids.forEach { line($0, depth + 1) } }
        }
        for app in NSWorkspace.shared.runningApplications {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.5)
            guard let bar = attr(el, kAXExtrasMenuBarAttribute) else { continue }
            out.append("== \(app.localizedName ?? "?") \(app.bundleIdentifier ?? "-") \(app.bundleURL?.path ?? "")")
            line(bar as! AXUIElement, 0)
        }
        if let agent = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.MenuBarAgent" }) {
            let el = AXUIElementCreateApplication(agent.processIdentifier)
            out.append("== MenuBarAgent windows")
            (attr(el, kAXWindowsAttribute) as? [AXUIElement])?.forEach { line($0, 0) }
            out.append("== MenuBarAgent children")
            (attr(el, kAXChildrenAttribute) as? [AXUIElement])?.forEach { line($0, 0) }
        }
        try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
