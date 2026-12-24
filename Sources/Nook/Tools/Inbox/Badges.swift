import AppKit
import NookCore

/// Unread counts, from what apps already show on their Dock icons. No site is kept open for it, nothing
/// is polled and macOS asks for no permission: the numbers are read when you open the notch or Inbox
/// and, if you want a dot by the camera, when you switch apps. An app that isn't running has none.
@Observable
final class Badges {
    static let shared = Badges()
    /// By bundle id.
    private(set) var apps: [String: Int] = [:]
    /// What a site's title said while its window was open, and when.
    private(set) var sites: [FeedSite: (count: Int, at: Date)] = [:]

    /// Apps people write to each other in, in the order Inbox shows them.
    static let chat = ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.microsoft.teams2", "com.tinyspeck.slackmacgap",
                       "com.hnc.Discord", "org.whispersystems.signal-desktop", "com.facebook.archon", "jp.naver.line.mac", "com.tencent.xinWeChat", "com.apple.FaceTime", "com.apple.mobilephone"]
    static let mail = ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.SparkDesktop", "com.superhuman.electron"]

    var chats: Int { Self.chat.reduce(0) { $0 + (apps[$1] ?? 0) } }

    @ObservationIgnored private let read = Reader()

    func look() {
        guard let read else { return }
        var new: [String: Int] = [:]
        for (bundle, label) in read.labels() where Self.chat.contains(bundle) || Self.mail.contains(bundle) { new[bundle] = Unread.badge(label) }
        if new != apps { apps = new }
    }

    func heard(_ site: FeedSite?, title: String) {
        guard let site, site != .youtube || title.hasPrefix("(") else { return }
        if let n = Unread.title(title) { if sites[site]?.count != n { sites[site] = (n, .now) } } else if sites[site] != nil { sites[site] = nil }
    }

    #if PORT
    /// On Windows, apps put the count in their windows' titles, and those are read instead.
    private struct Reader { init?() {}; func labels() -> [(String, String)] { Windows.list("app.unread").compactMap { v in v.text("id").flatMap { id in v.text("label").map { (id, $0) } } } } }
    #else
    /// LaunchServices keeps each running app's Dock label. These calls aren't in the public headers,
    /// so they are looked up by name; if a macOS ever drops them, Nook just shows no counts.
    private struct Reader {
        private typealias List = @convention(c) (Int32) -> Unmanaged<CFArray>?
        private typealias Item = @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
        private let list: List, item: Item

        init?() {
            guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY),
                  let list = dlsym(handle, "_LSCopyRunningApplicationArray"), let item = dlsym(handle, "_LSCopyApplicationInformationItem") else { return nil }
            (self.list, self.item) = (unsafeBitCast(list, to: List.self), unsafeBitCast(item, to: Item.self))
        }
        func labels() -> [(String, String)] {
            let session: Int32 = -2 // the one you're logged in to
            guard let apps = list(session)?.takeRetainedValue() as [AnyObject]? else { return [] }
            return apps.compactMap { app in
                guard let status = item(session, app, "StatusLabel" as CFString)?.takeRetainedValue() as? [String: Any], let label = status["label"] as? String ?? (status["label"] as? NSNumber)?.stringValue, !label.isEmpty,
                      let bundle = item(session, app, "CFBundleIdentifier" as CFString)?.takeRetainedValue() as? String else { return nil }
                return (bundle, label)
            }
        }
    }
    #endif
}
