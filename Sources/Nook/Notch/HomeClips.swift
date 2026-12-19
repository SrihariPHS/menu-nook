import AppKit
import NookCore
import SwiftUI

/// What you copied, newest first, on a small wheel. Two fingers up or down roll through it, and
/// a click copies the one you stopped on (or stopping does, if you chose that in Settings).
struct ClipZone: View {
    let tool: ClipboardTool
    @AppStorage(Pref.clipboardFlip) private var flipCopies = false
    @State private var position: CGFloat = 0
    @State private var target = 0
    /// The clip that is on the clipboard now, as far as this tile knows.
    @State private var onBoard: UUID?
    @State private var copied = false
    /// What scrolling took off the clipboard, to put back if you didn't mean it.
    @State private var replaced: UUID?
    @State private var over = false
    @State private var resting: DispatchWorkItem?
    @State private var thanks: DispatchWorkItem?

    private var clips: [Clip] { tool.history.clips }
    private static let row: CGFloat = 25

    var body: some View {
        let clips = clips
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(copied ? "Copied" : "Clipboard").lineLimit(1).fixedSize().contentTransition(.opacity)
                if copied { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).transition(.blurFade) }
                Spacer(minLength: 0)
                if copied, replaced != nil {
                    Button("Undo") { undo() }.buttonStyle(SoftPress(scale: 0.9)).foregroundStyle(.white).transition(.blurFade)
                        .help("Put back what was on the clipboard")
                } else if clips.count > 1, over || target > 0 {
                    Text("\(min(target, clips.count - 1) + 1) of \(clips.count)").monospacedDigit().lineLimit(1).transition(.opacity)
                }
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 12).padding(.top, 10)
            .contentShape(.rect)
            .onTapGesture { AppModel.shared.notch.activate("clipboard") }
            if clips.isEmpty {
                Text("Nothing copied yet").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(maxHeight: .infinity)
            } else {
                ClipWheel(clips: clips, row: Self.row, position: position)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { copy(min(target, clips.count - 1)) }
                    .contextMenu { if clips.indices.contains(target) { ClipMenu(clip: clips[target], tool: tool) } }
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rounded(18)
        .well(radius: 18, lit: over)
        .overlay { ScrollCatcher(sideways: false) { scrolled($0) } }
        .notchHover { over = $0; AppModel.shared.notch.keyTile = $0 ? "home.clipboard" : nil }
        .animation(Motion.hover, value: over)
        .animation(Motion.hover, value: copied)
        .pageKeys("home.clipboard", move: { roll(to: target + $0); settleSoon(0.45) }, enter: { copy(target); return true })
        .onAppear { tool.check(); onBoard = clips.first?.id }
        .onChange(of: clips.first?.id) { _, first in
            // Something new was copied: back to the top, where it is.
            resting?.cancel()
            onBoard = first
            withAnimation(Motion.page) { position = 0 }
            target = 0
        }
        .accessibilityElement()
        .accessibilityLabel("Clipboard")
        .accessibilityValue(clips.indices.contains(target) ? clips[target].title : "Empty")
        .accessibilityAdjustableAction { roll(to: target + ($0 == .increment ? 1 : -1)) }
        .accessibilityAction { copy(target) }
        .help("Scroll to look through what you copied. Click to copy it again.")
    }

    private func scrolled(_ e: NSEvent) {
        guard !clips.isEmpty else { return }
        guard e.hasPreciseScrollingDeltas else {
            roll(to: target - Int(e.scrollingDeltaY.rounded(.awayFromZero).clamped(-1, 1)))
            return settleSoon(0.45)
        }
        if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            let new = DialScale.rubber(position - e.scrollingDeltaY / (Self.row * 1.5), count: clips.count)
            // Eased rather than set, so a fast flick rolls instead of jumping from row to row.
            withAnimation(Motion.moves ? .interactiveSpring(duration: 0.14, extraBounce: 0) : nil) { position = new }
            mark(Int(new.rounded()))
        }
        settleSoon(e.momentumPhase == .ended || e.phase == .cancelled ? 0.02 : 0.12)
    }

    private func mark(_ i: Int) {
        let i = min(max(i, 0), clips.count - 1)
        guard i != target else { return }
        target = i
        Haptic.tick(major: false)
    }

    private func roll(to i: Int) {
        guard !clips.isEmpty else { return }
        mark(i)
        withAnimation(Motion.spring(0.34, bounce: 0.12)) { position = CGFloat(target) }
    }

    /// Finds a row once the fingers let go, then copies it if you stay there a moment.
    private func settleSoon(_ delay: Double) {
        resting?.cancel()
        let work = DispatchWorkItem {
            roll(to: target)
            guard flipCopies, clips.indices.contains(target), clips[target].id != onBoard else { return }
            let stay = DispatchWorkItem { let was = onBoard; copy(target); replaced = was }
            resting = stay
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: stay)
        }
        resting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func copy(_ i: Int) {
        guard clips.indices.contains(i) else { return }
        // The list keeps its order, or the row you stopped on would jump away from under you.
        tool.put(clips[i])
        replaced = nil
        onBoard = clips[i].id
        Haptic.tick(major: true)
        copied = true
        thanks?.cancel()
        let work = DispatchWorkItem { copied = false; replaced = nil }
        thanks = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func undo() {
        guard let i = clips.firstIndex(where: { $0.id == replaced }) else { return }
        resting?.cancel()
        roll(to: i)
        copy(i)
    }
}

/// Only the rows you can see are built, so a long history costs no more than a short one.
private struct ClipWheel: View, Animatable {
    let clips: [Clip]
    let row: CGFloat
    var position: CGFloat
    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let centre = Int(position.rounded())
        ZStack(alignment: .top) {
            ForEach(((centre - 1)...(centre + 9)).filter(clips.indices.contains), id: \.self) { i in
                let d = CGFloat(i) - position, near = max(0, 1 - abs(d))
                let clip = clips[i]
                HStack(spacing: 8) {
                    AppIcon(bundle: clip.bundle).frame(width: 16, height: 16)
                    Text(clip.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if clip.text == nil || clip.isLink { Image(systemName: clip.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6)) }
                }
                .padding(.horizontal, 12).frame(height: row)
                // The one you are on sits under the heading, the older ones wait below it.
                .opacity(d < 0 ? Double(max(0, 1 + d * 1.7)) : Double(0.34 + 0.66 * near))
                .scaleEffect(Motion.moves ? 0.93 + 0.07 * near : 1, anchor: .leading)
                .offset(y: d * row + 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transaction { $0.animation = nil }
    }
}

private extension CGFloat {
    func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(high, Swift.max(low, self)) }
}
