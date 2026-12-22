// Springs, curves and values in motion. The spring is the closed-form one SwiftUI uses, so the same numbers move the same way.
@_exported import CoreGraphics
@_exported import Foundation
#if canImport(FoundationNetworking)
@_exported import FoundationNetworking
#endif
@_exported import Observation

nonisolated public protocol VectorArithmetic: AdditiveArithmetic {
    mutating func scale(by rhs: Double)
    var magnitudeSquared: Double { get }
}
nonisolated extension VectorArithmetic {
    public func scaled(by k: Double) -> Self { var c = self; c.scale(by: k); return c }
    public mutating func interpolate(towards other: Self, amount: Double) { self += (other - self).scaled(by: amount) }
}
nonisolated extension Double: VectorArithmetic { public mutating func scale(by k: Double) { self *= k }; public var magnitudeSquared: Double { self * self } }
nonisolated extension Float: VectorArithmetic { public mutating func scale(by k: Double) { self *= Float(k) }; public var magnitudeSquared: Double { Double(self * self) } }
nonisolated extension CGFloat: VectorArithmetic { public mutating func scale(by k: Double) { self *= CGFloat(k) }; public var magnitudeSquared: Double { Double(self * self) } }

nonisolated public struct EmptyAnimatableData: VectorArithmetic, Sendable {
    public init() {}
    public static var zero: Self { .init() }
    public static func + (a: Self, b: Self) -> Self { a }
    public static func - (a: Self, b: Self) -> Self { a }
    public mutating func scale(by rhs: Double) {}
    public var magnitudeSquared: Double { 0 }
}
nonisolated public struct AnimatablePair<A: VectorArithmetic, B: VectorArithmetic>: VectorArithmetic {
    public var first: A, second: B
    public init(_ a: A, _ b: B) { (first, second) = (a, b) }
    public static var zero: Self { .init(.zero, .zero) }
    public static func + (a: Self, b: Self) -> Self { .init(a.first + b.first, a.second + b.second) }
    public static func - (a: Self, b: Self) -> Self { .init(a.first - b.first, a.second - b.second) }
    public mutating func scale(by k: Double) { first.scale(by: k); second.scale(by: k) }
    public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}
nonisolated extension AnimatablePair: Sendable where A: Sendable, B: Sendable {}

nonisolated public protocol Animatable {
    associatedtype AnimatableData: VectorArithmetic = EmptyAnimatableData
    var animatableData: AnimatableData { get set }
}
nonisolated extension Animatable where AnimatableData == EmptyAnimatableData { public var animatableData: EmptyAnimatableData { get { .init() } set {} } }

nonisolated extension CGPoint: @retroactive AdditiveArithmetic, VectorArithmetic {
    public static func + (a: CGPoint, b: CGPoint) -> CGPoint { .init(x: a.x + b.x, y: a.y + b.y) }
    public static func - (a: CGPoint, b: CGPoint) -> CGPoint { .init(x: a.x - b.x, y: a.y - b.y) }
    public mutating func scale(by k: Double) { x *= k; y *= k }
    public var magnitudeSquared: Double { x * x + y * y }
}
nonisolated extension CGSize: @retroactive AdditiveArithmetic, VectorArithmetic {
    public static func + (a: CGSize, b: CGSize) -> CGSize { .init(width: a.width + b.width, height: a.height + b.height) }
    public static func - (a: CGSize, b: CGSize) -> CGSize { .init(width: a.width - b.width, height: a.height - b.height) }
    public mutating func scale(by k: Double) { width *= k; height *= k }
    public var magnitudeSquared: Double { width * width + height * height }
}

nonisolated public struct Spring: Hashable, Sendable {
    public var mass: Double, stiffness: Double, damping: Double
    public init(mass: Double = 1, stiffness: Double, damping: Double, allowOverDamping: Bool = false) { (self.mass, self.stiffness, self.damping) = (mass, stiffness, damping) }
    public init(duration: Double = 0.5, bounce: Double = 0) {
        let w = 2 * Double.pi / max(duration, 1e-4), ratio = bounce >= 0 ? 1 - min(bounce, 1) : 1 / (1 + max(bounce, -0.999))
        self.init(stiffness: w * w, damping: 2 * ratio * w)
    }
    public init(response: Double, dampingRatio: Double) { let w = 2 * Double.pi / max(response, 1e-4); self.init(stiffness: w * w, damping: 2 * dampingRatio * w) }
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { .init(duration: duration, bounce: extraBounce) }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { .init(duration: duration, bounce: 0.15 + extraBounce) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { .init(duration: duration, bounce: 0.3 + extraBounce) }
    public static var smooth: Spring { smooth() }
    public static var snappy: Spring { snappy() }
    public static var bouncy: Spring { bouncy() }

    var omega: Double { (stiffness / mass).squareRoot() }
    public var dampingRatio: Double { damping / (2 * (stiffness * mass).squareRoot()) }
    public var duration: Double { 2 * .pi / omega }
    public var response: Double { duration }
    public var bounce: Double { let z = dampingRatio; return z <= 1 ? 1 - z : 1 / z - 1 }

    /// What is left of the distance, and how much of a starting speed shows, at a time; with their rates.
    func parts(_ t: Double) -> (a: Double, b: Double, da: Double, db: Double) {
        let w = omega, z = dampingRatio
        if abs(z - 1) < 1e-4 {
            let e = exp(-w * t)
            return (e * (1 + w * t), e * t, -w * w * t * e, e * (1 - w * t))
        } else if z < 1 {
            let d = w * (1 - z * z).squareRoot(), e = exp(-z * w * t), s = sin(d * t), c = cos(d * t), k = z * w
            return (e * (c + k / d * s), e * s / d, -e * s * (d + k * k / d), e * (c - k / d * s))
        }
        let r = w * (z * z - 1).squareRoot(), p = -z * w + r, q = -z * w - r, ep = exp(p * t), eq = exp(q * t)
        return ((p * eq - q * ep) / (p - q), (ep - eq) / (p - q), p * q * (eq - ep) / (p - q), (p * ep - q * eq) / (p - q))
    }
    public func value<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let k = parts(time)
        return target - target.scaled(by: k.a) + initialVelocity.scaled(by: k.b)
    }
    public func velocity<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let k = parts(time)
        return initialVelocity.scaled(by: k.db) - target.scaled(by: k.da)
    }
    public var settlingDuration: Double { settling(0.001) }
    func settling(_ epsilon: Double) -> Double {
        let z = dampingRatio, w = omega
        if z < 0.999 { return min(12, -log(epsilon * (1 - z * z).squareRoot()) / (z * w)) }
        var t = duration * 0.5
        while abs(parts(t).a) > epsilon, t < 12 { t += duration * 0.1 }
        return t
    }
    public func settlingDuration<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, epsilon: Double) -> Double { settling(epsilon) }
}

nonisolated public struct UnitCurve: Hashable, Sendable {
    var x1: Double, y1: Double, x2: Double, y2: Double
    public static func bezier(startControlPoint a: UnitPoint, endControlPoint b: UnitPoint) -> UnitCurve { .init(x1: a.x, y1: a.y, x2: b.x, y2: b.y) }
    public static let linear = UnitCurve(x1: 0, y1: 0, x2: 1, y2: 1), easeIn = UnitCurve(x1: 0.42, y1: 0, x2: 1, y2: 1)
    public static let easeOut = UnitCurve(x1: 0, y1: 0, x2: 0.58, y2: 1), easeInOut = UnitCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
    public func value(at x: Double) -> Double {
        if x <= 0 { return 0 }; if x >= 1 { return 1 }
        func at(_ t: Double, _ a: Double, _ b: Double) -> Double { let u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t }
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<22 { let v = at(t, x1, x2); if abs(v - x) < 1e-6 { break }; if v < x { low = t } else { high = t }; t = (low + high) / 2 }
        return at(t, y1, y2)
    }
}

nonisolated public struct Animation: Hashable, Sendable {
    enum Kind: Hashable { case spring(Spring), curve(UnitCurve, Double) }
    var kind: Kind
    var delay = 0.0, speed = 1.0
    /// How many times it runs; nil is for ever.
    var count: Int? = 1
    var reverses = false

    public static func spring(duration: Double = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation { .init(kind: .spring(Spring(duration: duration, bounce: bounce))) }
    public static func spring(response: Double, dampingFraction: Double = 0.825, blendDuration: Double = 0) -> Animation { .init(kind: .spring(Spring(response: response, dampingRatio: dampingFraction))) }
    public static func spring(_ s: Spring, blendDuration: Double = 0) -> Animation { .init(kind: .spring(s)) }
    public static var spring: Animation { spring(duration: 0.5) }
    public static func interactiveSpring(response: Double = 0.15, dampingFraction: Double = 0.86, blendDuration: Double = 0.25) -> Animation { spring(response: response, dampingFraction: dampingFraction) }
    public static func interactiveSpring(duration: Double = 0.15, extraBounce: Double = 0, blendDuration: Double = 0.25) -> Animation { spring(duration: duration, bounce: 0.14 + extraBounce) }
    public static func interpolatingSpring(mass: Double = 1, stiffness: Double, damping: Double, initialVelocity: Double = 0) -> Animation { .init(kind: .spring(Spring(mass: mass, stiffness: stiffness, damping: damping))) }
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: extraBounce) }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: 0.15 + extraBounce) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: 0.3 + extraBounce) }
    public static var smooth: Animation { smooth() }
    public static var snappy: Animation { snappy() }
    public static var bouncy: Animation { bouncy() }
    public static var `default`: Animation { spring(duration: 0.5, bounce: 0) }
    static func curve(_ c: UnitCurve, _ d: Double) -> Animation { .init(kind: .curve(c, max(d, 1e-4))) }
    public static func timingCurve(_ a: Double, _ b: Double, _ c: Double, _ d: Double, duration: Double = 0.35) -> Animation { curve(.init(x1: a, y1: b, x2: c, y2: d), duration) }
    public static func timingCurve(_ c: UnitCurve, duration: Double) -> Animation { curve(c, duration) }
    public static func linear(duration: Double = 0.35) -> Animation { curve(.linear, duration) }
    public static func easeIn(duration: Double = 0.35) -> Animation { curve(.easeIn, duration) }
    public static func easeOut(duration: Double = 0.35) -> Animation { curve(.easeOut, duration) }
    public static func easeInOut(duration: Double = 0.35) -> Animation { curve(.easeInOut, duration) }
    public static var linear: Animation { linear() }
    public static var easeIn: Animation { easeIn() }
    public static var easeOut: Animation { easeOut() }
    public static var easeInOut: Animation { easeInOut() }
    public func delay(_ d: Double) -> Animation { var c = self; c.delay += d; return c }
    public func speed(_ s: Double) -> Animation { var c = self; c.speed *= s; return c }
    public func repeatCount(_ n: Int, autoreverses: Bool = true) -> Animation { var c = self; (c.count, c.reverses) = (n, autoreverses); return c }
    public func repeatForever(autoreverses: Bool = true) -> Animation { var c = self; (c.count, c.reverses) = (nil, autoreverses); return c }

    var length: Double { switch kind { case .spring(let s): s.settlingDuration; case .curve(_, let d): d } }
    /// When it is over, counted from when it was set off.
    var total: Double { count.map { delay + length / speed * Double($0) } ?? .infinity }
}

/// A value that may be on its way somewhere. Sent somewhere new while moving, it keeps its place and its speed.
nonisolated struct Moving<V: VectorArithmetic> {
    private(set) var target: V
    private var from: V, push: V = .zero, animation: Animation?, began = 0.0
    init(_ v: V) { (target, from) = (v, v) }
    var isMoving: Bool { animation != nil }

    mutating func value(_ now: Double) -> V {
        guard let a = animation else { return target }
        let t = now - began
        if t >= a.total { animation = nil; push = .zero; return a.reverses && (a.count ?? 1) % 2 == 0 ? from : target }
        return at(a, t)
    }
    private func at(_ a: Animation, _ raw: Double) -> V {
        var t = max(0, raw - a.delay) * a.speed
        let length = a.length
        var back = false
        if a.count != 1 { let lap = Int(t / length); t -= Double(lap) * length; back = a.reverses && lap % 2 == 1 }
        let way = target - from
        switch a.kind {
        case .spring(let s):
            if back { return target - s.value(target: way, time: t) }
            return from + s.value(target: way, initialVelocity: push, time: t)
        case .curve(let c, let d):
            let p = c.value(at: t / d)
            return from + way.scaled(by: back ? 1 - p : p)
        }
    }
    private func speed(_ now: Double) -> V {
        guard let a = animation, a.count == 1, case .spring(let s) = a.kind else { return .zero }
        let t = (now - began - a.delay) * a.speed
        return t <= 0 ? push : s.velocity(target: target - from, initialVelocity: push, time: t).scaled(by: a.speed)
    }
    mutating func go(_ to: V, _ a: Animation?, _ now: Double) {
        guard to != target else { return }
        guard let a else { return jump(to) }
        let here = value(now), v = speed(now)
        (from, push, target, animation, began) = (here, v, to, a, now)
        if case .curve = a.kind { push = .zero }
    }
    /// Starts at one value on the way to where it belongs.
    mutating func arrive(from v: V, _ a: Animation, _ now: Double) { (from, push, animation, began) = (v, .zero, a, now) }
    mutating func jump(_ to: V) { (target, from, push, animation) = (to, to, .zero, nil) }
}

nonisolated public struct Transaction {
    public var animation: Animation?
    public var disablesAnimations = false
    public var isContinuous = false
    var completions: [() -> Void] = []
    public init() {}
    public init(animation: Animation?) { self.animation = animation }
    nonisolated(unsafe) static var current = Transaction()
}

public enum AnimationCompletionCriteria { case logicallyComplete, removed }

@discardableResult nonisolated public func withTransaction<R>(_ t: Transaction, _ body: () throws -> R) rethrows -> R {
    let was = Transaction.current
    Transaction.current = t
    defer { Transaction.current = was }
    return try body()
}
@discardableResult nonisolated public func withAnimation<R>(_ a: Animation? = .default, _ body: () throws -> R) rethrows -> R {
    var t = Transaction.current
    t.animation = a
    return try withTransaction(t, body)
}
@discardableResult public func withAnimation<R>(_ a: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete, _ body: () throws -> R, completion: @escaping @MainActor () -> Void) rethrows -> R {
    let r = try withAnimation(a, body)
    DispatchQueue.main.asyncAfter(deadline: .now() + (a.map { min($0.total, 10) } ?? 0)) { MainActor.assumeIsolated { completion() } }
    return r
}
