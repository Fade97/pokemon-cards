// SPDX-License-Identifier: GPL-3.0-or-later
public enum TwoPass {
    public static let guideCardHeight = 0.78
    public static let minRefineBox = 24

    public static func guideBox(quad: Quad, width: Int, height: Int) -> PixelRect {
        let center = quad.mean()
        let sides = quad.points.indices.map { (quad[$0] - quad[($0 + 3) % 4]).norm() }.sorted()
        let guideHeight = (sides[2] + sides[3]) / 2 / guideCardHeight
        let guideWidth = guideHeight * 63 / 88
        let left = Int(max(0, center.x - guideWidth / 2 * 1.07))
        let top = Int(max(0, center.y - guideHeight / 2 * 1.07))
        let right = Int(min(Double(width), center.x + guideWidth / 2 * 1.07))
        let bottom = Int(min(Double(height), center.y + guideHeight / 2 * 1.07))
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    public static func refineBox(quad: Quad, width: Int, height: Int) -> PixelRect? {
        let box = guideBox(quad: quad, width: width, height: height)
        return box.width >= minRefineBox && box.height >= minRefineBox ? box : nil
    }

    public static func keepHigherSim<T>(
        first: (similarity: Float, value: T), second: (similarity: Float, value: T)?
    ) -> (value: T, usedSecond: Bool) {
        guard let second, second.similarity > first.similarity else { return (first.value, false) }
        return (second.value, true)
    }
}
