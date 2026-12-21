// SPDX-License-Identifier: GPL-3.0-or-later
public struct PixelRect: Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ScanGuide: Equatable, Sendable {
    public static let height = 0.78
    public static let maxWidth = 0.90
    public static let margin = 0.07

    public let box: Quad
    public let searchArea: PixelRect

    public static func forFrame(width: Int, height: Int) -> ScanGuide {
        var guideHeight = Self.height * Double(height)
        var guideWidth = guideHeight * cardAspect
        if guideWidth > maxWidth * Double(width) {
            guideWidth = maxWidth * Double(width)
            guideHeight = guideWidth / cardAspect
        }
        let x = (Double(width) - guideWidth) / 2
        let y = (Double(height) - guideHeight) / 2
        let left = max(0, Int(x - margin * guideWidth))
        let top = max(0, Int(y - margin * guideHeight))
        let right = min(width, Int(x + guideWidth + margin * guideWidth))
        let bottom = min(height, Int(y + guideHeight + margin * guideHeight))
        return ScanGuide(
            box: .rectangle(x: x, y: y, width: guideWidth, height: guideHeight),
            searchArea: PixelRect(x: left, y: top, width: right - left, height: bottom - top)
        )
    }

    public static func centerCropFallback(width: Int, height: Int) -> Quad {
        var cropHeight = 0.8 * Double(height)
        var cropWidth = cropHeight * cardAspect
        if cropWidth > 0.95 * Double(width) {
            cropWidth = 0.95 * Double(width)
            cropHeight = cropWidth / cardAspect
        }
        return .rectangle(
            x: (Double(width) - cropWidth) / 2, y: (Double(height) - cropHeight) / 2,
            width: cropWidth, height: cropHeight
        )
    }
}

public let defaultMinSimilarity: Float = 0.45

/// Tracks agreeing identified frames in a rolling time window. Rejected frames only expire older observations.
public struct MatchStability: Sendable {
    private let windowMs: Int64
    private let minFrames: Int
    private var history: [(timeMs: Int64, key: String)] = []

    public init(windowMs: Int64 = 1200, minFrames: Int = 3) {
        self.windowMs = windowMs
        self.minFrames = minFrames
    }

    public mutating func add(timeMs: Int64, key: String) -> Bool {
        history.append((timeMs, key))
        return isStable(timeMs: timeMs)
    }

    public mutating func isStable(timeMs: Int64) -> Bool {
        history.removeFirst(history.prefix { timeMs - $0.timeMs > windowMs }.count)
        guard let first = history.first, history.count >= minFrames else { return false }
        return history.allSatisfy { $0.key == first.key }
    }

    public mutating func clear() { history.removeAll(keepingCapacity: true) }
}
