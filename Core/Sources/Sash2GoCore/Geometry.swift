import Foundation

public struct Spot: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func + (a: Spot, b: Spot) -> Spot { Spot(a.x + b.x, a.y + b.y) }
    public static func - (a: Spot, b: Spot) -> Spot { Spot(a.x - b.x, a.y - b.y) }
    public static func * (a: Spot, k: Double) -> Spot { Spot(a.x * k, a.y * k) }
    public var length: Double { hypot(x, y) }
    public func turned(by angle: Double) -> Spot { Spot(x * cos(angle) - y * sin(angle), x * sin(angle) + y * cos(angle)) }
}

/// Turns the metres that the phone walked into places on the plan.
///
/// The camera knows how the phone moved, but not where on the plan it started or which way that was. Two taps
/// tell: "I am here", a few metres of walking, "and now I am here". Later taps correct the drift. After a scan
/// no taps are needed, because the plan was made from the same metres.
public struct Alignment: Sendable {
    private struct Anchor { let walked: Spot; let plan: Spot }
    public enum Answer: Sendable { case first, tooClose, doesNotFit, ready }

    public static let minimumWalk = 2.5
    /// Pixels of the plan per metre. Found by walking if nobody measured it.
    public private(set) var pixelsPerMetre: Double?
    public private(set) var foundScale = false
    public private(set) var isReady = false
    public var isStarted: Bool { !anchors.isEmpty }
    private var anchors: [Anchor] = []
    private var angle = 0.0
    private var baseline = 0.0

    public init(scale: Double?) { pixelsPerMetre = scale }

    /// For a plan that was just scanned.
    public init(_ drawing: Drawing) {
        pixelsPerMetre = drawing.scale
        angle = drawing.angle
        anchors = [Anchor(walked: Spot(0, 0), plan: drawing.place(Spot(0, 0)))]
        isReady = true
    }

    /// The phone is at `plan` now, after walking to `walked`.
    public mutating func here(walked: Spot, plan: Spot) -> Answer {
        guard let from = anchors.last(where: { (walked - $0.walked).length >= Self.minimumWalk }) else {
            if isStarted && !isReady { return .tooClose }
            anchors.append(Anchor(walked: walked, plan: plan))
            return isReady ? .ready : .first
        }
        let w = walked - from.walked, p = plan - from.plan
        if p.length < 1 { return .doesNotFit }
        let measured = p.length / w.length
        if let known = pixelsPerMetre, !foundScale, abs(measured / known - 1) > 0.35 { return .doesNotFit }
        // The longer the walk, the less it matters that a tap is a bit off.
        if pixelsPerMetre == nil || (foundScale && w.length > baseline) {
            pixelsPerMetre = measured
            foundScale = true
            baseline = w.length
        }
        angle = atan2(w.x * p.y - w.y * p.x, w.x * p.x + w.y * p.y)
        anchors.append(Anchor(walked: walked, plan: plan))
        if anchors.count > 5 { anchors.removeFirst() }
        isReady = true
        return .ready
    }

    public func toPlan(_ walked: Spot) -> Spot? {
        guard isReady, let scale = pixelsPerMetre, let last = anchors.last else { return nil }
        return last.plan + (walked - last.walked).turned(by: angle) * scale
    }

    /// The camera lost track and counts from somewhere else now. The scale stays.
    public mutating func restart() {
        anchors = []
        isReady = false
    }
}

/// Where the phone was at a time, to place what it measured while it was moving.
public struct Trail: Sendable {
    private var steps: [(at: TimeInterval, spot: Spot)] = []
    private let keep: TimeInterval
    private static let slack = 0.5

    public init(keep: TimeInterval = 60) { self.keep = keep }

    public mutating func add(at time: TimeInterval, _ spot: Spot) {
        steps.append((time, spot))
        if let fresh = steps.firstIndex(where: { time - $0.at <= keep }), fresh > 0 { steps.removeFirst(fresh) }
    }

    public mutating func clear() { steps = [] }

    /// Nil when nothing is known within half a second of that time.
    public func at(_ time: TimeInterval) -> Spot? {
        guard let after = steps.firstIndex(where: { $0.at >= time }) else {
            return steps.last.flatMap { time - $0.at <= Self.slack ? $0.spot : nil }
        }
        let b = steps[after]
        if after == 0 { return b.at - time <= Self.slack ? b.spot : nil }
        let a = steps[after - 1]
        if b.at - a.at > 4 * Self.slack {
            return time - a.at <= Self.slack ? a.spot : b.at - time <= Self.slack ? b.spot : nil
        }
        let share = b.at == a.at ? 1 : (time - a.at) / (b.at - a.at)
        return a.spot + (b.spot - a.spot) * share
    }
}
