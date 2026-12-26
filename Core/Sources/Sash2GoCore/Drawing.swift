import Foundation

/// A wall on the plan, in pixels. The names are those of Sashinator.
public struct Wall: Codable, Equatable, Sendable {
    public var x1, y1, x2, y2: Double
    public var material: String
    public init(_ a: Spot, _ b: Spot, material: String) {
        (x1, y1, x2, y2) = (a.x, a.y, b.x, b.y)
        self.material = material
    }
}

/// A wall, door, window or opening seen from above, in the metres of the camera.
public struct Side: Equatable, Sendable {
    public enum Kind: String, Sendable { case wall, door, window, opening }
    public var kind: Kind
    public var from: Spot
    public var to: Spot
    public init(_ kind: Kind, _ from: Spot, _ to: Spot) { self.kind = kind; self.from = from; self.to = to }

    /// `middle` and `along` are on the floor: the x and z of the camera's world.
    public init(_ kind: Kind, middle: Spot, along: Spot, width: Double) {
        let half = along * (width / 2 / max(along.length, 1e-9))
        self.init(kind, middle - half, middle + half)
    }
}

/// A floor plan made from a scan. Its walls are straight on the page, whichever way the phone was held at the start.
public struct Drawing: Equatable, Sendable {
    public let walls: [Wall]
    public let width: Double
    public let height: Double
    /// Pixels per metre.
    public let scale: Double
    /// How far the scan was turned to make it straight.
    public let angle: Double
    private let corner: Spot
    private static let margin = 50.0
    private static let longest = 1500.0

    /// Nil when there are no walls.
    public init?(_ sides: [Side]) {
        let good = sides.filter { side in
            [side.from.x, side.from.y, side.to.x, side.to.y].allSatisfy(\.isFinite) && (side.to - side.from).length > 0.05
        }
        let walls = good.filter { $0.kind == .wall }
        guard !walls.isEmpty else { return nil }
        // Walls at right angles count together: four times the angle is the same for all of them.
        var sum = Spot(0, 0)
        for wall in walls {
            let line = wall.to - wall.from, four = 4 * atan2(line.y, line.x)
            sum = sum + Spot(cos(four), sin(four)) * line.length
        }
        let angle = -atan2(sum.y, sum.x) / 4
        let ends = good.filter { $0.kind != .opening }.flatMap { [$0.from.turned(by: angle), $0.to.turned(by: angle)] }
        let corner = Spot(ends.map(\.x).min()!, ends.map(\.y).min()!)
        let size = Spot(ends.map(\.x).max()!, ends.map(\.y).max()!) - corner
        self.angle = angle
        self.corner = corner
        scale = Self.longest / max(size.x, size.y, 1)
        width = (size.x * scale + 2 * Self.margin).rounded()
        height = (size.y * scale + 2 * Self.margin).rounded()

        let holes = good.filter { $0.kind != .wall }
        var lines: [(Side, String)] = walls.flatMap { wall in Self.cut(wall, by: holes).map { ($0, "drywall") } }
        lines += holes.filter { $0.kind != .opening }.map { ($0, $0.kind.rawValue) }
        let (scale, margin) = (self.scale, Self.margin)
        self.walls = lines.map { side, material in
            func put(_ spot: Spot) -> Spot {
                let p = (spot.turned(by: angle) - corner) * scale + Spot(margin, margin)
                return Spot((p.x * 10).rounded() / 10, (p.y * 10).rounded() / 10)
            }
            return Wall(put(side.from), put(side.to), material: material)
        }
    }

    /// Where a place in the room is on the plan.
    public func place(_ spot: Spot) -> Spot { (spot.turned(by: angle) - corner) * scale + Spot(Self.margin, Self.margin) }

    /// Metres.
    public var size: Spot { Spot(width - 2 * Self.margin, height - 2 * Self.margin) * (1 / scale) }

    /// What is left of a wall without its doors, windows and openings.
    static func cut(_ wall: Side, by holes: [Side]) -> [Side] {
        let line = wall.to - wall.from, length = line.length, u = line * (1 / length)
        var gaps: [(Double, Double)] = []
        for hole in holes {
            let h = hole.to - hole.from
            // In this wall: the same direction, and at most 30 cm away from it.
            guard abs(u.x * h.y - u.y * h.x) < 0.1 * h.length else { continue }
            let from = hole.from - wall.from, to = hole.to - wall.from
            guard abs(u.x * from.y - u.y * from.x) < 0.3 else { continue }
            let a = from.x * u.x + from.y * u.y, b = to.x * u.x + to.y * u.y
            if max(a, b) > 0 && min(a, b) < length { gaps.append((max(min(a, b), 0), min(max(a, b), length))) }
        }
        var parts: [Side] = [], at = 0.0
        for (start, end) in gaps.sorted(by: { $0.0 < $1.0 }) + [(length, length)] {
            if start - at > 0.05 { parts.append(Side(.wall, wall.from + u * at, wall.from + u * start)) }
            at = max(at, end)
        }
        return parts
    }
}
