// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The dashed guide and the detected outline over a frame shown "fit" (Android `FrameOverlay`): the frame's pixel
/// coordinates are mapped to the view the way the picture is, so the lines sit on the card in the picture.
struct LabFrameOverlay: View {
    let frameWidth: Int
    let frameHeight: Int
    let guide: Quad?
    let outline: Quad?
    let outlineColor: Color
    var guideColor: Color = PearlCamera.guide

    var body: some View {
        Canvas { context, size in
            let frameW = CGFloat(frameWidth), frameH = CGFloat(frameHeight)
            guard frameW > 0, frameH > 0 else { return }
            let scale = min(size.width / frameW, size.height / frameH)
            let originX = (size.width - frameW * scale) / 2
            let originY = (size.height - frameH * scale) / 2
            func map(_ quad: Quad) -> [CGPoint] {
                quad.points.map { CGPoint(x: originX + CGFloat($0.x) * scale, y: originY + CGFloat($0.y) * scale) }
            }
            func path(_ points: [CGPoint]) -> Path {
                var path = Path()
                guard let first = points.first else { return path }
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                path.closeSubpath()
                return path
            }
            if let guide {
                context.stroke(
                    path(map(guide)), with: .color(guideColor),
                    style: StrokeStyle(lineWidth: 2, dash: [9, 6])
                )
            }
            if let outline {
                let points = map(outline)
                context.stroke(path(points), with: .color(outlineColor), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                if let corner = points.first {
                    context.fill(
                        Path(ellipseIn: CGRect(x: corner.x - 5, y: corner.y - 5, width: 10, height: 10)),
                        with: .color(outlineColor)
                    )
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
