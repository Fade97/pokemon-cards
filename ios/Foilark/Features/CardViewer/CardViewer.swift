// SPDX-License-Identifier: GPL-3.0-or-later
import Combine
import SwiftUI
import UIKit

/// The full-screen card viewer (#166, Android `ui/components/CardViewer.kt`): the card alone on the dark camera
/// surface, nothing else on screen but a close button and the image's name. Pinch or double-tap to zoom, drag to pan
/// while zoomed, swipe sideways between `images` (official art, own photos), swipe down to close. The close button, the
/// VoiceOver escape gesture and the Escape key close it too.
///
/// With Reduce Motion the double-tap zoom, the page turn, the spring back after a short swipe and the slide away all
/// snap; what follows the finger still follows it.
///
/// Images with a `CardViewerPage.foil` get the tilt showcase (#167, ADR 0015): a simulated light over the card, inside
/// its zoom, moved by the gyroscope or, without one, by touching and holding the card. The bar says the light is
/// simulated. With Reduce Motion or in Low Power Mode the light stays still at rest and no sensor runs. The chrome never
/// moves.
struct CardViewer: View {
    let images: [CardViewerPage]
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cardImageLoader) private var loader

    @State private var page: Int
    @State private var foilTilt: FoilTiltState
    @State private var loads: [String: ViewerImageLoad]
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false

    // The shown page's zoom; a page change resets it.
    @State private var scale: CGFloat = ViewerZoom.minScale
    @State private var offset: CGPoint = .zero

    // The swipe down to close and the sideways swipe between pages.
    @State private var dragY: CGFloat = 0
    @State private var pagerOffset: CGFloat = 0
    @State private var dismissing = false

    // Gesture bookkeeping (Android `detectViewerGestures`).
    @State private var mode: ViewerGestureMode = .undecided
    @State private var lastTranslation: CGSize = .zero
    @State private var pinchStart: ViewerPinchStart?

    @FocusState private var focused: Bool

    /// The decoded size: CDN art is ~600 px wide, own photos at most 1200 px (`PhotoImport`), so zooming in shows real
    /// detail instead of an image sized to the fitted layout.
    static let maxPixelSize = 1200

    /// Side and top/bottom room around the fitted card, so it never sits under the bar or the home indicator.
    static let gutterHorizontal = Spacing.lg
    static let gutterVertical: CGFloat = 72

    /// A downward fling faster than this closes the viewer even when the drag was short (Android 1200 dp/s).
    static let dismissFlingVelocity: CGFloat = 1200

    /// A sideways fling faster than this turns the page (Compose pager's snap velocity threshold, 400 dp/s).
    static let pageFlingVelocity: CGFloat = 400

    static let slideAway = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.16)
    static let doubleTapZoom = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.22)

    init(images: [CardViewerPage], initialPage: Int = 0, onDismiss: @escaping () -> Void) {
        self.init(images: images, initialPage: initialPage, tilt: FoilTiltState(), preloaded: [:], onDismiss: onDismiss)
    }

    /// For screenshots and tests: a given tilt and images that are already decoded (keyed by `CardViewerPage.key`).
    init(
        images: [CardViewerPage],
        initialPage: Int,
        tilt: FoilTiltState,
        preloaded: [String: ViewerImageLoad],
        onDismiss: @escaping () -> Void
    ) {
        self.images = images
        self.onDismiss = onDismiss
        _page = State(initialValue: images.isEmpty ? 0 : min(max(initialPage, 0), images.count - 1))
        _foilTilt = State(initialValue: tilt)
        _loads = State(initialValue: preloaded)
    }

    var body: some View {
        if images.isEmpty {
            Color.clear.onAppear(perform: onDismiss)
        } else {
            viewer
        }
    }

    private var current: CardViewerPage { images[min(page, images.count - 1)] }

    private var viewer: some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                let container = proxy.size
                ZStack {
                    PearlCamera.background
                        .opacity(ViewerZoom.backdropAlpha(dragY: dragY, height: container.height))
                    pager(container: container)
                }
                .frame(width: container.width, height: container.height)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    guard !currentFailed, !dismissing else { return }
                    let focus = CGPoint(x: location.x - container.width / 2, y: location.y - container.height / 2)
                    zoomTo(ViewerZoom.doubleTapTarget(scale), focus: focus, container: container)
                }
                .simultaneousGesture(dragGesture(container: container))
                .simultaneousGesture(pinchGesture(container: container))
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress(phases: .down) { press in handleKey(press, container: container) }
                .modifier(
                    ViewerAccessibility(
                        label: currentFailed ? CardViewerLabels.failed(ownPhoto: current.ownPhoto) : current.description,
                        failed: currentFailed,
                        canZoomIn: canZoomIn,
                        zoomed: zoomed,
                        pans: possiblePans(container: container),
                        onZoomIn: { zoomIn(container: container) },
                        onZoomReset: { zoomTo(ViewerZoom.minScale, focus: .zero, container: container) },
                        onPan: { index in pan(ViewerZoom.panSteps(container: container)[index], container: container) },
                        onPage: { delta in turnPage(to: page + delta) },
                        onEscape: onDismiss
                    )
                )
                .onChange(of: container) { updateQuarterTurns() }
            }
            .ignoresSafeArea()

            ViewerBar(
                label: current.label,
                position: images.count > 1 ? CardViewerLabels.position(page + 1, of: images.count) : nil,
                foilNote: current.foil.map(CardViewerLabels.foilNote),
                foilHint: current.foil != nil && foilTilt.touchControlled ? String(localized: "viewer_foil_touch") : nil,
                onClose: onDismiss
            )
        }
        .preferredColorScheme(.dark)
        .onAppear {
            visible = true
            focused = true
            updateQuarterTurns()
            configureTilt()
        }
        .onDisappear {
            visible = false
            configureTilt()
        }
        .onChange(of: reduceMotion) { configureTilt() }
        .onChange(of: scenePhase) { configureTilt() }
        .onChange(of: lowPower) { configureTilt() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: page) { resetZoom() }
        .onChange(of: currentFailed) {
            // A page that fails to load has nothing to zoom or pan: drop any zoom, so the pager and the next photo stay
            // reachable by swipe and by the arrow keys (#250).
            if currentFailed { resetZoom() }
        }
    }

    // MARK: Pages

    private func pager(container: CGSize) -> some View {
        HStack(spacing: 0) {
            ForEach(images.indices, id: \.self) { index in
                pageView(index, container: container)
                    .frame(width: container.width, height: container.height)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: container.width, height: container.height, alignment: .leading)
        .offset(x: -CGFloat(page) * container.width + pagerOffset)
    }

    /// One page: the image fitted to the screen, with the shown page's zoom and pan.
    @ViewBuilder
    private func pageView(_ index: Int, container: CGSize) -> some View {
        if abs(index - page) > 1 {
            // Only the shown page and its neighbours load; the rest stay empty until the pager gets near them.
            Color.clear
        } else {
            let image = images[index]
            let load = load(for: image)
            let isCurrent = index == page
            let content = contentSize(load, container: container)
            ZStack {
                Group {
                    if let decoded = load.image {
                        ZStack {
                            Image(decorative: decoded.cgImage, scale: 1)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                            // Only over a loaded image: no light on the placeholder bounds or a failed page.
                            if let foil = image.foil {
                                FoilLightLayer(finish: foil, tilt: foilTilt)
                            }
                        }
                        .compositingGroup()
                    } else if !load.isFailed {
                        ProgressView().tint(PearlCamera.muted)
                    }
                }
                .frame(width: content.width, height: content.height)
                .scaleEffect(isCurrent ? scale : 1)
                .offset(x: isCurrent ? offset.x : 0, y: (isCurrent ? offset.y : 0) + dragY)

                if load.isFailed {
                    Text(CardViewerLabels.failed(ownPhoto: image.ownPhoto))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(PearlCamera.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.xxl)
                }
            }
            .frame(width: container.width, height: container.height)
            .task(id: image.key) { await loadImage(image) }
        }
    }

    /// The fitted size of a page's image. Until it has loaded, a card's shape, so the first gestures already have the
    /// right bounds.
    func contentSize(_ load: ViewerImageLoad, container: CGSize) -> CGSize {
        let area = CGSize(
            width: max(container.width - 2 * Self.gutterHorizontal, 1),
            height: max(container.height - 2 * Self.gutterVertical, 1)
        )
        return ViewerZoom.fit(load.intrinsicSize ?? CGSize(width: cardAspect, height: 1), in: area)
    }

    private func load(for image: CardViewerPage) -> ViewerImageLoad {
        if let known = loads[image.key] { return known }
        if case .placeholder = image.source { return .failed }
        // In memory already (the detail screen just showed it): the first frame has the picture.
        if let hit = loader.cachedImage(for: image.source, maxPixelSize: Self.maxPixelSize) { return .loaded(hit) }
        return .loading
    }

    private func loadImage(_ image: CardViewerPage) async {
        if let known = loads[image.key], !isLoading(known) { return }
        if case .placeholder = image.source {
            loads[image.key] = .failed
            return
        }
        let decoded = await loader.image(for: image.source, maxPixelSize: Self.maxPixelSize)
        guard !Task.isCancelled else { return }
        loads[image.key] = decoded.map(ViewerImageLoad.loaded) ?? .failed
    }

    private func isLoading(_ load: ViewerImageLoad) -> Bool {
        if case .loading = load { return true }
        return false
    }

    var currentFailed: Bool { load(for: current).isFailed }

    // MARK: Zoom

    func apply(scale newScale: CGFloat, offset newOffset: CGPoint, container: CGSize) {
        let content = contentSize(load(for: current), container: container)
        scale = newScale
        offset = ViewerZoom.clampOffset(newOffset, scale: newScale, content: content, container: container)
    }

    func zoomTo(_ target: CGFloat, focus: CGPoint, container: CGSize) {
        let content = contentSize(load(for: current), container: container)
        let end = ViewerZoom.clampOffset(
            ViewerZoom.zoomAround(offset, scale: scale, newScale: target, focus: focus),
            scale: target,
            content: content,
            container: container
        )
        withPearlAnimation(Self.doubleTapZoom, reduced: reduceMotion) {
            scale = target
            offset = end
        }
    }

    func zoomIn(container: CGSize) {
        guard scale < ViewerZoom.maxScale else { return }
        zoomTo(min(scale * 2, ViewerZoom.maxScale), focus: .zero, container: container)
    }

    func zoomOut(container: CGSize) {
        zoomTo(max(scale / 2, ViewerZoom.minScale), focus: .zero, container: container)
    }

    func pan(_ step: CGPoint, container: CGSize) {
        apply(scale: scale, offset: CGPoint(x: offset.x + step.x, y: offset.y + step.y), container: container)
    }

    var zoomed: Bool { ViewerZoom.isZoomed(scale) }
    var canZoomIn: Bool { scale < ViewerZoom.maxScale }

    func possiblePans(container: CGSize) -> [Bool] {
        ViewerZoom.possiblePans(offset: offset, scale: scale, content: contentSize(load(for: current), container: container), container: container)
    }

    private func resetZoom() {
        scale = ViewerZoom.minScale
        offset = .zero
        pinchStart = nil
    }

    // MARK: Paging and closing

    func turnPage(to target: Int) {
        let clamped = min(max(target, 0), images.count - 1)
        withPearlAnimation(PearlMotion.standard, reduced: reduceMotion) {
            page = clamped
            pagerOffset = 0
        }
    }

    /// After a swipe down: close when it went far or fast enough, else put the card back. A cancelled swipe (`nil`)
    /// always puts the card back, however far it went.
    private func finishDismiss(velocity: CGFloat?, height: CGFloat) {
        let close = velocity.map {
            ViewerZoom.shouldDismiss(dragY: dragY, velocityY: $0, height: height, flingVelocity: Self.dismissFlingVelocity)
        } ?? false
        switch (close, reduceMotion) {
        case (true, true):
            onDismiss()
        case (true, false):
            dismissing = true
            withAnimation(Self.slideAway) {
                dragY = height
            } completion: {
                onDismiss()
            }
        case (false, true):
            dragY = 0
        case (false, false):
            withAnimation(PearlMotion.spring) { dragY = 0 }
        }
    }

    // MARK: Gestures

    /// One finger pans a zoomed image; on the fitted image a mostly vertical drag is the swipe to close, a mostly
    /// horizontal one turns the page. A finger holding the foil light (touch fallback) is left alone.
    private func dragGesture(container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                guard !dismissing else { return }
                let translation = value.translation
                let delta = CGSize(width: translation.width - lastTranslation.width, height: translation.height - lastTranslation.height)
                lastTranslation = translation
                if mode == .undecided {
                    mode = ViewerGestureMode.decide(
                        translation: translation,
                        zoomed: zoomed || pinchStart != nil,
                        pages: images.count,
                        foilHeld: foilTilt.touching
                    )
                }
                switch mode {
                case .transform:
                    guard pinchStart == nil, !currentFailed else { return }
                    pan(CGPoint(x: delta.width, y: delta.height), container: container)
                case .dismiss:
                    dragY = max(0, dragY + delta.height)
                case .page:
                    pagerOffset = ViewerZoom.pagerOffset(dragX: translation.width, page: page, count: images.count)
                case .undecided, .ignored:
                    break
                }
            }
            .onEnded { value in
                defer {
                    mode = pinchStart == nil ? .undecided : .transform
                    lastTranslation = .zero
                }
                guard !dismissing else { return }
                switch mode {
                case .dismiss:
                    finishDismiss(velocity: value.velocity.height, height: container.height)
                case .page:
                    turnPage(
                        to: ViewerZoom.pageAfterSwipe(
                            page: page,
                            count: images.count,
                            dragX: value.translation.width,
                            velocityX: value.velocity.width,
                            width: container.width,
                            flingVelocity: Self.pageFlingVelocity
                        )
                    )
                case .transform, .undecided, .ignored:
                    break
                }
            }
    }

    /// Two fingers always pinch, around the point between them. A second finger during the swipe to close puts the card
    /// back (never closes) and pinches instead.
    private func pinchGesture(container: CGSize) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { value in
                guard !dismissing, !foilTilt.touching else { return }
                if pinchStart == nil {
                    if mode == .dismiss { finishDismiss(velocity: nil, height: container.height) }
                    if mode == .page { turnPage(to: page) }
                    mode = .transform
                    pinchStart = ViewerPinchStart(scale: scale, offset: offset)
                }
                guard let start = pinchStart, !currentFailed else { return }
                let newScale = ViewerZoom.clampScale(start.scale * value.magnification)
                let focus = CGPoint(x: value.startLocation.x - container.width / 2, y: value.startLocation.y - container.height / 2)
                apply(
                    scale: newScale,
                    offset: ViewerZoom.zoomAround(start.offset, scale: start.scale, newScale: newScale, focus: focus),
                    container: container
                )
            }
            .onEnded { _ in
                pinchStart = nil
                // No finger is dragging any more: the next gesture decides afresh.
                if lastTranslation == .zero { mode = .undecided }
            }
    }

    // MARK: Keyboard (#250)

    /// The image takes focus; +/- or Return zoom, 0 or Escape resets, and the arrow keys pan a zoomed card by the same
    /// quarter-screen steps as VoiceOver's actions. Unzoomed, the left and right arrows turn the pages and Escape closes.
    private func handleKey(_ press: KeyPress, container: CGSize) -> KeyPress.Result {
        let failed = currentFailed
        let arrows: [KeyEquivalent] = [.leftArrow, .rightArrow, .upArrow, .downArrow]
        if let index = arrows.firstIndex(of: press.key) {
            if zoomed, !failed {
                pan(ViewerZoom.panSteps(container: container)[index], container: container)
                return .handled
            }
            switch press.key {
            case .leftArrow where page > 0:
                turnPage(to: page - 1)
                return .handled
            case .rightArrow where page < images.count - 1:
                turnPage(to: page + 1)
                return .handled
            default:
                return .ignored
            }
        }
        if press.key == .escape {
            if zoomed, !failed {
                zoomTo(ViewerZoom.minScale, focus: .zero, container: container)
            } else {
                onDismiss()
            }
            return .handled
        }
        guard !failed else { return .ignored }
        switch press.characters {
        case "+", "=":
            zoomIn(container: container)
            return .handled
        case "-":
            zoomOut(container: container)
            return .handled
        case "0" where zoomed:
            zoomTo(ViewerZoom.minScale, focus: .zero, container: container)
            return .handled
        default:
            if press.key == .return {
                zoomIn(container: container)
                return .handled
            }
            return .ignored
        }
    }

    // MARK: Foil light

    private func configureTilt() {
        foilTilt.configure(
            foil: images.contains { $0.foil != nil },
            motionAllowed: FoilLight.motionAllowed(reduceMotion: reduceMotion, lowPower: lowPower),
            active: visible && scenePhase == .active
        )
    }

    private func updateQuarterTurns() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        foilTilt.quarterTurns = FoilTiltState.quarterTurns(scene?.effectiveGeometry.interfaceOrientation ?? .portrait)
    }
}

/// How the viewer reads a one-finger drag (Android `GestureMode`).
enum ViewerGestureMode: Sendable, Equatable {
    case undecided
    /// Pinch and pan the image.
    case transform
    /// The swipe down to close.
    case dismiss
    /// The sideways swipe between pages.
    case page
    /// Someone else has the gesture (the foil light's touch and hold), or there is nothing to do with it.
    case ignored

    /// The mode for a drag past the touch slop: pan while zoomed, close on a mostly vertical drag, else turn the page
    /// (if there is another one).
    static func decide(translation: CGSize, zoomed: Bool, pages: Int, foilHeld: Bool) -> ViewerGestureMode {
        if foilHeld { return .ignored }
        if zoomed { return .transform }
        if abs(translation.height) > abs(translation.width) { return .dismiss }
        return pages > 1 ? .page : .ignored
    }
}

/// Scale and offset when a pinch began; the pinch zooms from there around its start point.
struct ViewerPinchStart: Equatable {
    var scale: CGFloat
    var offset: CGPoint
}

/// What VoiceOver gets for the shown page: its description (or why it failed), the zoom and pan actions (#221: panning
/// was touch-only, so a zoomed card's corners were out of reach), paging by three-finger swipe and the escape gesture to
/// close. A failed page says so instead of describing a picture that isn't there, and offers no zoom.
private struct ViewerAccessibility: ViewModifier {
    let label: String
    let failed: Bool
    let canZoomIn: Bool
    let zoomed: Bool
    /// Which of the pan steps (left, right, up, down) would still move the image.
    let pans: [Bool]
    let onZoomIn: () -> Void
    let onZoomReset: () -> Void
    let onPan: (Int) -> Void
    let onPage: (Int) -> Void
    let onEscape: () -> Void

    private static let panKeys: [String.LocalizationValue] = ["viewer_pan_left", "viewer_pan_right", "viewer_pan_up", "viewer_pan_down"]

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(failed ? [] : .isImage)
            .accessibilityActions {
                if !failed, canZoomIn {
                    Button(String(localized: "viewer_zoom_in"), action: onZoomIn)
                }
                if !failed, zoomed {
                    Button(String(localized: "viewer_zoom_reset"), action: onZoomReset)
                    // Only the directions that can still move are offered, so none reports a move at an edge (#250).
                    ForEach(Array(pans.enumerated()).filter(\.element).map(\.offset), id: \.self) { index in
                        Button(String(localized: Self.panKeys[index])) { onPan(index) }
                    }
                }
            }
            .accessibilityScrollAction { edge in
                guard !zoomed else { return }
                switch edge {
                case .trailing: onPage(1)
                case .leading: onPage(-1)
                default: break
                }
            }
            .accessibilityAction(.escape, onEscape)
    }
}

/// The close button and the name of the shown image, on the dark surface; never animated (ADR 0014). `foilNote` says
/// that the light over the card is simulated (ADR 0015), so a screenshot or recording carries it too; `foilHint` says
/// how to move it by touch.
private struct ViewerBar: View {
    let label: String
    let position: String?
    let foilNote: String?
    let foilHint: String?
    let onClose: () -> Void

    /// The scrim under the bar fades out over this much padding below the bar's content.
    private static let scrimFade = Spacing.lg

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: onClose) {
                PearlIconView(.close)
                    .frame(width: Spacing.touchTarget, height: Spacing.touchTarget)
                    .contentShape(Circle())
                    .focusRing(Circle())
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
            .foregroundStyle(PearlCamera.content)
            .accessibilityLabel(Text("action_close"))

            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: label)
                    .pearlText(.titleSmall)
                    .foregroundStyle(PearlCamera.content)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                ForEach([position, foilNote, foilHint].compactMap { $0 }, id: \.self) { line in
                    Text(verbatim: line)
                        .pearlText(.bodySmall)
                        .foregroundStyle(PearlCamera.muted)
                }
            }
            .padding(.leading, Spacing.xs)
            .padding(.trailing, Spacing.lg)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.xs)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Self.scrimFade)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            // A dark scrim under the bar and the status bar: zoomed art passes behind them, and Close and the foil note
            // must keep their contrast over a bright card (#250). At least 85 % behind the whole bar, fading only in
            // the padding under it.
            GeometryReader { proxy in
                let height = proxy.size.height
                let fadeFrom = height > 0 ? min(max((height - Self.scrimFade) / height, 0), 1) : 0
                LinearGradient(
                    stops: [
                        .init(color: PearlCamera.background.opacity(0.92), location: 0),
                        .init(color: PearlCamera.background.opacity(0.85), location: fadeFrom),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea(edges: [.top, .horizontal])
            .accessibilityHidden(true)
        }
    }
}

/// The viewer's texts that are built, not just looked up.
enum CardViewerLabels {
    /// "2 of 3".
    static func position(_ page: Int, of count: Int) -> String {
        String(format: String(localized: "viewer_position"), page, count)
    }

    /// "Simulated holo light" / "Simulated reverse holo light".
    static func foilNote(_ finish: FoilFinish) -> String {
        switch finish {
        case .holo: String(localized: "viewer_foil_holo")
        case .reverseHolo: String(localized: "viewer_foil_reverse_holo")
        }
    }

    /// Why a page shows no image: own photos are on the device, so a connection is not the reason.
    static func failed(ownPhoto: Bool) -> String {
        ownPhoto ? String(localized: "viewer_photo_failed") : String(localized: "viewer_image_failed")
    }
}

extension View {
    /// Presents the card viewer full screen while `presentation` is set, and clears it when the viewer closes. The
    /// cover's own slide is switched off for closing: the swipe down already slid the card away.
    func cardViewer(_ presentation: Binding<CardViewerPresentation?>) -> some View {
        fullScreenCover(item: presentation) { request in
            CardViewer(images: request.images, initialPage: request.initialPage) {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { presentation.wrappedValue = nil }
            }
            .presentationBackground(.clear)
        }
    }
}
