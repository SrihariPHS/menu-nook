/// The same words, for the computer Nook is on. The Mac's source says “this Mac” and “⌘Z”; Windows shows “this PC” and
/// “Ctrl+Z”. Only lines Nook itself wrote (`HereData`) are changed, never anything of yours that happens to say the same.
nonisolated public enum Here {
    #if canImport(Darwin)
    static let on = ProcessInfo.processInfo.environment["NOOK_HERE"] != nil
    #else
    static let on = true
    #endif

    static func say(_ s: String) -> String {
        guard on, s.utf8.count < 900, !s.isEmpty else { return s }
        if HereData.whole.contains(s) || HereData.whole.contains(s.prefix(1).lowercased() + s.dropFirst()) { return words(s) }
        guard named(s) else { return s }
        for p in HereData.pieces { if let r = fit(s, p) { return r } }
        // Two of Nook's lines put together: each is looked for by itself.
        guard let cut = s.range(of: ". ") else { return s }
        let a = String(s[..<cut.lowerBound]) + ".", b = String(s[cut.upperBound...])
        return (HereData.whole.contains(a) || HereData.whole.contains(a + " ") ? words(a) : a) + " " + (HereData.whole.contains(" " + b) ? words(b) : say(b))
    }
    private static func named(_ s: String) -> Bool { ["Mac", "macOS", "System Settings", "Finder", "enu bar", "AirDrop", "Quick Look", "the camera", "Option", "⌘", "⌥", "⌃", "⇧"].contains { s.contains($0) } }
    /// Whether a line is this one with something put in, and then that line with only its own words changed.
    private static func fit(_ s: String, _ p: [String]) -> String? {
        guard s.hasPrefix(p[0]), s.hasSuffix(p[p.count - 1]), s.count >= p.reduce(0, { $0 + $1.count }) else { return nil }
        var out = words(p[0]), rest = s.dropFirst(p[0].count)
        for x in p.dropFirst().dropLast() where !x.isEmpty {
            guard let r = rest.range(of: x) else { return nil }
            out += rest[..<r.lowerBound] + words(x); rest = rest[r.upperBound...]
        }
        let last = p[p.count - 1]
        guard rest.count >= last.count else { return nil }
        return out + rest.dropLast(last.count) + words(last)
    }

    private static let swaps: [(String, String)] = [
        (" Holding keys back needs Accessibility access.", ""), ("Maccy", "Win+V"),
        ("The first time, macOS asks. Message text", "Message text"), ("For Gmail, add the account in Apple Mail.", "The new Outlook doesn’t let other apps read it."), ("in Mail. macOS will ask you to allow it once.", "in classic Outlook."),
        ("Apple Mail", "classic Outlook"), ("in Mail", "in Outlook"), ("from Mail", "from Outlook"), ("read Mail", "read Outlook"), ("Mail isn’t", "Outlook isn’t"), ("Open Mail", "Open Outlook"),
        ("Include ⌘, ⌥ or ⌃", "Include Ctrl, Alt or the Windows key"), ("Option-←/→", "Alt+←/→"), ("then AirDrop", "then share"), ("or AirDrop them", "or share them"), ("AirDrop can’t send", "Windows can’t share"),
        ("in the Mac menu bar", "by the clock"), ("your Mac’s notch", "the top of your screen"), ("Two Macs", "Two PCs"), ("your other Mac", "your other computer"), ("macOS process: only macOS", "Windows process: only Windows"),
        ("System Settings → Privacy & Security → Files & Folders", "Windows Settings → Privacy & security → File system"), ("System Settings, Login Items", "Windows Settings, Startup"), ("System Settings", "Windows Settings"),
        ("macOS", "Windows"),
        // A PC has no camera in the middle of its screen's edge. Only lines about where Nook is are listed, never the Mirror's.
        (" The camera stays fixed.", ""), ("the camera", "the island"),
        ("Mac drawing", "PC drawing"), ("Mac", "PC"), ("Space in Finder", "Space in File Explorer"), ("Finder", "File Explorer"), ("Quick Look", "Preview"), ("AirDrop", "Share"), ("Trash", "Recycle Bin"), ("Dock icons", "taskbar icons"),
        ("Menu bar icons", "Taskbar icons"), ("menu bar icon", "taskbar icon"), ("Menu bar", "Taskbar"), ("menu bar", "taskbar"),
        ("Option-", "Alt-"), ("Hold Option", "Hold Alt"), ("hold Option", "hold Alt"), ("or Command to", "or Ctrl to"),
    ]
    /// Whatever this says, in Windows' words.
    public static func words(_ s: String) -> String {
        guard on else { return s }
        var s = s
        for (a, b) in swaps where s.contains(a) { s = s.replacingOccurrences(of: a, with: b) }
        // The key, never the verb: “Return library books” stays.
        if s.contains("Return"), !s.contains("Return library") { s = s.replacingOccurrences(of: "Return", with: "Enter") }
        return keys(s)
    }
    /// ⌥⌘G becomes Ctrl+Alt+G, and ⌥ by itself Alt.
    public static func keys(_ s: String) -> String {
        guard on, s.contains(where: { "⌃⌥⇧⌘".contains($0) }) else { return s }
        var out = "", held: Set<Character> = []
        func names() -> String { [("⌘", "Ctrl"), ("⌥", "Alt"), ("⇧", "Shift"), ("⌃", "Win")].filter { held.contains(Character($0.0)) }.map(\.1).joined(separator: "+") }
        for c in s {
            if "⌃⌥⇧⌘".contains(c) { held.insert(c); continue }
            if !held.isEmpty {
                out += names() + (" )-.\n".contains(c) ? "" : "+")
                held = []
            }
            out.append(c)
        }
        return out + (held.isEmpty ? "" : names())
    }
}
