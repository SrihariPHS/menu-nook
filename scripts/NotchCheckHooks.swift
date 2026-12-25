import AppKit
import SwiftUI
let qaPasteboard = NSPasteboard.withUniqueName()
@MainActor var qaScrolling = false
/// How often each part of the notch was laid out, and how long that took.
@MainActor var qaLayouts: [String: (Int, Double)] = [:]
@MainActor var qaPointer = NSPoint(x: 5, y: 5)
/// What would have opened in your browser.
@MainActor var qaOpened: [URL] = []
/// The pointer comes to be over whatever is at `p`, as macOS says it: also when that has just turned up under it.
@MainActor func qaEnter(_ p: NSPoint, in window: NSWindow) {
    let event = NSEvent.enterExitEvent(with: .mouseEntered, location: window.convertPoint(fromScreen: p), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    func each(_ v: NSView) { v.subviews.forEach(each)
        if String(reflecting: type(of: v)).contains("NotchPointerRegion"), v.window === window, v.convert(v.bounds, to: nil).contains(window.convertPoint(fromScreen: p)) { v.mouseEntered(with: event) } }
    if let c = window.contentView { each(c) }
}
struct QAProbe: ViewModifier {
    final class Item { var frame = CGRect.zero, presses = 0, label = "", visible = true, enabled = true, order = 0 }
    @MainActor static var appeared = 0
    @MainActor static var live: [UUID: Item] = [:]
    let pressed: Bool
    @State private var id = UUID()
    @State private var item = Item()
    @Environment(\.qaLabel) private var label
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { item.frame = $0 }
            .onAppear { item.label = label; item.enabled = enabled; Self.appeared += 1; item.order = Self.appeared; Self.live[id] = item }.onDisappear { Self.live[id] = nil }
            .onChange(of: label) { item.label = label }.onChange(of: enabled) { item.enabled = enabled }
            .onChange(of: pressed) { if pressed { item.presses += 1 } }
    }
}
extension EnvironmentValues { @Entry var qaLabel = "" }
enum QATiles {
    @MainActor static func walk(_ v: NSView, _ f: (NSView) -> Void) { f(v); v.subviews.forEach { walk($0, f) } }
    @MainActor static func frame(_ id: String, in host: NSView, below: Bool = true) -> CGRect? {
        var found: [CGRect] = []
        walk(host) { v in if let c = v as? TileCatcher.CatcherView, c.handlers?.id == id, c.window != nil { let r = c.convert(c.bounds, to: nil); found.append(CGRect(x: r.minX, y: host.frame.height - r.maxY, width: r.width, height: r.height)) } }
        return found.sorted { $0.minY < $1.minY }.first { ($0.minY > AppModel.shared.notch.state.size.height - 4) == below }
    }
    @MainActor static func dial(in host: NSView) -> CGRect? {
        var found: CGRect?
        walk(host) { v in if let c = v as? ScrollCatcher.Catcher, c.sideways, !c.visibleRect.isEmpty { let r = c.convert(c.bounds, to: nil); found = CGRect(x: r.minX, y: Q.host.frame.height - r.maxY, width: r.width, height: r.height) } }
        return found
    }
    @MainActor static func clip(in host: NSView) -> CGRect? {
        var found: CGRect?
        walk(host) { v in if let c = v as? ScrollCatcher.Catcher, !c.sideways { let r = c.convert(c.bounds, to: nil); found = CGRect(x: r.minX, y: host.frame.height - r.maxY, width: r.width, height: r.height) } }
        return found
    }
}
extension NotchController { func pageEnter() { _ = keys["home"]?.enter?() } }
extension NotchHost {
    var qaMeasured: CGSize? { qaShown?.rootView.measured.size }
    var qaDrawn: CGSize { qaPath?.boundingBoxOfPath.size ?? .zero }
    var qaOffset: CGFloat { qaShown?.superview?.frame.origin.x ?? 0 }
}

import AVFoundation
import Metal
import QuartzCore
import ScreenCaptureKit
/// Films the notch's window, as drawn, over a plain backdrop. The work is off the main thread, so what it films stays smooth.
nonisolated final class QAFilm: NSObject, SCStreamOutput, @unchecked Sendable {
    private let writer: AVAssetWriter, input: AVAssetWriterInput, pixels: AVAssetWriterInputPixelBufferAdaptor
    private let queue = DispatchQueue(label: "film", qos: .userInitiated)
    private var timer: DispatchSourceTimer?, began = 0.0, frames = 0, missed = 0
    private let cut: CGSize, backdrop: CGImage
    private var stream: SCStream?, latest: CGImage?
    private let images = CIContext()
    /// Which window, how wide it is, and whether there is one.
    private let lock = NSLock()
    private var window: (number: UInt32, width: Double)?
    private var look: Timer?
    var said: String { "\(frames) frames, \(missed) without a window, \(writer.error?.localizedDescription ?? "no error")" }

    @MainActor init?(_ find: @escaping @MainActor () -> NSWindow?, cut: CGSize, to url: URL) {
        try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        (writer, self.cut) = (w, cut)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1200, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000]])
        input.expectsMediaDataInRealTime = true
        pixels = .init(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1200])
        let c = CGContext(data: nil, width: 1920, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let sky = CGGradient(colorsSpace: nil, colors: [CGColor(red: 0.33, green: 0.45, blue: 0.56, alpha: 1), CGColor(red: 0.66, green: 0.72, blue: 0.74, alpha: 1)] as CFArray, locations: nil)!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 1200), end: .zero, options: [])
        c.setFillColor(CGColor(gray: 1, alpha: 0.16)); c.fill(CGRect(x: 0, y: 1134, width: 1920, height: 66))
        backdrop = c.makeImage()!
        super.init()
        w.add(input)
        look = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { let w = find(); self?.lock.withLock { self?.window = w.flatMap { $0.isVisible ? (UInt32($0.windowNumber), $0.frame.width) : nil } } } }
        RunLoop.main.add(look!, forMode: .common)
    }
    static var locked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }
    /// One picture of a window's own layers, for behind the lock screen. Its glass is missing, so it is on a plain grey.
    @MainActor static func still(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let layer = view.layer, let gpu = MTLCreateSystemDefaultDevice(), let line = gpu.makeCommandQueue() else { return }
        let k = 2.0, size = view.bounds.size, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * k), height: Int(size.height * k), mipmapped: false)
        (d.usage, d.storageMode) = ([.renderTarget, .shaderRead], .shared)
        guard let picture = gpu.makeTexture(descriptor: d) else { return }
        let root = CALayer(), home = layer.superlayer, at = layer.position; root.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k); root.backgroundColor = CGColor(red: 0.5, green: 0.6, blue: 0.68, alpha: 1)
        let r = CARenderer(mtlTexture: picture, options: [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, kCARendererMetalCommandQueue: line])
        r.layer = root; r.bounds = root.bounds
        CATransaction.begin(); CATransaction.setDisableActions(true); root.addSublayer(layer); root.sublayerTransform = CATransform3DMakeScale(k, k, 1); layer.position = .init(x: size.width / 2, y: size.height / 2); CATransaction.commit(); CATransaction.flush()
        r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        if let b = line.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
        if let image = CIImage(mtlTexture: picture, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]) { try? CIContext().writePNGRepresentation(of: image, to: URL(fileURLWithPath: path), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        CATransaction.begin(); CATransaction.setDisableActions(true); home?.addSublayer(layer); layer.position = at; CATransaction.commit()
    }
    /// Behind the lock screen nothing can be filmed, so the window's layers are drawn here instead. The glass is the window
    /// server's and is missing from these, which over a plain backdrop looks the same.
    @MainActor func draw(_ window: NSWindow) -> Bool {
        guard let view = window.contentView, let layer = view.layer, let gpu = MTLCreateSystemDefaultDevice(), let line = gpu.makeCommandQueue() else { return false }
        let k = 2.0, size = view.bounds.size, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * k), height: Int(size.height * k), mipmapped: false)
        (d.usage, d.storageMode) = ([.renderTarget, .shaderRead], .shared)
        guard let picture = gpu.makeTexture(descriptor: d) else { return false }
        let root = CALayer(); root.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k); root.isGeometryFlipped = false
        let r = CARenderer(mtlTexture: picture, options: [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, kCARendererMetalCommandQueue: line])
        r.layer = root; r.bounds = root.bounds
        nonisolated(unsafe) let step: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if layer.superlayer !== root { CATransaction.begin(); CATransaction.setDisableActions(true); root.addSublayer(layer); root.sublayerTransform = CATransform3DMakeScale(k, k, 1); layer.position = .init(x: size.width / 2, y: size.height / 2); CATransaction.commit(); self.settling = 3 }
            // Taken back by its window when its size changes; the picture before it stands in meanwhile.
            if self.settling > 0 { self.settling -= 1; if self.latest != nil { return } }
            let clear = MTLRenderPassDescriptor(); clear.colorAttachments[0].texture = picture; clear.colorAttachments[0].loadAction = .clear; clear.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
            if let b = line.makeCommandBuffer() { b.makeRenderCommandEncoder(descriptor: clear)?.endEncoding(); b.commit() }
            CATransaction.flush()
            r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
            if let b = line.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
            var bytes = [UInt8](repeating: 0, count: picture.width * picture.height * 4)
            picture.getBytes(&bytes, bytesPerRow: picture.width * 4, from: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0)
            let made = CGContext(data: &bytes, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
            if let made { self.lock.withLock { self.latest = made } }
        }
        let frames = Timer(timeInterval: 1 / 30, repeats: true) { _ in MainActor.assumeIsolated { step() } }
        RunLoop.main.add(frames, forMode: .common); drawing = frames; drawn = true
        return true
    }
    @MainActor private var drawing: Timer?
    private var drawn = false
    @MainActor private var settling = 0
    /// That window and nothing else.
    @MainActor func follow(_ window: NSWindow) async -> Bool {
        if Self.locked { return draw(window) }
        guard CGPreflightScreenCaptureAccess() else { return false }
        let id = CGWindowID(window.windowNumber), k = window.backingScaleFactor, size = window.frame.size
        guard let found = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), let one = found.windows.first(where: { $0.windowID == id }) else { return false }
        let c = SCStreamConfiguration(); (c.width, c.height) = (Int(size.width * k), Int(size.height * k)); (c.showsCursor, c.ignoreShadowsSingleWindow, c.backgroundColor, c.pixelFormat) = (false, true, .clear, kCVPixelFormatType_32BGRA)
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: one), configuration: c, delegate: nil)
        do { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "film.in", qos: .userInitiated)); try await s.startCapture() } catch { print("film", error); return false }
        stream = s; return true
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let pixels = sample.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: pixels), made = images.createCGImage(image, from: image.extent)
        if let made { lock.withLock { latest = made } }
    }
    func start() {
        writer.startWriting(); writer.startSession(atSourceTime: .zero); began = CACurrentMediaTime()
        let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now(), repeating: 1 / 30, leeway: .milliseconds(2)); t.setEventHandler { [self] in autoreleasepool { frame() } }; t.resume(); timer = t
    }
    private func frame() {
        guard input.isReadyForMoreMediaData, let pool = pixels.pixelBufferPool else { return }
        let at = CACurrentMediaTime() - began
        var made: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made); guard let made else { return }
        CVPixelBufferLockBaseAddress(made, []); defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(made), width: 1920, height: 1200, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        c.draw(backdrop, in: CGRect(x: 0, y: 0, width: 1920, height: 1200))
        let k = 2.0
        if let (w, image) = lock.withLock({ window.flatMap { w in latest.map { (w, $0) } } }) {
            let scale = Double(image.width) / w.width, wide = Double(image.width) / scale * k, tall = Double(image.height) / scale * k
            c.saveGState()
            if drawn { c.translateBy(x: 0, y: 2400 - tall); c.scaleBy(x: 1, y: -1) }  // Metal counts rows from the other end
            c.draw(image, in: CGRect(x: 960 - wide / 2, y: 1200 - tall, width: wide, height: tall))
            c.restoreGState()
        } else { missed += 1 }
        // The camera itself, which no picture of a window has.
        c.setFillColor(CGColor(gray: 0, alpha: 1)); c.addPath(CGPath(roundedRect: CGRect(x: 960 - cut.width, y: 1200 - cut.height * k, width: cut.width * k, height: cut.height * k + 40), cornerWidth: 18, cornerHeight: 18, transform: nil)); c.fillPath()
        if pixels.append(made, withPresentationTime: CMTime(seconds: at, preferredTimescale: 600)) { frames += 1 }
    }
    @MainActor func end() async { look?.invalidate(); drawing?.invalidate(); timer?.cancel(); try? await stream?.stopCapture(); queue.sync {}; input.markAsFinished(); await writer.finishWriting() }
}
