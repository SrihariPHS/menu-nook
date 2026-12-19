import Foundation

/// Helpers that run only while they are wanted: when they should stop, and who else is using them.
public enum OnDemand {
    /// How long something may sit unused, in minutes. 0 is until you turn it off.
    public static let choices: [(minutes: Int, label: String)] = [(5, "5 minutes"), (15, "15 minutes"), (60, "1 hour"), (240, "4 hours"), (0, "Never")]

    /// When it stops, or nil while it is in use or meant to stay on.
    public static func ends(after minutes: Int, inUse: Bool, from now: Date) -> Date? {
        inUse || minutes <= 0 ? nil : now.addingTimeInterval(Double(minutes) * 60)
    }

    /// "20m", "2h", "90", "never" or "keep" as minutes.
    public static func minutes(_ text: String) -> Int? {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        if ["never", "off", "keep", "0"].contains(t) { return 0 }
        let digits = t.prefix { $0.isNumber }, unit = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        guard let n = Int(digits), n > 0 else { return nil }
        let total = ["", "m", "min", "mins", "minute", "minutes"].contains(unit) ? n : ["h", "hr", "hrs", "hour", "hours"].contains(unit) ? n.multipliedReportingOverflow(by: 60).partialValue : 0
        return (1...1440).contains(total) ? total : nil
    }

    /// Whether another device is connected to `port` here, from `lsof -Fn` lines like "nHOST:PORT->HOST:PORT".
    public static func othersConnected(_ lsof: String, port: Int) -> Bool {
        lsof.split(separator: "\n").contains { line in
            guard line.first == "n", let arrow = line.range(of: "->") else { return false }
            let here = line[line.index(after: line.startIndex)..<arrow.lowerBound], there = line[arrow.upperBound...]
            return here.hasSuffix(":\(port)") && !["127.", "[::1]", "localhost"].contains { there.hasPrefix($0) }
        }
    }

    /// Whether macOS starts a login job by itself, from `launchctl print-disabled`.
    public static func startsAtLogin(_ label: String, disabled list: String) -> Bool {
        !list.split(separator: "\n").contains { $0.contains("\"\(label)\"") && ($0.hasSuffix("disabled") || $0.hasSuffix("true")) }
    }
}

/// The size of a window that shows a screen of another shape.
public enum ScreenFit {
    /// Keeps `shape`, stays inside `room`, and keeps the long side close to what it was.
    public static func size(_ shape: CGSize, inside room: CGSize, near now: CGSize) -> CGSize {
        guard shape.width > 0, shape.height > 0 else { return now }
        let k = min(max(now.width, now.height) / max(shape.width, shape.height), room.width / shape.width, room.height / shape.height)
        return CGSize(width: (shape.width * k).rounded(), height: (shape.height * k).rounded())
    }
}
