// SPDX-License-Identifier: GPL-3.0-or-later
public struct Detection: Equatable, Sendable {
    public let quad: Quad
    public let score: Double

    public init(quad: Quad, score: Double) {
        self.quad = quad
        self.score = score
    }
}

public enum GateResult: Equatable, Sendable {
    case accepted
    case noOutline
    case lowScore(Double)
    case badShape
    case moving
}

public let defaultMinOutlineScore = 0.30

public func outlineGate(
    current: Detection?, previous: Detection?, minScore: Double = defaultMinOutlineScore, maxShift: Double = 0.04
) -> GateResult {
    guard let current else { return .noOutline }
    guard current.score >= minScore else { return .lowScore(current.score) }
    guard current.quad.looksLikeCard() else { return .badShape }
    guard let previous else { return .moving }
    let diagonal = (current.quad[2] - current.quad[0]).norm()
    let shift = zip(current.quad.points, previous.quad.points).map { ($0 - $1).norm() }.max() ?? 0
    return shift <= maxShift * diagonal ? .accepted : .moving
}
