// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import SwiftUI

/// Parses the path data of Android vector drawables (`android:pathData`, the SVG path syntax) into a SwiftUI `Path`,
/// so the Pearl icons keep the exact geometry of `res/drawable/ic_*.xml`. Supports M L H V C S A Z in absolute and
/// relative form, with implicit repeats of the last command.
enum SVGPath {
    static func path(_ data: String) -> Path {
        var parser = Parser(Array(data))
        return parser.parse()
    }

    private struct Parser {
        private let chars: [Character]
        private var index = 0

        init(_ chars: [Character]) {
            self.chars = chars
        }

        mutating func parse() -> Path {
            var path = Path()
            var current = CGPoint.zero
            var subpathStart = CGPoint.zero
            var lastControl: CGPoint?
            var command: Character = " "

            while true {
                skipSeparators()
                guard index < chars.count else { break }
                if chars[index].isLetter {
                    command = chars[index]
                    index += 1
                    if command == "z" || command == "Z" {
                        path.closeSubpath()
                        current = subpathStart
                        lastControl = nil
                        continue
                    }
                } else if command == " " {
                    break
                }

                let relative = command.isLowercase
                let origin = relative ? current : .zero
                var control: CGPoint?

                switch command {
                case "M", "m":
                    let p = CGPoint(x: origin.x + number(), y: origin.y + number())
                    path.move(to: p)
                    current = p
                    subpathStart = p
                    // More coordinate pairs after a move are lines.
                    command = relative ? "l" : "L"
                case "L", "l":
                    let p = CGPoint(x: origin.x + number(), y: origin.y + number())
                    path.addLine(to: p)
                    current = p
                case "H", "h":
                    let p = CGPoint(x: origin.x + number(), y: current.y)
                    path.addLine(to: p)
                    current = p
                case "V", "v":
                    let p = CGPoint(x: current.x, y: origin.y + number())
                    path.addLine(to: p)
                    current = p
                case "C", "c":
                    let c1 = CGPoint(x: origin.x + number(), y: origin.y + number())
                    let c2 = CGPoint(x: origin.x + number(), y: origin.y + number())
                    let p = CGPoint(x: origin.x + number(), y: origin.y + number())
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p
                    control = c2
                case "S", "s":
                    let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let c2 = CGPoint(x: origin.x + number(), y: origin.y + number())
                    let p = CGPoint(x: origin.x + number(), y: origin.y + number())
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p
                    control = c2
                case "A", "a":
                    let rx = number()
                    let ry = number()
                    let rotation = number()
                    let large = flag()
                    let sweep = flag()
                    let p = CGPoint(x: origin.x + number(), y: origin.y + number())
                    SVGPath.addArc(to: &path, from: current, radii: CGSize(width: rx, height: ry), rotation: rotation,
                                   large: large, sweep: sweep, end: p)
                    current = p
                default:
                    return path
                }
                lastControl = control
            }
            return path
        }

        private mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == "," || chars[index] == "\n" || chars[index] == "\t" {
                index += 1
            }
        }

        private mutating func number() -> CGFloat {
            skipSeparators()
            var text = ""
            if index < chars.count, chars[index] == "-" || chars[index] == "+" {
                text.append(chars[index])
                index += 1
            }
            var seenDot = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber {
                    text.append(c)
                } else if c == ".", !seenDot {
                    seenDot = true
                    text.append(c)
                } else {
                    break
                }
                index += 1
            }
            return CGFloat(Double(text) ?? 0)
        }

        /// An arc flag is a single `0` or `1`, which may be written without a separator after it.
        private mutating func flag() -> Bool {
            skipSeparators()
            guard index < chars.count else { return false }
            let on = chars[index] == "1"
            index += 1
            return on
        }
    }

    /// SVG implementation notes F.6.5: endpoint arc to centre form, then up to quarter-circle Bézier pieces.
    private static func addArc(
        to path: inout Path, from start: CGPoint, radii: CGSize, rotation: CGFloat, large: Bool, sweep: Bool, end: CGPoint
    ) {
        var rx = Double(abs(radii.width))
        var ry = Double(abs(radii.height))
        if start == end { return }
        if rx == 0 || ry == 0 {
            path.addLine(to: end)
            return
        }
        let phi = Double(rotation) * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let x0 = Double(start.x), y0 = Double(start.y)
        let x1 = Double(end.x), y1 = Double(end.y)
        let dx = (x0 - x1) / 2
        let dy = (y0 - y1) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let scale = lambda.squareRoot()
            rx *= scale
            ry *= scale
        }

        let numerator = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        let sign: Double = large == sweep ? -1 : 1
        let coefficient = sign * max(0, numerator / denominator).squareRoot()
        let cxp = coefficient * (rx * y1p / ry)
        let cyp = coefficient * (-ry * x1p / rx)
        let cx = cosPhi * cxp - sinPhi * cyp + (x0 + x1) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (y0 + y1) / 2

        let theta1 = atan2((y1p - cyp) / ry, (x1p - cxp) / rx)
        var delta = atan2((-y1p - cyp) / ry, (-x1p - cxp) / rx) - theta1
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        let pieces = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = delta / Double(pieces)
        let handle = 4.0 / 3.0 * tan(step / 4)

        func map(_ ux: Double, _ uy: Double) -> CGPoint {
            CGPoint(x: cx + rx * ux * cosPhi - ry * uy * sinPhi, y: cy + rx * ux * sinPhi + ry * uy * cosPhi)
        }

        for piece in 0..<pieces {
            let a1 = theta1 + Double(piece) * step
            let a2 = a1 + step
            let c1 = map(cos(a1) - handle * sin(a1), sin(a1) + handle * cos(a1))
            let c2 = map(cos(a2) + handle * sin(a2), sin(a2) - handle * cos(a2))
            let e = piece == pieces - 1 ? end : map(cos(a2), sin(a2))
            path.addCurve(to: e, control1: c1, control2: c2)
        }
    }
}
