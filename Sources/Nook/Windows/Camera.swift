import AppKit
import SwiftUI

// The camera as Windows has it: the Mac's `Tools/Mirror/Camera.swift`, over here.

enum AVMediaType { case video }
enum AVCaptureDevice {
    enum Status { case notDetermined, restricted, denied, authorized }
    static func authorizationStatus(for: AVMediaType) -> Status { Windows.values("camera.allowed").yes("denied") ? .denied : .authorized }
    static func requestAccess(for: AVMediaType, _ done: @escaping (Bool) -> Void) { done(authorizationStatus(for: .video) == .authorized) }
}
/// On from `start` to `stop`, and only then.
final class CameraSession {
    fileprivate var frame: ((CGImage) -> Void)?
    private var ear: Windows.Ear?
    func start(_ running: @escaping @MainActor @Sendable (Bool) -> Void) {
        _Frames.heard = { [weak self] in self?.frame?($0) }
        Windows.ask("camera.start") { running(($0 as? [String: Any])?.yes("ok") == true) }
    }
    func stop() { _Frames.heard = nil; Windows.call("camera.stop") }
    func capture(aspect: CGFloat, flip: Bool, _ done: @escaping @Sendable (MirrorPhoto?) -> Void) { Windows.ask("camera.photo", ["aspect": Double(aspect), "flip": flip]) { done(($0 as? String).flatMap { Data(base64Encoded: $0) }.map(MirrorPhoto.init)) } }
}
/// A finished photo, as the JPEG it is saved as.
nonisolated struct MirrorPhoto: Sendable { let jpeg: Data }
nonisolated enum MirrorPhotos {
    static func save(_ photo: MirrorPhoto, to place: MirrorSaveTo) -> URL? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = place.folder.appendingPathComponent("Mirror \(f.string(from: Date())).jpg")
        try? FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        return (try? photo.jpeg.write(to: url)) != nil ? url : nil
    }
    static func thumbnail(_ photo: MirrorPhoto) -> NSImage? { NSImage(data: photo.jpeg) }
}
struct CameraPreview: NSViewRepresentable {
    let camera: CameraSession
    var flip: Bool, aspect: CGFloat
    func makeNSView(context: Context) -> Glass { Glass() }
    func updateNSView(_ view: Glass, context: Context) { view.flip = flip; camera.frame = { [weak view] in view?.show($0) } }
    /// The live picture, filling its box.
    final class Glass: NSView {
        var flip = false
        private var now: CGImage?
        func show(_ i: CGImage) { now = i; needsDisplay = true }
        override func portDraw(_ pen: Pen) {
            guard let now else { return }
            let w = CGFloat(now.width), h = CGFloat(now.height), k = max(bounds.width / w, bounds.height / h)
            pen.within(Path(CGRect(origin: .zero, size: bounds.size))) {
                pen.moved(flip ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: bounds.width, ty: 0) : .identity) { pen.draw(now, in: CGRect(x: (bounds.width - w * k) / 2, y: (bounds.height - h * k) / 2, width: w * k, height: h * k)) }
            }
        }
    }
}
