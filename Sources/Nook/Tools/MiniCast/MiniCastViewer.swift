import AppKit
import AVFoundation
import Network
import NookCore
import SwiftUI

/// Only the video socket. The viewer never sends input, files, or clipboard events.
@Observable
final class MiniCastViewer: NSObject, NSWindowDelegate {
    static let shared = MiniCastViewer()
    private(set) var status = "Ready to connect"
    private(set) var active = false
    private(set) var canShowViewer = false
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var window: NSPanel?
    @ObservationIgnored private var screen: CastScreen?
    @ObservationIgnored private var parser = CastStream()
    @ObservationIgnored private var authenticated = false
    @ObservationIgnored private var deadline: Task<Void, Never>?

    func connect(address: String, token: String) {
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CastStream.isPrivateHost(host), !token.isEmpty, token.utf8.count <= 512 else { return }
        start(NWConnection(host: NWEndpoint.Host(host), port: 47475, using: .tcp), token: token)
    }

    func start(_ link: NWConnection, token: String) {
        disconnect()
        active = true
        status = "Connecting…"
        connection = link
        // Retain the secret only until the connection becomes ready.
        link.stateUpdateHandler = { [weak self, weak link] state in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                switch state {
                case .ready:
                    link.stateUpdateHandler = nil
                    self.status = "Checking pairing token…"
                    link.send(content: CastStream.packet(0x10, Data(token.utf8)), completion: .contentProcessed { [weak self, weak link] error in
                        if error != nil {
                            DispatchQueue.main.async {
                                if let self, let link, self.connection === link { self.disconnect("Couldn’t send the pairing request.") }
                            }
                        }
                    })
                    self.read(link)
                case .failed, .cancelled: self.disconnect("Couldn’t reach MiniCast Host.")
                default: break
                }
            }
        }
        setDeadline(for: link, seconds: 12, message: "Connection timed out. Check the host IP, network and pairing token.")
        link.start(queue: .main)
    }

    private func setDeadline(for link: NWConnection, seconds: Int, message: String) {
        deadline?.cancel()
        deadline = Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, let link, self.connection === link else { return }
            self.disconnect(message)
        }
    }

    private func read(_ link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 524288) { [weak self, weak link] bytes, _, done, error in
            DispatchQueue.main.async {
                guard let self, let link, self.connection === link else { return }
                do {
                    if let bytes {
                        for packet in try self.parser.push(bytes) {
                            guard self.connection === link else { return }
                            self.handle(packet.kind, packet.payload, on: link)
                        }
                    }
                } catch { self.disconnect("Invalid stream."); return }
                guard self.connection === link else { return }
                if done || error != nil { self.disconnect("Host disconnected.") }
                else { self.read(link) }
            }
        }
    }

    private func handle(_ kind: UInt8, _ payload: Data, on link: NWConnection) {
        if kind == 0x12 { return disconnect("Pairing failed. Check the token.") }
        if kind == 0x11, !authenticated {
            authenticated = true
            setDeadline(for: link, seconds: 20, message: "No video received. Check screen sharing on the host, then reconnect.")
            status = "Waiting for the first frame…"
            showScreen()
            return
        }
        guard authenticated else { return disconnect("Host did not confirm pairing.") }
        if kind == 0x13 {
            status = payload.isEmpty ? "Waiting for video…" : String(decoding: payload.prefix(300), as: UTF8.self)
            window?.title = "MiniCast · " + status
            return
        }
        guard (kind == 1 || kind == 2), payload.count > 8, let screen else { return }
        guard window?.occlusionState.contains(.visible) == true || !screen.started else {
            screen.needsKeyframe = true
            return
        }
        if screen.enqueue(Data(payload.dropFirst(8)), key: kind == 1), status != "Connected · View only" {
            deadline?.cancel()
            deadline = nil
            status = "Connected · View only"
            window?.title = "MiniCast · View only"
        }
    }

    private func showScreen() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 405),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "MiniCast · Waiting for video…"
        p.minSize = NSSize(width: 320, height: 180)
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.level = .floating
        let surface = CastScreen(frame: p.contentView!.bounds)
        p.contentView = surface
        p.center()
        p.setFrameAutosaveName("NookMiniCast")
        screen = surface
        window = p
        p.delegate = self
        p.orderFrontRegardless()
        canShowViewer = true
    }

    func show() { window?.orderFrontRegardless() }
    func windowWillClose(_ notification: Notification) { disconnect() }
    func disconnect(_ reason: String = "Disconnected") {
        deadline?.cancel()
        deadline = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        parser = CastStream()
        window?.delegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        screen?.display.sampleBufferRenderer.flush()
        screen = nil
        active = false
        canShowViewer = false
        authenticated = false
        status = reason
    }
}

/// Convert MiniCast Annex B units into the length-prefixed samples AVFoundation displays.
final class CastScreen: NSView {
    let display = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?
    private(set) var started = false
    var needsKeyframe = true
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        display.videoGravity = .resizeAspect
        display.frame = bounds
        display.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(display)
    }
    required init?(coder: NSCoder) { nil }

    func enqueue(_ bytes: Data, key: Bool) -> Bool {
        let output = display.sampleBufferRenderer
        if output.status == .failed { output.flush(); needsKeyframe = true }
        guard key || !needsKeyframe else { return false }
        guard output.isReadyForMoreMediaData else { needsKeyframe = true; return false }
        var payload = Data(), sps: Data?, pps: Data?
        for unit in CastStream.units(bytes) {
            guard let first = unit.first else { continue }
            switch first & 31 {
            case 7: sps = unit
            case 8: pps = unit
            case 1, 5, 6:
                var count = UInt32(unit.count).bigEndian
                withUnsafeBytes(of: &count) { payload.append(contentsOf: $0) }
                payload.append(unit)
            default: continue
            }
        }
        if key, let sps, let pps {
            var desc: CMVideoFormatDescription?
            let result = sps.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
                pps.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                    CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: 2,
                        parameterSetPointers: [a.bindMemory(to: UInt8.self).baseAddress!, b.bindMemory(to: UInt8.self).baseAddress!],
                        parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
                }
            }
            guard result == noErr, let desc else { return false }
            let dimensions = CMVideoFormatDescriptionGetDimensions(desc)
            guard (1...8192).contains(dimensions.width), (1...8192).contains(dimensions.height) else { return false }
            format = desc
        }
        guard let format, !payload.isEmpty else { return false }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: payload.count,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: payload.count,
            flags: 0, blockBufferOut: &block) == noErr, let block else { return false }
        guard payload.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
            offsetIntoDestination: 0, dataLength: $0.count) }) == noErr else { return false }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var size = payload.count
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return false }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        output.enqueue(sample)
        started = true
        needsKeyframe = false
        return true
    }
}

struct MiniCastControls: View {
    @State private var viewer = MiniCastViewer.shared
    @State private var address = ""
    @State private var token = ""

    private var canConnect: Bool {
        CastStream.isPrivateHost(address.trimmingCharacters(in: .whitespacesAndNewlines))
            && !token.isEmpty && token.utf8.count <= 512
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("View a MiniCast Host", systemImage: "display.2").font(.headline)
            Text(viewer.status).font(.callout).foregroundStyle(.secondary)
            if viewer.active {
                HStack {
                    if viewer.canShowViewer {
                        Button("Show Viewer") { viewer.show() }
                    }
                    Button(viewer.canShowViewer ? "Disconnect" : "Cancel") { viewer.disconnect() }
                }
            } else {
                TextField("Host IP on your LAN or Tailscale", text: $address)
                    .accessibilityLabel("Host IP address")
                SecureField("MiniCast pairing token", text: $token)
                    .onSubmit { connect() }
                if !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !CastStream.isPrivateHost(address.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    Note("Enter the host’s private IPv4 address.")
                }
                if token.utf8.count > 512 {
                    Note("The token must be at most 512 bytes.")
                }
                Button("Connect (View Only)", action: connect).disabled(!canConnect)
            }
            Note("Use a trusted private network. MiniCast sends video and its token without encryption. Closing the viewer disconnects. Nook never sends input or files.")
        }
        .textFieldStyle(.roundedBorder)
        .onDisappear { token = "" }
    }

    private func connect() {
        guard canConnect else { return }
        viewer.connect(address: address, token: token)
        token = ""
    }
}
