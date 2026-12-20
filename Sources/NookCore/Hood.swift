import CoreGraphics
import Foundation

/// The notch's outline as it opens: the camera housing at rest, then a hood that widens along the
/// screen edge and drops. One progress value drives both, width a little ahead of depth, so it
/// pours out of the camera instead of scaling up.
public struct Hood: Equatable, Sendable {
    public var width: CGFloat
    public var height: CGFloat
    /// The outward curve where the sides meet the screen edge.
    public var flare: CGFloat
    public var radius: CGFloat
    /// How far the middle of the foot hangs below its corners, like a drop about to let go.
    public var sag: CGFloat

    public init(width: CGFloat, height: CGFloat, flare: CGFloat, radius: CGFloat, sag: CGFloat = 0) {
        (self.width, self.height, self.flare, self.radius, self.sag) = (width, height, flare, radius, sag)
    }

    /// Pour runs down out of the camera, heavy in the middle, and levels off. Bloom grows every
    /// way at once.
    public enum Opening: String, CaseIterable, Sendable { case pour, bloom }

    /// `rest`: the camera (or the camera and its wings). `open`: the page's size.
    /// Progress may overshoot 1 on a soft landing; only depth follows it past the end.
    /// `gather` is for closing: at 1 the width draws in together with the depth. Left to lead, as it does
    /// while opening, it would end as a long strip along the menu bar.
    /// `restSag`: how far the middle of what it grows out of already bends down (the island's dip), easing out as it opens.
    public static func at(_ progress: CGFloat, rest: CGSize, open: CGSize, opening: Opening = .pour, gather: CGFloat = 0, restSag: CGFloat = 0) -> Hood {
        let p = max(0, progress), c = min(1, p)
        let pours = opening == .pour
        let fall = pours ? c * c * (3 - 2 * c) * 0.55 + c * 0.45 : c, lead = pours ? 1 - pow(1 - c, 2.2) : c
        let spread = lead + (fall - lead) * min(1, max(0, gather))
        let drop = fall + (p - c)
        let width = rest.width + (open.width - rest.width) * spread
        let height = max(1, rest.height + (open.height - rest.height) * drop)
        let radius = min(10 + 22 * spread, height * 0.5, width * 0.5)
        let sag = (pours ? min(34, max(0, open.height - rest.height) * 0.18) * pow(sin(.pi * c), 1.5) : 0) + restSag * (1 - c)
        return Hood(width: width, height: height, flare: min(6 + 8 * spread, height * 0.4), radius: radius, sag: sag)
    }

    /// Content arrives once there is room for it, and is gone before the hood closes over it.
    /// With Pour, parts come into focus one after another (`order`); all are there at 1.
    public static func contentOpacity(_ progress: CGFloat, order: Int = 0, opening: Opening = .pour) -> CGFloat {
        let start = opening == .pour ? 0.46 + 0.07 * CGFloat(min(max(order, 0), 3)) : 0.5
        let t = min(1, max(0, (progress - start) / 0.33))
        return t * t * (3 - 2 * t)
    }
}

/// Where two-finger and pointer travel lands on a dial of stops, with a flick carried through.
public enum DialScale {
    /// Minutes: fine at the short end, coarse at the long one.
    public static let minutes: [Int] = Array(1...10) + Array(stride(from: 15, through: 60, by: 5)) + Array(stride(from: 75, through: 180, by: 15))

    /// The marks that carry a number. Past an hour every stop is a quarter, so only the halves do;
    /// more than that and the numbers run into each other.
    public static func labelled(_ minutes: Int) -> Bool { minutes < 60 ? minutes == 5 || minutes % 15 == 0 : minutes % 30 == 0 }

    public static func index(of minutes: Int) -> Int {
        self.minutes.enumerated().min { abs($0.element - minutes) < abs($1.element - minutes) }!.offset
    }

    /// Past either end it gives a little, then stops giving.
    public static func rubber(_ position: CGFloat, count: Int = minutes.count) -> CGFloat {
        let top = CGFloat(max(0, count - 1))
        func give(_ over: CGFloat) -> CGFloat { 1.6 * tanh(over / 3.2) }
        if position < 0 { return -give(-position) }
        return position > top ? top + give(position - top) : position
    }

    /// `velocity` in stops per second. Returns the stop the flick would coast to.
    public static func landing(_ position: CGFloat, velocity: CGFloat, count: Int = minutes.count) -> Int {
        let coast = velocity / 1000 * 0.994 / (1 - 0.994)
        return min(max(Int((position + coast).rounded()), 0), max(0, count - 1))
    }
}
