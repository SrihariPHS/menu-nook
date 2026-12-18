import AppKit
import NookCore
import SwiftUI

/// Transport commands go only to the chosen, already-running player, after a button press.
/// Resolve the four-character codes from that player's own scripting dictionary.
enum MusicApp: String, CaseIterable, Identifiable {
    case music = "Music", spotify = "Spotify"
    var id: Self { self }
    var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    var tint: Color { self == .music ? .pink : .green }
    var symbol: String { self == .music ? "music.note" : "waveform" }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var process: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
    var notification: Notification.Name {
        .init(self == .music ? "com.apple.Music.playerInfo" : "com.spotify.client.PlaybackStateChanged")
    }
    static var preferred: Self { Self.music.process == nil && Self.spotify.process != nil ? .spotify : .music }

    enum Transport: String, Sendable {
        case previous = "previous track", play = "playpause", next = "next track"
    }
    enum Response: Sendable { case ok, unavailable, denied }

    nonisolated static func codes(for action: Transport, in url: URL) -> (UInt32, UInt32)? {
        guard let bundle = Bundle(url: url),
              let dictionary = bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String,
              let file = bundle.url(forResource: dictionary, withExtension: nil),
              let document = try? XMLDocument(contentsOf: file, options: .nodeLoadExternalEntitiesNever),
              let commands = try? document.nodes(forXPath: "//command[@name='\(action.rawValue)']/@code"),
              let value = commands.first?.stringValue, value.utf8.count == 8 else { return nil }
        let bytes = Array(value.utf8)
        func four(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { ($0 << 8) | UInt32($1) } }
        return (four(bytes.prefix(4)), four(bytes.suffix(4)))
    }

    nonisolated static func send(_ action: Transport, url: URL, pid: pid_t) -> Response {
        guard let (group, code) = codes(for: action, in: url) else { return .unavailable }
        let message = NSAppleEventDescriptor(eventClass: group, eventID: code,
                                             targetDescriptor: .init(processIdentifier: pid),
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do {
            let reply = try message.sendEvent(options: [.waitForReply, .canInteract], timeout: 6)
            let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
            return error == 0 ? .ok : error == -1743 ? .denied : .unavailable
        } catch {
            return (error as NSError).code == -1743 ? .denied : .unavailable
        }
    }
}
