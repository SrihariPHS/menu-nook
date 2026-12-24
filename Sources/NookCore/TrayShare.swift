import Foundation

/// One file on the shelf ClipSync shares: the same list on every device you paired.
public struct ShelfFile: Equatable, Sendable, Identifiable {
    public let id: String, name: String, from: String
    public let size: Int64, got: Int64
    /// Put there by this computer. `here`: all of it has arrived.
    public let mine: Bool, here: Bool
    /// Where this computer keeps its copy, and the file it was copied from if that was here.
    public let path: String, source: String, problem: String

    public init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, !id.isEmpty, let name = d["name"] as? String else { return nil }
        func number(_ key: String) -> Int64 { (d[key] as? NSNumber)?.int64Value ?? 0 }
        (self.id, self.name, from) = (id, name, d["from"] as? String ?? "")
        (size, got) = (number("size"), number("got"))
        (mine, here) = (d["mine"] as? Bool ?? false, d["here"] as? Bool ?? false)
        (path, source, problem) = (d["path"] as? String ?? "", d["source"] as? String ?? "", d["problem"] as? String ?? "")
    }
    /// How much of it has arrived, 0 to 1.
    public var part: Double { here ? 1 : size > 0 ? min(1, Double(got) / Double(size)) : 0 }
}

/// Keeps the tray and the shared shelf the same. The tray holds where files are; the shelf holds copies that travel.
/// It works out what to do from what it knows, so it can be asked at any time, any number of times, after a restart
/// or a day away, and the answer comes out right.
public struct TrayShare: Equatable, Sendable, Codable {
    private enum CodingKeys: CodingKey { case me, links, leaving }

    /// Which computer this was when it was last asked. Set up again, or joined to others, it starts afresh.
    private var me = ""
    /// Each tray file that is on the shelf, by path, and its name there.
    private var links: [String: String] = [:]
    /// Taken out of the tray, and not yet known to be off the shelf.
    private var leaving: Set<String> = []
    /// What can't be shared and why, until Nook opens again.
    public private(set) var refused: [String: String] = [:]
    /// Given to ClipSync and not on the list yet.
    private var asked: Set<String> = []
    /// Taken off here, so it can be brought back.
    private var taken: [String: String] = [:]

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (me, links, leaving) = (try c.decode(String.self, forKey: .me), try c.decode([String: String].self, forKey: .links), try c.decode(Set<String>.self, forKey: .leaving))
    }
    public static func == (a: Self, b: Self) -> Bool { a.me == b.me && a.links == b.links && a.leaving == b.leaving && a.refused == b.refused }

    public struct Steps: Equatable, Sendable {
        /// For the tray.
        public var show: [URL] = [], drop: [URL] = []
        /// For the shelf: paths to put on it, and ids to take off or bring back.
        public var put: [String] = [], takeOff: [String] = [], bringBack: [String] = []
        public var isEmpty: Bool { self == Steps() }
    }

    /// `files` is the tray, `shelf` the whole shared list, `folder` where ClipSync keeps its copies.
    public mutating func sync(files: [URL], shelf: [ShelfFile], me now: String, folder: String) -> Steps {
        if me != now { (me, links, leaving, asked, taken) = (now, [:], [], [], [:]) }
        var steps = Steps()
        let byID = Dictionary(shelf.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        leaving.formIntersection(byID.keys)
        steps.takeOff = leaving.sorted()

        var paths = files.map { $0.standardizedFileURL.path }
        // Gone from the tray here.
        let inTray = Set(paths)
        for (path, id) in links where !inTray.contains(path) {
            links[path] = nil
            taken[path] = id
            if byID[id] != nil, leaving.insert(id).inserted { steps.takeOff.append(id) }
        }
        // Gone from the shelf, so taken off on another device.
        for path in paths {
            guard let id = links[path], byID[id] == nil else { continue }
            links[path] = nil
            steps.drop.append(URL(fileURLWithPath: path))
        }
        paths.removeAll { p in steps.drop.contains { $0.path == p } }

        // On the shelf and not yet in the tray.
        var linked = Set(links.values)
        for item in shelf where !linked.contains(item.id) && !leaving.contains(item.id) {
            if !item.source.isEmpty, paths.contains(item.source), links[item.source] == nil {
                links[item.source] = item.id
            } else if item.here, !item.path.isEmpty {
                let url = URL(fileURLWithPath: item.path).standardizedFileURL
                links[url.path] = item.id
                if !paths.contains(url.path) { steps.show.append(url); paths.append(url.path) }
            } else { continue }
            linked.insert(item.id)
        }

        // In the tray and not on the shelf.
        for path in paths where links[path] == nil && refused[path] == nil {
            if Self.inside(path, folder) {
                // ClipSync's own copy, which goes when it is taken off. Undo asks for it back; otherwise there is nothing there.
                if let id = taken.removeValue(forKey: path) { steps.bringBack.append(id) }
                steps.drop.append(URL(fileURLWithPath: path))
            } else if asked.insert(path).inserted { steps.put.append(path) }
        }
        asked.formIntersection(paths.filter { links[$0] == nil })
        return steps
    }

    /// ClipSync said why a file can't go on the shelf. It stays in the tray here.
    public mutating func refuse(_ path: String, _ why: String) { asked.remove(path); refused[path] = why }
    /// Turned off or on again: what couldn't be shared may be tried again, and nothing is waiting for an answer.
    public mutating func rest() { (asked, refused) = ([], [:]) }

    public func item(for file: URL) -> String? { links[file.standardizedFileURL.path] }
    public static func inside(_ path: String, _ folder: String) -> Bool { !folder.isEmpty && path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }
}
