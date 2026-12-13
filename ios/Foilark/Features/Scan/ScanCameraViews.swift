// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The parts over and under the camera picture (Android `ScanScreen.kt` LiveScan, `FrameOverlay.kt`, `FocusCue`).

/// Why the camera can't show a picture (Android `CameraProblem`). iOS has no Do Not Disturb camera block; a camera an
/// administrator turned off is a permission state (`restricted`).
enum ScanCameraProblem: Equatable, Sendable {
    case noneFound, inUse, failed

    init?(_ status: CameraStatus) {
        switch status {
        case .idle, .running: return nil
        case .noBackCamera: self = .noneFound
        case .inUse: self = .inUse
        case .interrupted, .failed: self = .failed
        }
    }

    var textKey: String {
        switch self {
        case .noneFound: "scan_camera_none"
        case .inUse: "scan_camera_in_use"
        case .failed: "scan_camera_failed"
        }
    }
}

/// Hints wrap before they reach across the whole picture.
private let hintMaxWidth: CGFloat = 320
/// Pearl's chip radius: a hint that wraps to two lines at large font stays compact over the guide (#221).
private let hintCorner: CGFloat = 14

/// The outline's colour for a hint (Android `outlineColor`).
func scanOutlineColor(_ hint: ScanHint) -> Color {
    switch hint {
    case .done: PearlCamera.done
    case .reading: PearlCamera.reading
    case .queued: PearlCamera.warning
    default: PearlCamera.faint
    }
}

/// Draws the card guide (dashed) and the detected outline over a frame shown aspect-fit, so both line up with what is
/// analysed; a dot marks the outline's first corner. `halo` (0 to 1) draws a wide light band behind the outline: the
/// brief accent of a valuable hit (#168). Port of `FrameOverlay.kt`.
struct ScanFrameOverlay: View {
    let frameWidth: Int
    let frameHeight: Int
    let guide: Quad?
    let outline: Quad?
    let outlineColor: Color
    var halo: Double = 0

    var body: some View {
        ZStack {
            // The halo is its own layer whose opacity animates (in, hold, out) without redrawing the outline.
            if let outline {
                canvas { context, path, _ in
                    context.stroke(path(outline), with: .color(PearlCamera.content.opacity(ScanRevealTiming.haloAlpha)),
                                   style: StrokeStyle(lineWidth: 12, lineJoin: .round))
                }
                .opacity(min(1, max(0, halo)))
            }
            canvas { context, path, point in
                if let guide {
                    context.stroke(path(guide), with: .color(PearlCamera.guide), style: StrokeStyle(lineWidth: 2, dash: [9, 6]))
                }
                if let outline {
                    context.stroke(path(outline), with: .color(outlineColor), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                    let first = point(outline[0])
                    context.fill(Path(ellipseIn: CGRect(x: first.x - 5, y: first.y - 5, width: 10, height: 10)),
                                 with: .color(outlineColor))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A canvas that maps frame pixels into the view, aspect-fit: `draw` gets a quad-to-path and a point mapping.
    private func canvas(
        _ draw: @escaping (inout GraphicsContext, (Quad) -> Path, (Pt) -> CGPoint) -> Void
    ) -> some View {
        let fw = Double(frameWidth), fh = Double(frameHeight)
        return Canvas { context, size in
            guard fw > 0, fh > 0 else { return }
            let s = min(size.width / fw, size.height / fh)
            let ox = (size.width - fw * s) / 2
            let oy = (size.height - fh * s) / 2
            let point = { (p: Pt) in CGPoint(x: ox + p.x * s, y: oy + p.y * s) }
            let path = { (quad: Quad) -> Path in
                var path = Path()
                let points = quad.points.map(point)
                path.move(to: points[0])
                for p in points.dropFirst() { path.addLine(to: p) }
                path.closeSubpath()
                return path
            }
            draw(&context, path, point)
        }
    }
}

/// A ring at the guide's centre after a tap (#197): the camera heard it and is focusing there. Fades out; with reduced
/// motion it shows briefly and goes.
struct ScanFocusCue: View {
    let taps: Int
    @State private var alpha = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(PearlCamera.content.opacity(alpha), lineWidth: 2)
            .frame(width: 64, height: 64)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: taps) {
                guard taps > 0 else { return }
                alpha = 1
                if reduceMotion {
                    try? await Task.sleep(for: .milliseconds(600))
                    alpha = 0
                } else {
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation(.easeOut(duration: 0.6)) { alpha = 0 }
                }
            }
    }
}

/// "Live · on device" or "Paused", top left over the camera. The dot repeats what the text says. Dark scrim and a faint
/// outline, so it reads on a bright photo and on the dark letterbox alike.
struct ScanLiveStatus: View {
    let paused: Bool
    let ready: Bool
    let cameraOff: Bool

    var body: some View {
        // Green and "Live" only once recognition is loaded (#218); a camera error comes first (#250).
        let key = cameraOff ? "scan_camera_off" : paused ? "scan_paused" : !ready ? "scan_starting" : "scan_live"
        HStack(spacing: Spacing.sm) {
            Circle()
                .fill(paused || !ready || cameraOff ? PearlCamera.muted : PearlCamera.live)
                .frame(width: 8, height: 8)
            Text(ScanLabels.string(key))
                .pearlText(.labelMedium)
                .foregroundStyle(PearlCamera.content)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.xs + Spacing.xxs)
        .background(PearlCamera.scrim, in: Capsule())
        .overlay(Capsule().strokeBorder(PearlCamera.faint, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A line of text on the camera scrim, so it stays readable on a bright photo; `dot` marks the reading state.
struct ScanHintPill: View {
    let text: String
    var dot: Color? = nil

    var body: some View {
        let shape = RoundedRectangle.pearl(hintCorner)
        HStack(spacing: Spacing.sm) {
            if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
            Text(text)
                .pearlText(.bodyMedium)
                .foregroundStyle(PearlCamera.content)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: hintMaxWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(PearlCamera.scrim, in: shape)
        .overlay(shape.strokeBorder(PearlCamera.faint, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A control over the camera: light text on the dark camera scrim with a faint outline, 48 pt high.
struct ScanCameraButton: View {
    let title: String
    var icon: PearlIcon? = nil
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                if let icon { PearlIconView(icon, size: 18) }
                Text(title).pearlText(.labelLarge)
            }
            .foregroundStyle(enabled ? PearlCamera.content : PearlCamera.muted)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Spacing.touchTarget)
            .background(PearlCamera.scrim, in: Capsule())
            .overlay(Capsule().strokeBorder(PearlCamera.faint, lineWidth: 1))
            .contentShape(Capsule())
            .focusRing(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
    }
}

/// What the camera sees: the card's collector number when it is read (the strongest type over the camera), or a short
/// line about what to do. Paused and camera errors show as a notice with what to do next.
struct ScanCameraReading: View {
    let engine: ScanEngineState
    let viewfinder: Viewfinder
    let hit: LastScan.Added?
    let priceSource: PriceSource
    let paused: Bool
    let problem: ScanCameraProblem?
    let onResume: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xs) {
            if let problem {
                StatusNotice(ScanLabels.string(problem.textKey), tone: .error)
            } else if paused {
                StatusNotice(ScanLabels.string("scan_paused_notice"), actionLabel: ScanLabels.string("scan_resume"), onAction: onResume)
            } else if engine.isLoading {
                ScanHintPill(text: ScanLabels.string("scan_loading"))
            } else if let card = viewfinder.card, viewfinder.hint.identified {
                identified(card)
            } else {
                ScanHintPill(text: ScanLabels.string(lookingKey))
            }
        }
        .frame(maxWidth: .infinity)
        // Announced by VoiceOver as it changes, without taking focus from the camera controls.
        .accessibilityElement(children: .contain)
    }

    private var lookingKey: String {
        switch viewfinder.hint {
        case .holdStill: "scan_hint_hold_still"
        case .unknown: "scan_hint_unknown"
        default: "scan_hint_looking"
        }
    }

    @ViewBuilder
    private func identified(_ card: RefCard) -> some View {
        let done = viewfinder.hint == .done ? hit : nil
        // Said in words too, so the reveal doesn't depend on the halo or the haptic (#168).
        let valuable = done?.isValuable(priceSource) == true
        let threshold = ScanLabels.revealThreshold(priceSource)
        let shape = RoundedRectangle.pearl(hintCorner)
        VStack(spacing: 0) {
            CollectorNumber(localId: card.localId, printedTotal: card.official, style: .displayMedium,
                            color: PearlCamera.content, totalColor: PearlCamera.muted)
            Text(ScanLabels.string("scan_card_line", card.name, card.setName, ScanLabels.languageName(card.lang)))
                .pearlText(.bodyMedium)
                .foregroundStyle(PearlCamera.content)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            // Its price under the name, quiet type: the number stays the result (#162, ADR 0014).
            if let quote = done?.ownQuote(priceSource) {
                Text(ScanLabels.priceLine(quote))
                    .pearlText(.titleSmall)
                    .foregroundStyle(PearlCamera.content)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: hintMaxWidth)
        .background(PearlCamera.scrim, in: shape)
        .overlay(shape.strokeBorder(PearlCamera.faint, lineWidth: 1))
        .accessibilityElement(children: .combine)
        let text: String = {
            if done?.wishlistFound == true && valuable { return ScanLabels.string("scan_hint_wishlist_valuable", threshold) }
            if done?.wishlistFound == true { return ScanLabels.string("scan_hint_wishlist") }
            if valuable { return ScanLabels.string("scan_hint_valuable", threshold) }
            switch viewfinder.hint {
            case .done: return ScanLabels.string("scan_hint_added")
            case .queued: return ScanLabels.string("scan_hint_queued")
            default: return ScanLabels.string("scan_hint_reading")
            }
        }()
        ScanHintPill(text: text, dot: scanOutlineColor(viewfinder.hint))
    }
}
