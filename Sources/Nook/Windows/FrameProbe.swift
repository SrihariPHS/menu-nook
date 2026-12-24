import AppKit

/// The Mac's record of what each frame drew, for its checks. On Windows the host films its own window (`--film`).
enum FrameProbe {
    static var values: [String: Double] = [:]
    static let isRecording = false, isOn = false
    static func start(_ label: String, columns: [String], film: NSWindow? = nil, sample: @escaping () -> [Double]) {}
    static func shoot(to dir: URL) { Windows.call("app.shoot", ["folder": dir.path]) }
}
