import Foundation

/// The link that joins a call, found in a calendar event. Invites can come from anyone, so only the
/// meeting services' own addresses count; any other link in an event stays just text.
public enum MeetingLink {
    /// Looks through each in turn: an event's own link, then its place, then its notes.
    public static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            #if canImport(Darwin)
            let range = NSRange(text.startIndex..., in: text)
            let links = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(in: text, range: range) ?? []
            if let url = links.compactMap(\.url).first(where: joins) { return url }
            #else
            if let url = text.matches(of: /https:\/\/[^\s<>"]+/).compactMap({ URL(string: String($0.output)) }).first(where: joins) { return url }
            #endif
        }
        return nil
    }

    static func joins(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, let host = url.host?.lowercased() else { return false }
        func at(_ name: String) -> Bool { host == name || host.hasSuffix("." + name) }
        let path = url.path.lowercased()
        return switch true {
        case at("zoom.us"), at("zoomgov.com"): ["/j/", "/my/", "/w/", "/s/"].contains { path.hasPrefix($0) }
        case host == "meet.google.com": path.count > 4
        case host == "teams.microsoft.com", host == "teams.live.com": path.hasPrefix("/l/meetup-join") || path.hasPrefix("/meet/")
        case host == "facetime.apple.com": path.hasPrefix("/join")
        case at("webex.com"): path.contains("/meet") || path.contains("/j.php") || path.contains("/m/")
        default: false
        }
    }
}
