// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreText
import FoilarkCore
import Foundation

@testable import FoilarkVision

/// Synthetic card faces and phone-like photos for the engine tests that need no secrets (no card art): a light
/// yellow border around coloured shapes, an optional collector number bottom-left, on a dark noisy background.
enum SyntheticScene {
    static let cardWidth = 630
    static let cardHeight = 880

    /// Card face `k` (630 × 880, the size the number strip is cut from). `number` is drawn in the bottom-left strip.
    static func card(_ k: Int, number: String? = nil) -> BGRAImage {
        draw(width: cardWidth, height: cardHeight, background: nil) { ctx in
            let w = CGFloat(cardWidth), h = CGFloat(cardHeight)
            ctx.setFillColor(CGColor(red: 0.95, green: 0.86, blue: 0.32, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let hue = CGFloat(k) / 4
            ctx.setFillColor(color(hue: hue, brightness: 0.85))
            ctx.fill(CGRect(x: 32, y: 32, width: w - 64, height: h - 64))
            // Shapes at card-specific places (y up: the top of the card is at y = h).
            var seed = UInt32(0x9E37_79B9) &* UInt32(k + 1)
            for i in 0..<9 {
                seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                let x = 60 + CGFloat(seed % 420), y = 220 + CGFloat((seed >> 9) % 520), r = 30 + CGFloat((seed >> 18) % 90)
                ctx.setFillColor(color(hue: hue + 0.13 * CGFloat(i), brightness: i % 2 == 0 ? 0.35 : 0.95))
                if (i + k) % 3 == 0 {
                    ctx.fill(CGRect(x: x, y: y, width: 1.6 * r, height: r))
                } else {
                    ctx.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }
            }
            // Name bar and text box, like a card layout.
            ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
            ctx.fill(CGRect(x: 40, y: h - 100, width: w - 80, height: 52))
            ctx.fill(CGRect(x: 40, y: 110, width: w - 80, height: 120))
            if let number {
                ctx.fill(CGRect(x: 20, y: 12, width: 290, height: 72))
                text(number, in: ctx, at: CGPoint(x: 36, y: 26), size: 46)
            }
        }
    }

    /// A 720 × 960 photo with `card` turned by `degrees` (clockwise) around the centre and `cardHeight` pixels high.
    /// Returns the image and the card corners TL, TR, BR, BL in OpenCV pixel coordinates (pixel centres at integers).
    static func photo(of card: BGRAImage?, degrees: Double = 5, cardHeight: Double = 700, width: Int = 720, height: Int = 960)
        -> (image: BGRAImage, quad: Quad)
    {
        let h = cardHeight, w = h * 63 / 88
        let cx = Double(width) / 2, cy = Double(height) / 2
        let theta = degrees * .pi / 180
        let image = draw(width: width, height: height, background: 20..<38) { ctx in
            guard let card, let cg = card.cgImage() else { return }
            ctx.interpolationQuality = .high
            ctx.translateBy(x: cx, y: Double(height) - cy)
            ctx.rotate(by: -theta)
            ctx.draw(cg, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
        let corners = [(-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)].map { dx, dy in
            Pt(cx + cos(theta) * dx - sin(theta) * dy - 0.5, cy + sin(theta) * dx + cos(theta) * dy - 0.5)
        }
        return (image, Quad(corners[0], corners[1], corners[2], corners[3]))
    }

    /// A white strip with `text` in black, like the upscaled number strip the OCR gets (630 × 150).
    static func strip(_ text: String) -> BGRAImage {
        draw(width: 630, height: 150, background: nil) { ctx in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 630, height: 150))
            SyntheticScene.text(text, in: ctx, at: CGPoint(x: 40, y: 50), size: 64)
        }
    }

    // MARK: - Drawing

    private static func color(hue: CGFloat, brightness: CGFloat) -> CGColor {
        let h = hue - floor(hue)
        let r = 0.5 + 0.5 * cos(2 * .pi * h), g = 0.5 + 0.5 * cos(2 * .pi * (h - 1 / 3)), b = 0.5 + 0.5 * cos(2 * .pi * (h - 2 / 3))
        return CGColor(red: r * brightness, green: g * brightness, blue: b * brightness, alpha: 1)
    }

    private static func text(_ string: String, in ctx: CGContext, at point: CGPoint, size: CGFloat) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let attributes = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ] as [NSAttributedString.Key: Any]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        ctx.textPosition = point
        CTLineDraw(line, ctx)
    }

    /// A BGRA canvas (y-up CG coordinates; row 0 of the result is the top), optionally filled with noise in `background`.
    private static func draw(width: Int, height: Int, background: Range<Int>?, _ body: (CGContext) -> Void) -> BGRAImage {
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            if let background {
                var noise: UInt32 = 234_876
                for i in 0..<(width * height) {
                    noise = 1_664_525 &* noise &+ 1_013_904_223
                    let v = UInt8(background.lowerBound + Int(noise >> 24) % background.count)
                    buffer[4 * i] = v; buffer[4 * i + 1] = v; buffer[4 * i + 2] = v; buffer[4 * i + 3] = 255
                }
            }
            let ctx = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            body(ctx)
        }
        return BGRAImage(data: data, width: width, height: height)!
    }
}
