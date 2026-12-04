import AVFoundation
import AppKit
import NookCore
import SwiftUI

/// A small camera mirror in the folder, to check how you look before a call. Off until you turn
/// it on in Settings → Mirror.
///
/// Battery and privacy: the camera runs only while the mirror is on screen. Closing the folder
/// unmounts the view, which stops the session at once (the green camera light goes out).
@Observable
final class MirrorTool: NookTool {
    let id = "mirror"
    let name = "Mirror"
    let symbol = "person.crop.square"
    var tint: Color { .pink }
    var hasPanel: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.mirrorShow) }

    func panel() -> AnyView { AnyView(MirrorPanel()) }
    func settings() -> AnyView { AnyView(MirrorSettingsPage()) }

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "on", "off": UserDefaults.standard.set(cmd.action.lowercased() == "on", forKey: Pref.mirrorShow)
        case "", "open", "show":
            UserDefaults.standard.set(true, forKey: Pref.mirrorShow)
            AppModel.shared.folder.open(select: id)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "open", "show": .forward("Opened the mirror.")
        case "on": .forward("The Mirror tile is in the folder.")
        case "off": .forward("The Mirror tile is hidden.")
        default: .failure("Usage: nook mirror [open|on|off]")
        }
    }

    var cliUsage: [String] { ["nook mirror [open|on|off]                 camera mirror (off until you turn it on)"] }
}

nonisolated enum MirrorSize: String, Choice {
    case small, medium, large
    var label: String { rawValue.capitalized }
    /// Large fills a tool panel's width (`FolderView.panelWidth`, less the mirror's margin), so
    /// opening the mirror never widens the folder.
    var width: CGFloat { [240, 296, FolderView.panelWidth - 24][Self.allCases.firstIndex(of: self)!] }
}

// MARK: - Camera

/// One capture session, started and stopped off the main thread (both calls block).
nonisolated final class CameraSession: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "nook.camera")
    private var configured = false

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
                session.commitConfiguration()
            }
            session.startRunning()
            let ok = session.isRunning
            DispatchQueue.main.async { running(ok) }
        }
    }

    func stop() { queue.async { [self] in session.stopRunning() } }
}

private struct CameraPreview: NSViewRepresentable {
    let camera: CameraSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: camera.session)
        layer.videoGravity = .resizeAspectFill
        if let c = layer.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true // a mirror, like every video call shows you
        }
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: - Views

private struct MirrorPanel: View {
    @AppStorage(Pref.mirrorSize) private var sizeRaw = MirrorSize.medium.rawValue
    @State private var camera = CameraSession()
    @State private var live = false
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    private var width: CGFloat { (MirrorSize(rawValue: sizeRaw) ?? .medium).width }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        ZStack {
            // Waiting for the first frame: a soft placeholder instead of a black box, then the
            // picture arrives through a short blur (Emil: blur bridges two states).
            shape.fill(.primary.opacity(0.06))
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
            if access == .authorized {
                CameraPreview(camera: camera)
                    .opacity(live ? 1 : 0)
                    .blur(radius: live || !Motion.moves ? 0 : 12)
                    .scaleEffect(live || !Motion.moves ? 1 : 1.04)
            }
        }
        .frame(width: width, height: (width * 0.62).rounded())
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
        .padding(12)
        .animation(Motion.layout, value: width)
        .onAppear(perform: begin)
        .onDisappear { camera.stop() }
    }

    private func begin() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .authorized
            camera.start { ok in withAnimation(Motion.pop) { live = ok } }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    access = granted ? .authorized : .denied
                    if granted { begin() }
                }
            }
        case let status:
            access = status
        }
    }
}

private struct MirrorSettingsPage: View {
    @AppStorage(Pref.mirrorShow) private var show = false

    var body: some View {
        Form {
            Section {
                Toggle("Show the Mirror in the folder", isOn: $show)
                ChoicePicker("Size", key: Pref.mirrorSize, MirrorSize.self)
            } footer: {
                Note("A quick look at yourself before a call. The camera turns on only while the mirror is showing and goes off the moment the folder closes. Nothing is recorded or saved.")
            }
            if show {
                Section { Button("Open the Mirror") { AppModel.shared.folder.open(select: "mirror") } }
            }
        }
    }
}
