import AppKit
import NookCore
import SwiftUI

/// Pairing straight with a Mac's Nook uses Apple's own network keys, so on Windows copies are shared by ClipSync, which
/// comes with Nook and works with Macs, phones and Linux. This is what is left of the direct way: nothing.
@Observable
final class ClipSession {
    static let shared = ClipSession()
    struct Hub { var name = "" }
    static var hub: Hub? { nil }
    let status = "Disconnected", connected = false, active = false
    @ObservationIgnored var receive: ((String?, Data?) -> Void)?
    @ObservationIgnored var onPair: (() -> Void)?
    func resume() {}
    func connectHub() {}
    func stop(_ reason: String = "Disconnected") {}
    func share(text: String? = nil, png: Data? = nil) {}
}
struct SyncControls: View { var body: some View { EmptyView() } }
