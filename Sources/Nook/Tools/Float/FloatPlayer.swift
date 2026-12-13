import AVFoundation
import AVKit
import NookCore

/// The native side of a floating video: files and direct streams (mp4, mov, m3u8) in AVPlayer,
/// decoded on the media engine (the most frugal way a Mac plays video).
///
/// Subtitles: a .srt/.vtt file is read into cues, and the player wakes Nook only at the moments
/// a line appears or goes (boundary observers, not a ticking timer). Subtitles built into the
/// file come through AVPlayerItemLegibleOutput, which pushes each new line.
final class FloatPlayer {
    let view = AVPlayerView()
    let player: AVPlayer
    var onCue: ((String) -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    /// Play state, sent only while Nook's controls are showing (`watch(true)`).
    var onState: ((VideoStatus) -> Void)?
    var onError: ((String?) -> Void)?
    private var tick: Any?
    private var playWatch: NSKeyValueObservation?
    private var cues: [Cue] = []
    private var boundary: Any?
    private var seekWatch: NSObjectProtocol?
    private let legible = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
    private let relay = LegibleRelay()
    private var sizeWatch: NSKeyValueObservation?
    private var statusWatch: NSKeyValueObservation?
    private var endWatch: NSObjectProtocol?
    private var failureWatch: NSObjectProtocol?
    private var subtitleLoad: Task<Void, Never>?
    private var selectionLoad: Task<Void, Never>?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var subtitleSource: FloatSubSource = .nook
    private var reportedError: String?
    private var playbackError: String?

    init(url: URL) {
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        view.player = player
        view.controlsStyle = .none // Nook draws its own
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = false
        view.videoGravity = .resizeAspect
        relay.onText = { [weak self] text in
            guard let self, self.subtitleSource == .nook, self.cues.isEmpty else { return }
            self.onCue?(text)
        }
        legible.setDelegate(relay, queue: .main)
        legible.suppressesPlayerRendering = true
        item.add(legible)
        sizeWatch = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.itemChanged() }
        }
        statusWatch = item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.itemChanged() }
        }
        endWatch = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                           object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onCue?("")
                self?.post()
            }
        }
        failureWatch = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                               object: item, queue: .main) { [weak self] notification in
            let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated {
                self?.playbackError = message ?? "This video could not finish playing."
                self?.itemChanged()
            }
        }
        selectionLoad = Task { [weak self] in
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard let self, !Task.isCancelled else { return }
            self.subtitleGroup = group
            self.applySubtitleSource()
        }
        player.play()
    }

    private var reportedSize = CGSize.zero

    private func itemChanged() {
        guard let item = player.currentItem else { return }
        let size = item.presentationSize
        if size.width > 0, size.height > 0, size != reportedSize {
            reportedSize = size
            onVideoSize?(size)
        }
        var message = playbackError
        if item.status == .failed {
            message = item.error?.localizedDescription ?? "This video could not be loaded."
        }
        if message != reportedError {
            reportedError = message
            onError?(message)
        }
        post()
    }

    func setSubtitleSource(_ source: FloatSubSource) {
        subtitleSource = source
        applySubtitleSource()
    }

    private func applySubtitleSource() {
        legible.suppressesPlayerRendering = subtitleSource != .site
        if let item = player.currentItem, let group = subtitleGroup {
            if subtitleSource == .off, group.allowsEmptySelection {
                item.select(nil, in: group)
            } else if subtitleSource == .off || (subtitleSource == .nook && !cues.isEmpty) {
                item.selectMediaOptionAutomatically(in: group)
            } else if item.currentMediaSelection.selectedMediaOption(in: group) == nil {
                item.select(group.defaultOption ?? group.options.first, in: group)
            }
        }
        showCue()
    }

    /// Loads a subtitle file and wakes only at its line changes (and after you scrub).
    func load(subtitles url: URL) {
        subtitleLoad?.cancel()
        subtitleLoad = Task { [weak self] in
            let parsed = await Task.detached {
                let raw = (try? String(contentsOf: url, encoding: .utf8))
                    ?? (try? String(contentsOf: url, encoding: .isoLatin1)) ?? ""
                return Subtitles.parse(raw)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.replaceCues(parsed)
        }
    }

    private func replaceCues(_ parsed: [Cue]) {
        removeCueObservers()
        cues = parsed
        let times = Subtitles.boundaries(cues).filter(\.isFinite).map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 600)) }
        if !times.isEmpty {
            boundary = player.addBoundaryTimeObserver(forTimes: times, queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.showCue() }
            }
            seekWatch = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification,
                                                                object: player.currentItem, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showCue() }
            }
        }
        applySubtitleSource()
    }

    private func removeCueObservers() {
        if let boundary { player.removeTimeObserver(boundary) }
        boundary = nil
        if let seekWatch { NotificationCenter.default.removeObserver(seekWatch) }
        seekWatch = nil
    }

    private func showCue() {
        guard subtitleSource == .nook else { return }
        onCue?(Subtitles.text(at: player.currentTime().seconds + 0.01, in: cues))
    }

    func playPause() {
        if player.timeControlStatus == .paused {
            if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, player.currentTime().seconds >= d - 0.1 {
                seek(to: 0)
            }
            playbackError = nil
            player.play()
            DispatchQueue.main.async { [weak self] in self?.itemChanged() }
        } else {
            player.pause()
            schedulePost()
        }
    }

    func skip(_ seconds: Double) {
        let time = player.currentTime().seconds
        seek(to: (time.isFinite ? time : 0) + seconds)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, let item = player.currentItem else { return }
        let duration = item.duration.seconds
        let target = max(0, duration.isFinite ? min(seconds, duration) : seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            DispatchQueue.main.async {
                if self?.cues.isEmpty == false { self?.showCue() }
                self?.post()
            }
        }
    }

    func setRate(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        player.defaultRate = Float(rate)
        if player.timeControlStatus != .paused { player.rate = Float(rate) }
        schedulePost()
    }

    func toggleMute() {
        player.isMuted.toggle()
        schedulePost()
    }

    private func schedulePost() {
        DispatchQueue.main.async { [weak self] in self?.post() }
    }

    var watchingTime: Bool { tick != nil }
    var watchingPlayback: Bool { playWatch != nil }

    /// The small island needs play/pause events only. Subscribe to time while a timeline is visible.
    func watch(_ on: Bool, changesOnly: Bool = false) {
        guard watchingPlayback != on || watchingTime != (on && !changesOnly) else { return }
        if let tick { player.removeTimeObserver(tick) }
        tick = nil
        playWatch = nil
        guard on else { return }
        if !changesOnly {
            tick = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.post() }
            }
        }
        playWatch = player.observe(\.timeControlStatus) { [weak self] _, _ in
            DispatchQueue.main.async { self?.post() }
        }
        post()
    }

    private func post() {
        guard watchingPlayback, let item = player.currentItem else { return }
        let duration = item.duration.seconds
        let time = player.currentTime().seconds
        onState?(VideoStatus(time: time.isFinite ? time : 0, duration: duration.isFinite && duration > 0 ? duration : nil,
                             paused: player.timeControlStatus == .paused, rate: Double(player.defaultRate), muted: player.isMuted))
    }

    func tearDown() {
        watch(false)
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        removeCueObservers()
        if let endWatch { NotificationCenter.default.removeObserver(endWatch) }
        endWatch = nil
        if let failureWatch { NotificationCenter.default.removeObserver(failureWatch) }
        failureWatch = nil
        sizeWatch = nil
        statusWatch = nil
        selectionLoad?.cancel()
        subtitleLoad?.cancel()
        relay.onText = nil
        legible.setDelegate(nil, queue: nil)
        player.currentItem?.remove(legible)
        view.player = nil
        player.replaceCurrentItem(with: nil)
    }
}

/// Receives subtitle lines built into a file (AVFoundation calls it on the main queue, as asked).
private nonisolated final class LegibleRelay: NSObject, AVPlayerItemLegibleOutputPushDelegate {
    nonisolated(unsafe) var onText: (@MainActor (String) -> Void)?
    func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers: [Any], forItemTime itemTime: CMTime) {
        let text = strings.map(\.string).joined(separator: "\n")
        MainActor.assumeIsolated { onText?(text) }
    }
}
