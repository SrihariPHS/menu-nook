import AppKit
import NookCore
import SwiftUI

// macOS services Nook's shared source speaks to by name. Here they are Windows' own.

// MARK: Notifications

nonisolated struct UNAuthorizationOptions: OptionSet { let rawValue: Int; static let alert = Self(rawValue: 1), sound = Self(rawValue: 2), badge = Self(rawValue: 4) }
nonisolated struct UNNotificationActionOptions: OptionSet { let rawValue: Int }
nonisolated struct UNNotificationCategoryOptions: OptionSet { let rawValue: Int }
nonisolated struct UNNotificationPresentationOptions: OptionSet { let rawValue: Int; static let banner = Self(rawValue: 1), list = Self(rawValue: 2), sound = Self(rawValue: 4) }
nonisolated struct UNNotificationAction { let identifier: String, title: String; init(identifier: String, title: String, options: UNNotificationActionOptions) { (self.identifier, self.title) = (identifier, title) } }
nonisolated struct UNNotificationCategory: Hashable {
    let identifier: String, actions: [UNNotificationAction]
    init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String], options: UNNotificationCategoryOptions) { (self.identifier, self.actions) = (identifier, actions) }
    static func == (a: Self, b: Self) -> Bool { a.identifier == b.identifier }
    func hash(into h: inout Hasher) { h.combine(identifier) }
}
nonisolated class UNNotificationContent: @unchecked Sendable { enum Level { case passive, active, timeSensitive }; var title = "", body = "", categoryIdentifier = "", userInfo: [AnyHashable: Any] = [:], interruptionLevel = Level.active }
nonisolated final class UNMutableNotificationContent: UNNotificationContent, @unchecked Sendable {}
nonisolated struct UNTimeIntervalNotificationTrigger { let timeInterval: TimeInterval; init(timeInterval: TimeInterval, repeats: Bool) { self.timeInterval = timeInterval } }
nonisolated struct UNNotificationRequest { let identifier: String, content: UNNotificationContent, trigger: UNTimeIntervalNotificationTrigger? }
nonisolated struct UNNotification { let request: UNNotificationRequest }
nonisolated struct UNNotificationResponse { let actionIdentifier: String, notification: UNNotification }
nonisolated let UNNotificationDefaultActionIdentifier = "open"
nonisolated enum UNAuthorizationStatus { case notDetermined, denied, authorized }
nonisolated struct UNNotificationSettings { let authorizationStatus: UNAuthorizationStatus }
protocol UNUserNotificationCenterDelegate: AnyObject {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void)
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void)
}
/// Windows shows them, on time even if Nook isn't running, with the same buttons.
final class UNUserNotificationCenter {
    private static let one = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { one }
    weak var delegate: UNUserNotificationCenterDelegate?
    private var categories: [String: [UNNotificationAction]] = [:], ear: Windows.Ear?
    private init() {
        ear = Windows.on("notice.pressed") { [weak self] v in
            guard let self else { return }
            let content = UNNotificationContent()
            content.userInfo = ["tool": v.text("tool") ?? "timer", "id": v.text("id") ?? ""]
            delegate?.userNotificationCenter(self, didReceive: .init(actionIdentifier: v.text("action") ?? "open", notification: .init(request: .init(identifier: "", content: content, trigger: nil)))) {}
        }
    }
    func setNotificationCategories(_ c: Set<UNNotificationCategory>) { categories = Dictionary(uniqueKeysWithValues: c.map { ($0.identifier, $0.actions) }) }
    func requestAuthorization(options: UNAuthorizationOptions, completionHandler: @escaping (Bool, Error?) -> Void) { completionHandler(true, nil) }
    func notificationSettings() async -> UNNotificationSettings { .init(authorizationStatus: Windows.values("notice.allowed")["ok"] != nil && !Windows.values("notice.allowed").yes("ok") ? .denied : .authorized) }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { if !ids.isEmpty { Windows.call("notice.remove", ["ids": ids]) } }
    func add(_ r: UNNotificationRequest) {
        Windows.call("notice.add", ["key": r.identifier, "title": r.content.title, "body": r.content.body, "in": r.trigger?.timeInterval ?? 0, "tool": r.content.userInfo["tool"] as? String ?? "", "id": r.content.userInfo["id"] as? String ?? "",
                                 "actions": (categories[r.content.categoryIdentifier] ?? []).map { ["id": $0.identifier, "title": $0.title] }])
    }
}

// MARK: Opening at sign-in

final class SMAppService {
    enum Status { case notRegistered, enabled }
    static let mainApp = SMAppService()
    var status: Status { Windows.values("app.login").yes("on") ? .enabled : .notRegistered }
    func register() throws { try set(true) }
    func unregister() throws { try set(false) }
    private func set(_ on: Bool) throws { guard !Windows.isHere || Windows.values("app.login", ["set": on]).yes("ok") else { throw CocoaError(.fileWriteUnknown) } }
}

// MARK: Permissions

/// Windows lets any app do for you what macOS asks you to allow first.
nonisolated func AXIsProcessTrusted() -> Bool { true }
nonisolated func CGPreflightScreenCaptureAccess() -> Bool { true }

// MARK: Looking at a file

/// The whole of a picture, a film or a document: Windows' own preview if there is one, or the app it opens in.
enum QuickLook {
    private static var shown: URL?
    static func toggle(_ file: URL) { if shown == file { return close() }; shown = file; Windows.call("look.show", ["file": file.path]) }
    static func close() { if shown != nil { shown = nil; Windows.call("look.close") } }
}
/// A file's own picture, as Explorer shows it.
enum FilePicture { static func made(_ file: URL, side: CGFloat) async -> NSImage? { (await Windows.ask("file.picture", ["file": file.path, "side": Double(side)]) as? String).flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) } } }
