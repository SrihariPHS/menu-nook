import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// The camera as macOS has it. Windows has its own of this file.

// MARK: - Camera

/// One capture session, started and stopped off the main thread (both calls block). Photos come
/// from a photo output that does nothing until asked, so a live mirror costs no more than before.
nonisolated final class CameraSession: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let photo = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "nook.camera")
    private var configured = false
    private let lock = NSLock()
    private var waiting: [Int64: @Sendable (CGImage?) -> Void] = [:]

    func start(_ running: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if !configured {
                configured = true
                session.beginConfiguration()
                session.sessionPreset = .high
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                    ?? AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                if session.canAddOutput(photo) { session.addOutput(photo) }
                session.commitConfiguration()
            }
            session.startRunning()
            let ok = session.isRunning
            DispatchQueue.main.async { running(ok) }
        }
    }

    /// Stops and takes the session apart, so its buffers go once the last reference does.
    func stop() {
        queue.async { [self] in
            session.stopRunning()
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.outputs.forEach(session.removeOutput)
            session.commitConfiguration()
            // The camera's frames were freed, but the allocator keeps their pages until memory is
            // tight; hand them back now, once the last frames have drained.
            queue.asyncAfter(deadline: .now() + 1.5) { _ = malloc_zone_pressure_relief(nil, 0) }
        }
    }

    /// A still of what the mirror shows: cropped to its shape (`aspect` is width ÷ height) and
    /// flipped when the mirror is. Calls back on a background thread, nil if the camera is off.
    func capture(aspect: CGFloat, flip: Bool, retry: Bool = true, _ done: @escaping @Sendable (CGImage?) -> Void) {
        queue.async { [self] in
            guard session.isRunning, photo.connection(with: .video)?.isActive == true else {
                // Just started: the photo output can lag the preview by a moment. One more try.
                guard retry else { return done(nil) }
                return queue.asyncAfter(deadline: .now() + 0.3) { self.capture(aspect: aspect, flip: flip, retry: false, done) }
            }
            let settings = AVCapturePhotoSettings()
            lock.withLock { waiting[settings.uniqueID] = { done($0.flatMap { Self.frame($0, aspect: aspect, flip: flip) }) } }
            photo.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let done = lock.withLock { waiting.removeValue(forKey: photo.resolvedSettings.uniqueID) }
        done?(error == nil ? photo.cgImageRepresentation() : nil)
    }

    /// Crops the middle to `aspect` (the preview fills its frame the same way) and flips it if asked.
    static func frame(_ image: CGImage, aspect: CGFloat, flip: Bool) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let crop = w / h > aspect ? CGSize(width: (h * aspect).rounded(), height: h) : CGSize(width: w, height: (w / aspect).rounded())
        guard let ctx = CGContext(data: nil, width: Int(crop.width), height: Int(crop.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        if flip {
            ctx.translateBy(x: crop.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.draw(image, in: CGRect(x: (crop.width - w) / 2, y: (crop.height - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }
}

/// Writing photos: JPEG, named for the moment like a screenshot.
nonisolated enum MirrorPhotos {
    static var fileName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Mirror \(f.string(from: Date())).jpg"
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func save(_ image: CGImage, to place: MirrorSaveTo) -> URL? {
        let folder = place.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName)
        guard let data = jpeg(image), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    /// A small copy for the thumbnail, so the full photo isn't kept in memory.
    static func thumbnail(_ image: CGImage, width: Int = 240) -> NSImage? {
        let height = Int((CGFloat(width) * CGFloat(image.height) / CGFloat(image.width)).rounded())
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage().map { NSImage(cgImage: $0, size: .zero) }
    }
}

/// The photo a drag is waiting for: taken the moment you press on the mirror, so it's usually
/// ready by the time the drag starts; dropping waits for it (briefly) if not.
nonisolated final class PendingShot: @unchecked Sendable {
    private let condition = NSCondition()
    private var image: CGImage?
    private var done = false
    private var generation = 0

    func reset() -> Int {
        condition.withLock {
            generation += 1
            image = nil
            done = false
            return generation
        }
    }

    func set(_ new: CGImage?, generation g: Int) {
        condition.withLock {
            guard g == generation else { return }
            image = new
            done = true
            condition.broadcast()
        }
    }

    var current: CGImage? { condition.withLock { image } }

    func wait(seconds: TimeInterval) -> CGImage? {
        condition.withLock {
            let until = Date().addingTimeInterval(seconds)
            while !done, condition.wait(until: until) {}
            return image
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let camera: CameraSession
    var flip: Bool
    var aspect: CGFloat

    func makeNSView(context: Context) -> MirrorLayerView {
        let view = MirrorLayerView()
        let layer = AVCaptureVideoPreviewLayer(session: camera.session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: MirrorLayerView, context: Context) {
        if let c = (view.layer as? AVCaptureVideoPreviewLayer)?.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = flip
        }
        let (camera, flip, aspect) = (camera, flip, aspect)
        view.capture = { done in camera.capture(aspect: aspect, flip: flip, done) }
    }
}

/// The live picture. Press and drag it out to drop a photo anywhere (a file promise, so Finder,
/// Mail, Messages and the Desktop all take it).
final class MirrorLayerView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var capture: ((@escaping @Sendable (CGImage?) -> Void) -> Void)?
    nonisolated let shot = PendingShot()
    private var downAt: NSPoint?
    private nonisolated static let writes: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downAt = event.locationInWindow
        let g = shot.reset()
        let shot = shot
        capture? { shot.set($0, generation: g) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downAt, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4 else { return }
        downAt = nil
        let provider = NSFilePromiseProvider(fileType: UTType.jpeg.identifier, delegate: self)
        let item = NSDraggingItem(pasteboardWriter: provider)
        let size = CGSize(width: (bounds.width * 0.45).rounded(), height: (bounds.height * 0.45).rounded())
        let at = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height),
                              contents: dragImage(size))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) { downAt = nil }

    /// The photo itself if it's ready (it usually is), else a soft card with a camera.
    private func dragImage(_ size: CGSize) -> NSImage {
        let photo = shot.current
        return NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            path.addClip()
            if let photo {
                NSGraphicsContext.current?.cgContext.draw(photo, in: rect)
            } else {
                NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
                rect.fill()
                let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium)
                if let symbol = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                    symbol.draw(at: NSPoint(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2), from: .zero, operation: .sourceOver, fraction: 0.5)
                }
            }
            return true
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { MirrorPhotos.fileName }

    nonisolated func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { Self.writes }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let image = shot.wait(seconds: 3), let data = MirrorPhotos.jpeg(image) else {
            return completionHandler(CocoaError(.fileWriteUnknown))
        }
        do {
            try data.write(to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}
