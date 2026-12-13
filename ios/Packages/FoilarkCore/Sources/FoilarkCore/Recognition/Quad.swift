// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct Pt: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static func + (left: Pt, right: Pt) -> Pt { Pt(left.x + right.x, left.y + right.y) }
    public static func - (left: Pt, right: Pt) -> Pt { Pt(left.x - right.x, left.y - right.y) }
    public static func * (point: Pt, factor: Double) -> Pt { Pt(point.x * factor, point.y * factor) }
    public static func / (point: Pt, divisor: Double) -> Pt { Pt(point.x / divisor, point.y / divisor) }

    public func dot(_ other: Pt) -> Double { x * other.x + y * other.y }
    public func norm() -> Double { hypot(x, y) }
}

public let cardAspect = 63.0 / 88.0

/// Four image points, clockwise from the top left after ordering.
public struct Quad: Equatable, Sendable {
    public let points: [Pt]

    public init(_ first: Pt, _ second: Pt, _ third: Pt, _ fourth: Pt) {
        points = [first, second, third, fourth]
    }

    public init?(points: [Pt]) {
        guard points.count == 4 else { return nil }
        self.points = points
    }

    public subscript(_ index: Int) -> Pt { points[index] }

    public func mean() -> Pt { points.reduce(Pt(0, 0), +) / 4 }

    public func scaled(_ factor: Double) -> Quad {
        Quad(self[0] * factor, self[1] * factor, self[2] * factor, self[3] * factor)
    }

    /// Rotates the corner list so corner k comes first.
    public func roll(_ k: Int) -> Quad {
        let start = (k % 4 + 4) % 4
        return Quad(self[start], self[(start + 1) % 4], self[(start + 2) % 4], self[(start + 3) % 4])
    }

    public func widthHeight() -> (width: Double, height: Double) {
        let width = ((self[1] - self[0]).norm() + (self[2] - self[3]).norm()) / 2
        let height = ((self[3] - self[0]).norm() + (self[2] - self[1]).norm()) / 2
        return (width, height)
    }

    public func looksLikeCard(maxAspectFactor: Double = 1.5, maxAngleDeviation: Double = 35) -> Bool {
        let edges = points.indices.map { self[($0 + 1) % 4] - self[$0] }
        for i in edges.indices {
            let e = edges[i]
            let f = edges[(i + 1) % 4]
            guard e.x * f.y - e.y * f.x > 0 else { return false }
            let previous = edges[(i + 3) % 4] * -1
            let cosine = previous.dot(e) / max(previous.norm() * e.norm(), 1e-9)
            let angle = acos(min(max(cosine, -1), 1)) * 180 / .pi
            guard abs(angle - 90) <= maxAngleDeviation else { return false }
        }
        let (width, height) = widthHeight()
        let aspect = width / max(height, 1e-6) / cardAspect
        return aspect >= 1 / maxAspectFactor && aspect <= maxAspectFactor
    }

    public func maxAbsDiff(_ other: Quad) -> Double {
        points.indices.reduce(0) { difference, index in
            max(difference, abs(self[index].x - other[index].x), abs(self[index].y - other[index].y))
        }
    }

    public func ordered() -> Quad {
        let center = mean()
        let sorted = points.sorted {
            atan2($0.y - center.y, $0.x - center.x) < atan2($1.y - center.y, $1.x - center.x)
        }
        var result = Quad(sorted[0], sorted[1], sorted[2], sorted[3])
        let start = sorted.enumerated().min { $0.element.x + $0.element.y < $1.element.x + $1.element.y }?.offset ?? 0
        result = result.roll(start)
        let (width, height) = result.widthHeight()
        return width > height ? result.roll(1) : result
    }

    static func rectangle(x: Double, y: Double, width: Double, height: Double) -> Quad {
        Quad(Pt(x, y), Pt(x + width, y), Pt(x + width, y + height), Pt(x, y + height))
    }
}

/// Intersects lines given as a point and a direction each, returning nil for parallel lines.
public func intersectLines(p1: Pt, d1: Pt, p2: Pt, d2: Pt) -> Pt? {
    let determinant = d1.y * d2.x - d1.x * d2.y
    guard abs(determinant) >= 1e-6 else { return nil }
    let r = p2 - p1
    let t = (r.y * d2.x - r.x * d2.y) / determinant
    return p1 + d1 * t
}

/// Corner i is the intersection of line i-1 and line i.
public func intersectAll(_ lines: [(point: Pt, direction: Pt)]) -> Quad? {
    guard lines.count == 4 else { return nil }
    return Quad(points: lines.indices.compactMap { i in
        let previous = lines[(i + 3) % 4]
        let current = lines[i]
        return intersectLines(p1: previous.point, d1: previous.direction, p2: current.point, d2: current.direction)
    })
}
