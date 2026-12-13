// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The simulated foil light over a card image in the viewer (ADR 0015, Android `FoilLightLayer.kt`): a band and a
/// glare, screen-blended over the art and clipped to the card's corners. VoiceOver skips it; the viewer's bar says
/// that the light is simulated. Put it over the image inside a `.compositingGroup()`, so the blend only reaches the art.
///
/// With `FoilTiltState.touchControlled`, touch and hold the card, then drag to move the light; it springs back to rest
/// when released. Other gestures (paging, swipe to close, zoom) are left alone until the hold.
struct FoilLightLayer: View {
    let finish: FoilFinish
    let tilt: FoilTiltState

    @State private var springBack: Task<Void, Never>?

    /// Pale spectral stops of the holo band, brightest in the middle. Screen-blended, so they only ever lighten.
    static let holoStops: [Color] = [
        .clear,
        Color(argb: 0xFF7F_E3D2),
        Color(argb: 0xFFB9_D6FF),
        Color(argb: 0xFFFF_FFFF),
        Color(argb: 0xFFE3_BCFF),
        Color(argb: 0xFFFF_D7B5),
        .clear,
    ]

    /// The reverse holo band: a pale glint with a hint of colour.
    static let reverseHoloStops: [Color] = [
        .clear,
        Color(argb: 0xFFCD_EFF0),
        Color(argb: 0xFFFF_FFFF),
        Color(argb: 0xFFE6_DDF5),
        .clear,
    ]

    static let glareStops: [Color] = [Color.white.opacity(0.55), .clear]

    /// The rounded corners of a printed card, about 3 mm on 63 mm (Android `RoundedCornerShape(percent = 5)`), so the
    /// light never spills past the art.
    static func cornerRadius(for size: CGSize) -> CGFloat { min(size.width, size.height) * 0.05 }

    var body: some View {
        // Read here, so a new tilt redraws the canvas.
        let current = tilt.tilt
        GeometryReader { proxy in
            let size = proxy.size
            Canvas { context, size in
                Self.draw(in: &context, size: size, tilt: current, finish: finish)
            }
            .blendMode(.screen)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius(for: size), style: .continuous))
            .contentShape(Rectangle())
            .gesture(touchGesture(size: size), including: tilt.touchControlled ? .all : .none)
            .allowsHitTesting(tilt.touchControlled)
        }
        .accessibilityHidden(true)
        .onDisappear { springBack?.cancel() }
    }

    /// The band and the glare for `tilt` on a card of `size`, both screen-blended.
    static func draw(in context: inout GraphicsContext, size: CGSize, tilt: Tilt, finish: FoilFinish) {
        let rect = Path(CGRect(origin: .zero, size: size))
        let alpha = FoilLight.alpha(tilt, finish: finish)
        let band = FoilLight.band(tilt, size: size, finish: finish)
        var bandLayer = context
        bandLayer.blendMode = .screen
        bandLayer.opacity = alpha
        bandLayer.fill(
            rect,
            with: .linearGradient(
                Gradient(colors: finish == .holo ? holoStops : reverseHoloStops),
                startPoint: band.start,
                endPoint: band.end
            )
        )
        let glareAlpha = alpha * tilt.amount
        guard glareAlpha > 0 else { return }
        var glareLayer = context
        glareLayer.blendMode = .screen
        glareLayer.opacity = glareAlpha
        glareLayer.fill(
            rect,
            with: .radialGradient(
                Gradient(colors: glareStops),
                center: FoilLight.glareCentre(tilt, size: size),
                startRadius: 0,
                endRadius: size.width * FoilLight.glareRadius
            )
        )
    }

    private func touchGesture(size: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: 0.5)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                springBack?.cancel()
                tilt.touching = true
                if let drag { tilt.tilt = FoilLight.fromTouch(drag.location, size: size) }
            }
            .onEnded { _ in release() }
    }

    /// Springs the light back to rest after the finger lets go (Android `spring()`: critically damped, ~0.4 s).
    private func release() {
        tilt.touching = false
        let from = tilt.tilt
        let state = tilt
        springBack?.cancel()
        springBack = Task { @MainActor in
            let start = Date()
            let omega = 2 * Double.pi / 0.4
            while !Task.isCancelled {
                let t = Date().timeIntervalSince(start)
                let remaining = (1 + omega * t) * exp(-omega * t)
                if remaining < 0.005 {
                    state.tilt = .rest
                    return
                }
                state.tilt = Tilt(x: from.x * remaining, y: from.y * remaining)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}
