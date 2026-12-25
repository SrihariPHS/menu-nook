import Foundation

/// What Flick says it is doing. Flick is a separate app that controls the Mac by talking or typing. It sends this
/// whenever something changes, as one line of JSON, and anything missing keeps its plain default.
public struct FlickState: Equatable, Sendable {
    public struct Model: Equatable, Sendable, Identifiable {
        public let id: String, name: String
        public init(id: String, name: String) { (self.id, self.name) = (id, name) }
    }
    /// One Flick in the row: several can work at once, and one of them is open.
    public struct One: Equatable, Sendable, Identifiable {
        public let id: String, title: String, sign: String
        /// Which of its five colours, so you can tell them apart.
        public let hue: Int
        public let open: Bool, working: Bool, call: Bool, unread: Bool, stopped: Bool
        /// It is waiting for you to allow something, or something went wrong.
        public let asks: Bool, attention: Bool
        /// Nothing to show for itself yet.
        public let quiet: Bool

        public init?(_ d: [String: Any]) {
            guard let id = d["id"] as? String, !id.isEmpty else { return nil }
            func on(_ key: String) -> Bool { d[key] as? Bool ?? false }
            (self.id, title, sign, hue) = (id, d["title"] as? String ?? "Flick", d["sign"] as? String ?? "checkmark.circle.fill", min(4, max(0, d["hue"] as? Int ?? 0)))
            (open, working, call, unread, stopped, asks, attention, quiet) = (on("open"), on("working"), on("call"), on("unread"), on("stopped"), on("alert"), on("attention"), on("quiet"))
        }
    }
    /// A request you made before.
    public struct Past: Equatable, Sendable, Identifiable { public let id: String, title: String }

    /// In Flick's words: “Ready”, “Opening Mail”.
    public var phase = "", mark = "sparkle", engine = "", model = "", focus = "", room = "normal"
    public var question = "", answer = "", reply = "", caption = "", hint = "", attachment = "", outcome = ""
    public var busy = false, quick = false, call = false, paused = false, failed = false, muted = false, hearing = false, listening = false
    public var ready = false, pending = false, canSubmit = false, unread = false, pinned = false, claude = false, fast = false
    public var preparing = false
    public var onlyNamed = false, videoMode = false, voiceUnmute = true, tuck = true, isPrivate = false
    public var queue = 0, effort = 1
    public var started: Date?, callStarted: Date?
    /// A permission Flick is waiting for, and which one it is. An answer has to name it, so it can't land on a later one.
    public var access = "", accessKey = ""
    /// What it would touch, such as the files it would move, under the question.
    public var accessLines: [String] = []
    /// What Flick has in its box, and the number Nook gave the words it last had from here.
    public var draft = "", draftNumber = 0
    public var models: [Model] = []
    /// What its pill says, in its own words. A Flick from before it sent these leaves them to be worked out here.
    public var title = "Ready", note = "", sign = "checkmark.circle.fill", words = ""
    public var attention = false, lasting = false, behind = false, behindNext = false, veiled = false, full = false, showsSteps = false
    public var image = "", pinnedText = "", learned = "", watching = "", steps: [String] = []
    /// It is only listening until you say go, and this is what it has so far.
    public var collecting = false, held = ""
    /// Every Flick, in order. Empty for one that can't have several.
    public var row: [One] = [], past: [Past] = []
    /// What this Flick can't do that others can, so it isn't offered. Windows has a few.
    public var lacks: Set<String> = []
    public init() {}

    public init(_ d: [String: Any]) {
        func text(_ key: String, _ was: String = "") -> String { d[key] as? String ?? was }
        func on(_ key: String, _ was: Bool = false) -> Bool { d[key] as? Bool ?? was }
        func date(_ key: String) -> Date? { (d[key] as? Double).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } }
        (phase, mark, engine, model, focus, room) = (text("phase"), text("mark", "sparkle"), text("engine"), text("model"), text("focus"), text("room", "normal"))
        (question, answer, reply, caption, hint) = (text("question"), text("answer"), text("reply"), text("caption"), text("hint"))
        (attachment, outcome, access, accessKey, draft) = (text("attachment"), text("outcome"), text("access"), text("accessKey"), text("draft"))
        (busy, quick, call, paused, failed) = (on("busy"), on("quick"), on("call"), on("paused"), on("failed"))
        (muted, hearing, listening, ready, pending) = (on("muted"), on("hearing"), on("listening"), on("ready"), on("pending"))
        preparing = on("preparing")
        (canSubmit, unread, pinned, claude, fast) = (on("canSubmit"), on("unread"), on("pinned"), on("claude"), on("fast"))
        (onlyNamed, videoMode, voiceUnmute, tuck, isPrivate) = (on("onlyNamed"), on("videoMode"), on("voiceUnmute", true), on("tuck", true), on("private"))
        (queue, effort, draftNumber) = (d["queue"] as? Int ?? 0, d["effort"] as? Int ?? 1, d["draftNumber"] as? Int ?? 0)
        (started, callStarted) = (date("started"), date("callStarted"))
        models = (d["models"] as? [[String: Any]] ?? []).compactMap { m in
            guard let id = m["id"] as? String, let name = m["name"] as? String else { return nil }
            return Model(id: id, name: name)
        }
        if accessKey.isEmpty { access = "" }
        accessLines = access.isEmpty ? [] : d["accessLines"] as? [String] ?? []
        guard let said = d["title"] as? String else {
            title = !access.isEmpty ? "Needs approval" : paused ? "Paused" : working ? "Working…" : call ? (muted ? "Muted" : "Listening") : failed ? "Needs attention" : answer.isEmpty ? "Ready" : "Done"
            note = !caption.isEmpty ? caption : working ? "" : question
            (sign, words) = (!access.isEmpty ? "hand.raised.fill" : paused ? "pause.fill" : failed ? "exclamationmark.circle.fill" : sign, call ? reply : working ? "" : answer)
            attention = failed
            return
        }
        (title, note, sign, words) = (said, text("note"), text("sign", sign), text("words"))
        (attention, lasting, behind, behindNext, veiled) = (on("attention"), on("lasting"), on("behind"), on("behindNext"), on("veiled"))
        (full, showsSteps, collecting, held) = (on("full"), on("showSteps"), on("collecting"), text("held"))
        (image, pinnedText, learned, watching, steps) = (text("image"), text("pinnedText"), text("learned"), text("watching"), d["steps"] as? [String] ?? [])
        lacks = Set(d["lacks"] as? [String] ?? [])
        row = (d["row"] as? [[String: Any]] ?? []).compactMap(One.init)
        past = (d["past"] as? [[String: Any]] ?? []).compactMap { p in
            guard let id = p["id"] as? String, let title = p["title"] as? String else { return nil }
            return Past(id: id, title: title)
        }
    }

    /// It knows about the row, and takes words while it is busy.
    public var knowsRow: Bool { !row.isEmpty }
    public var several: Bool { row.count > 1 }
    /// The ones beside the open one, on each side of it.
    public var before: [One] { Array(row.prefix { !$0.open }) }
    public var after: [One] { row.contains { $0.open } ? Array(row.drop { !$0.open }.dropFirst()) : [] }
    public var hue: Int { row.first { $0.open }?.hue ?? 0 }

    /// Doing something for you now.
    public var working: Bool { busy || quick }
    /// Worth showing by the camera.
    public var active: Bool { underway || unread || row.contains { $0.working || $0.call || $0.asks || $0.unread } }
    /// The open one is at something, so typing is a row under what it is doing.
    public var underway: Bool { working || call || paused || !access.isEmpty }
    /// It takes what you send now. While it works, it holds your words until it can use them.
    public var takes: Bool { knowsRow ? !pending && (ready || working) : canSubmit }

    /// What the box should hold once Flick has spoken, or nil to leave it. Words typed since aren't touched.
    public func box(holding text: String, number: Int) -> String? { draftNumber == number && draft != text ? draft : nil }
}

/// Whole lines out of bytes that arrive in pieces.
public struct LineReader: Sendable {
    private var waiting = Data()
    private let limit: Int
    public init(limit: Int = 1_000_000) { self.limit = limit }
    /// nil once a line is longer than anything real.
    public mutating func add(_ bytes: Data) -> [Data]? {
        var lines: [Data] = []
        // Each byte is looked at once, when it comes. A picture is one long line in hundreds of pieces.
        bytes.withUnsafeBytes { all in
            var rest = all[...]
            while let end = rest.firstIndex(of: 10) {
                waiting.append(contentsOf: rest[..<end])
                if !waiting.isEmpty { lines.append(waiting); waiting = Data() }
                rest = rest[(end + 1)...]
            }
            waiting.append(contentsOf: rest)
        }
        return waiting.count > limit ? nil : lines
    }
}

/// A copied picture as ClipSync takes it: one line of JSON, put together by hand because base64 needs no escaping.
public func pictureLine(_ png: Data) -> Data {
    var line = Data(#"{"do":"clip","png":""#.utf8)
    line.append(png.base64EncodedData())
    line.append(Data("\"}\n".utf8))
    return line
}

/// Whether Flick's own window was pushed into the notch, so Nook should take it in: it moved, and was let go with the
/// pointer up in the menu bar (or the window's top above it) close to the camera. Cocoa coordinates throughout.
public enum FlickDocking {
    /// How far either side of the camera still counts.
    public static let reach: CGFloat = 220

    public static func pushedIn(before: CGRect, after: CGRect, pointer: CGPoint, visible: CGRect, camera: CGRect) -> Bool {
        let moved = abs(after.minX - before.minX) + abs(after.minY - before.minY) > 6
        let up = pointer.y > visible.maxY || after.maxY > visible.maxY + 4
        let near = abs(pointer.x - camera.midX) < camera.width / 2 + reach && after.maxX > camera.minX && after.minX < camera.maxX
        return moved && up && near && after.width >= 200
    }

    /// Dragged down this far, the pill goes back to being Flick's own.
    public static func pulledOut(_ drop: CGFloat) -> Bool { drop > 70 }
}
