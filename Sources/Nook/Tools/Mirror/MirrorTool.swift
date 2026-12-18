import AVFoundation
import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// A small camera mirror in the folder, to check how you look before a call. Off until you turn
/// it on in Settings → Mirror. It grows out of its tile, and keeps a photo when you ask: the small
/// save button, or drag the mirror itself out to Finder, Messages or anywhere that takes a picture.
///
/// Battery and privacy: the camera runs only while the mirror is on screen. Closing the folder
/// unmounts the view, which stops the session at once (the green camera light goes out). Photos
/// are taken only when you ask; nothing streams frames to Nook in between.
@Observable
final class MirrorTool: NookTool {
    let id = "mirror"
    let name = "Mirror"
    let symbol = "person.crop.square"
    var tint: Color { .pink }
    var hasPanel: Bool { true }
    var panelMorphs: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.mirrorShow) }
    /// Exists only while the mirror is on screen: closing takes the session apart and frees its
    /// buffers (kept, a camera session holds on to well over 100 MB).
    @ObservationIgnored private(set) var camera: CameraSession?
    func openCamera() -> CameraSession {
        if let camera { return camera }
        let fresh = CameraSession()
        camera = fresh
        return fresh
    }
    func closeCamera() {
        camera?.stop()
        camera = nil
    }
    /// `nook mirror photo`: the mirror takes one as soon as its picture is live.
    var photoPending = false

    func panel() -> AnyView { AnyView(MirrorPanel(tool: self)) }
    func settings() -> AnyView { AnyView(MirrorSettingsPage()) }

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "on", "off": UserDefaults.standard.set(cmd.action.lowercased() == "on", forKey: Pref.mirrorShow)
        case "", "open", "show":
            UserDefaults.standard.set(true, forKey: Pref.mirrorShow)
            AppModel.shared.folder.open(select: id)
        case "photo":
            UserDefaults.standard.set(true, forKey: Pref.mirrorShow)
            photoPending = true
            if AppModel.shared.folder.model.selected != id || !AppModel.shared.folder.isOpen { AppModel.shared.folder.open(select: id) }
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "open", "show": .forward("Opened the mirror.")
        case "on": .forward("The Mirror tile is in the folder.")
        case "off": .forward("The Mirror tile is hidden.")
        case "photo": .forward("Taking a photo; it goes to \(MirrorSaveTo.current(Pref.mirrorSaveTo).label).")
        default: .failure("Usage: nook mirror [open|on|off|photo]")
        }
    }

    var cliUsage: [String] { ["nook mirror [open|on|off|photo]           camera mirror (off until you turn it on); photo saves one"] }
}

nonisolated enum MirrorSize: String, Choice {
    case small, medium, large
    var label: String { rawValue.capitalized }
    /// Large fills a tool panel's width (`FolderView.panelWidth`, less the mirror's margin), so
    /// opening the mirror never widens the folder.
    var width: CGFloat { [240, 296, FolderView.panelWidth - 24][Self.allCases.firstIndex(of: self)!] }
}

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

nonisolated enum MirrorSaveTo: String, Choice {
    case pictures, desktop
    var label: String { self == .pictures ? "Pictures › Nook" : "Desktop" }
    var folder: URL {
        let fm = FileManager.default
        return self == .pictures
            ? fm.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Nook", isDirectory: true)
            : fm.urls(for: .desktopDirectory, in: .userDomainMask)[0]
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
    static func thumbnail(_ image: CGImage, width: Int = 240) -> CGImage? {
        let height = Int((CGFloat(width) * CGFloat(image.height) / CGFloat(image.width)).rounded())
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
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

private struct CameraPreview: NSViewRepresentable {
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

// MARK: - Views

/// A rounded rect anywhere in the view's space (it may reach outside its frame while morphing).
nonisolated struct MorphShape: Shape {
    var rect: CGRect
    var radius: CGFloat
    func path(in _: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
}

private struct Shot: Equatable {
    let url: URL
    let thumb: NSImage
    let token: Int
}

private struct MirrorPanel: View {
    let tool: MirrorTool
    @AppStorage(Pref.mirrorSize) private var sizeRaw = MirrorSize.medium.rawValue
    @AppStorage(Pref.mirrorFlip) private var flip = false
    @Environment(\.panelMorph) private var morph
    @State private var live = false
    /// On screen. Permission can be given after you have moved on, and must not start the camera then.
    @State private var here = false
    @State private var camera: CameraSession?
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var flash = false
    @State private var shot: Shot?
    @State private var saving = false
    @State private var savedTick = false
    @State private var shots = 0

    @Environment(\.panelWidth) private var panelWidth
    /// The notch has room for a proper look at yourself.
    private var width: CGFloat { panelWidth > 400 ? panelWidth - 24 : (MirrorSize(rawValue: sizeRaw) ?? .medium).width }
    private var height: CGFloat { (width * 0.62).rounded() }

    var body: some View {
        // Where the mirror is this frame: from the tile's square to its own rect (see PanelMorph).
        let final = CGRect(x: (morph.width - width) / 2, y: 12, width: width, height: height)
        let now = morph.width > 0 ? morph.rect(for: final) : final
        let scale = max(now.width / width, now.height / height, 0.01)
        let clip = MorphShape(rect: now.offsetBy(dx: -final.minX, dy: -final.minY), radius: morph.radius(to: 16))
        // Controls arrive once the mirror has nearly grown, and leave first.
        let controls = min(max((morph.progress - 0.7) / 0.3, 0), 1)
        picture
            .frame(width: width, height: height)
            .scaleEffect(scale)
            .offset(x: now.midX - final.midX, y: now.midY - final.midY)
            .clipShape(clip)
            .overlay { clip.stroke(.primary.opacity(0.1), lineWidth: 0.5) }
            .overlay(alignment: .bottomTrailing) {
                if access == .authorized { saveButton.opacity(controls).allowsHitTesting(controls > 0.5) }
            }
            .overlay(alignment: .bottomLeading) { thumbnail.opacity(controls) }
            .opacity(min(1, morph.progress / 0.15))
            .padding(12)
            .animation(Motion.layout, value: width)
            .onAppear { here = true; begin() }
            .onDisappear {
                here = false
                live = false
                camera = nil
                tool.closeCamera()
            }
            .onChange(of: live && tool.photoPending, initial: true) { _, ready in
                guard ready else { return }
                tool.photoPending = false
                takePhoto()
            }
    }

    private var picture: some View {
        ZStack {
            // Waiting for the first frame: a soft placeholder instead of a black box, then the
            // picture arrives through a short blur (Emil: blur bridges two states).
            Rectangle().fill(.primary.opacity(0.06))
            if access == .denied || access == .restricted {
                VStack(spacing: 8) {
                    Image(systemName: "video.slash").font(.title2).foregroundStyle(.secondary)
                    Text("Nook can't use the camera.").font(.callout)
                    Button("Open Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                    }
                    .buttonStyle(.glass)
                }
            } else if !live {
                ProgressView().controlSize(.small)
            }
            // Made once the camera runs: made earlier, the preview layer waits on the session's
            // setup and stalls the folder the first time the mirror opens.
            if access == .authorized && live, let camera {
                CameraPreview(camera: camera, flip: flip, aspect: width / height)
                    .help("Drag out to drop a photo anywhere")
                    .transition(Motion.moves ? .opacity.combined(with: .scale(scale: 1.04)) : .opacity)
            }
            // The shutter: a quick white flash, like a camera.
            Rectangle().fill(.white).opacity(flash ? 0.65 : 0).allowsHitTesting(false)
        }
    }

    /// Small and round in the corner; the arrow becomes a tick once the photo is saved.
    private var saveButton: some View {
        Button(action: takePhoto) {
            Image(systemName: savedTick ? "checkmark" : "square.and.arrow.down")
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(PressableStyle(scale: 0.86))
        .disabled(!live || saving)
        .help("Save a photo to \(MirrorSaveTo.current(Pref.mirrorSaveTo).label)")
        .padding(8)
    }

    /// The photo just taken: it shrinks from the whole mirror into the corner, like a screenshot's.
    /// Drag it anywhere, click to open it, right-click for more. It leaves on its own after a while.
    @ViewBuilder private var thumbnail: some View {
        if let shot {
            let w: CGFloat = 72
            Image(nsImage: shot.thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: w, height: (w * 0.62).rounded())
                .clipShape(.rect(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .contentShape(.rect)
                .onTapGesture { NSWorkspace.shared.open(shot.url) }
                .onDrag { NSItemProvider(contentsOf: shot.url) ?? NSItemProvider() }
                .contextMenu {
                    Button("Open") { NSWorkspace.shared.open(shot.url) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([shot.url]) }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([shot.url as NSURL])
                    }
                    Divider()
                    Button("Move to Bin") {
                        NSWorkspace.shared.recycle([shot.url])
                        withAnimation(Motion.exit) { self.shot = nil }
                    }
                }
                .help("Drag anywhere · click to open")
                .padding(8)
                .id(shot.token)
                .transition(.asymmetric(
                    insertion: Motion.moves ? .scale(scale: (width - 16) / w, anchor: .bottomLeading) : .opacity,
                    removal: .scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity)))
        }
    }

    private func takePhoto() {
        guard live, !saving else { return }
        saving = true
        flash = true
        DispatchQueue.main.async { withAnimation(Motion.exit) { flash = false } }
        Haptic.tick(major: true)
        let place = MirrorSaveTo.current(Pref.mirrorSaveTo)
        shots += 1
        let token = shots
        camera?.capture(aspect: width / height, flip: flip) { image in
            let url = image.flatMap { MirrorPhotos.save($0, to: place) }
            let thumb = image.flatMap { MirrorPhotos.thumbnail($0) }
            DispatchQueue.main.async {
                saving = false
                guard let url, let thumb else { return }
                withAnimation(Motion.pop) {
                    shot = Shot(url: url, thumb: NSImage(cgImage: thumb, size: .zero), token: token)
                    savedTick = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    if shots == token { withAnimation(Motion.pop) { savedTick = false } }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    if shot?.token == token { withAnimation(Motion.exit) { shot = nil } }
                }
            }
        }
    }

    private func begin() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .authorized
            let camera = tool.openCamera()
            self.camera = camera
            camera.start { ok in if here { withAnimation(Motion.pop) { live = ok } } }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    access = granted ? .authorized : .denied
                    if granted, here { begin() }
                }
            }
        case let status:
            access = status
        }
    }
}

private struct MirrorSettingsPage: View {
    @AppStorage(Pref.mirrorShow) private var show = false
    @AppStorage(Pref.mirrorFlip) private var flip = false

    var body: some View {
        Form {
            Section {
                ChoicePicker("Size", key: Pref.mirrorSize, MirrorSize.self)
                Toggle("Flip it like a real mirror", isOn: $flip)
            } footer: {
                Note("A quick look at yourself before a call. Unflipped, you see yourself as others do on a call. The camera turns on only while the mirror is showing and goes off the moment the folder closes.")
            }
            Section {
                ChoicePicker("Save photos to", key: Pref.mirrorSaveTo, MirrorSaveTo.self)
            } footer: {
                Note("The small save button keeps a photo of what the mirror shows; drag the photo that appears, or the mirror itself, to put one anywhere. Nothing is saved unless you ask. Also: nook mirror photo.")
            }
            if show {
                Section { Button("Open the Mirror") { AppModel.shared.folder.open(select: "mirror") } }
            }
        }
    }
}
