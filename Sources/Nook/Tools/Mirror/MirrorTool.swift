import AppKit
#if !PORT
import AVFoundation
#endif
import NookCore
import SwiftUI

/// A small camera mirror to check how you look before a call. Off until you turn
/// it on in Settings → Mirror. It grows out of its tile, and keeps a photo when you ask: the small
/// save button, or drag the mirror itself out to Finder, Messages or anywhere that takes a picture.
///
/// Battery and privacy: the camera runs only while the mirror is on screen. Closing it
/// unmounts the view, which stops the session at once (the green camera light goes out). Photos
/// are taken only when you ask; nothing streams frames to Nook in between.
@Observable
final class MirrorTool: NookTool {
    let id = "mirror"
    let name = "Mirror"
    let symbol = "person.crop.square"
    var tint: Color { .pink }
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
            AppModel.shared.notch.reveal(id)
        case "photo":
            UserDefaults.standard.set(true, forKey: Pref.mirrorShow)
            photoPending = true
            AppModel.shared.notch.reveal(id)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "open", "show": .forward("Opened the mirror.")
        case "on": .forward("Mirror is on.")
        case "off": .forward("Mirror is off.")
        case "photo": .forward("Taking a photo; it goes to \(MirrorSaveTo.current(Pref.mirrorSaveTo).label).")
        default: .failure("Usage: nook mirror [open|on|off|photo]")
        }
    }

    var cliUsage: [String] { ["nook mirror [open|on|off|photo]           camera mirror (off until you turn it on); photo saves one"] }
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

// MARK: - Views

private struct Shot: Equatable {
    let url: URL
    let thumb: NSImage
    let token: Int
}

private struct MirrorPanel: View {
    let tool: MirrorTool
    @AppStorage(Pref.mirrorFlip) private var flip = false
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
    private var width: CGFloat { panelWidth - 24 }
    private var height: CGFloat { (width * 0.62).rounded() }

    var body: some View {
        picture
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if access == .authorized { saveButton }
            }
            .overlay(alignment: .bottomLeading) { thumbnail }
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
            // setup and stalls the notch the first time the mirror opens.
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
            Glyph(savedTick ? "checkmark" : "square.and.arrow.down")
                .font(.system(size: 11, weight: .semibold))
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
                    shot = Shot(url: url, thumb: thumb, token: token)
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
                Section { Button("Open the Mirror") { AppModel.shared.notch.reveal("mirror") } }
            }
        }
    }
}
