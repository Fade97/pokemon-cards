// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UIKit

/// Live scan (DESIGN.md, Recognition; Pearl scanner, #98), route `scan/home`. Port of `ui/scan/ScanScreen.kt`: no
/// shutter. A card held in the guide is added to All Cards as soon as its number confirms it, unsure cards go to
/// Review, and the camera never stops for either. A chip in the tray picks a custom collection the scans go into as well
/// (#139). The camera area says what is happening (searching, reading, added, saved for review, not recognized, paused,
/// camera error); the tray below shows the count, the review queue and the latest card with its finish, edition and
/// condition, plus Undo.
struct ScanView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(AppSettingsStore.self) private var environmentSettings: AppSettingsStore?
    @Environment(\.scanServices) private var environmentServices
    /// Without a container (previews): the session lives as long as this view.
    @State private var localKeeper = ScanSessionKeeper()

    var body: some View {
        let settings = container?.settings ?? environmentSettings ?? AppSettingsStore(defaults: .standard)
        let services = environmentServices ?? container?.scanServices ?? .none
        let packs: (any ScanPackSource)? = container?.scanPacks ?? container?.packManager
        let makeSource: @MainActor () -> any FrameSource = { [container] in
            container?.makeFrameSource(.live, []) ?? FrameSourceFactory.make(mode: .live)
        }
        let identity = ScanHostIdentity(services: services, packs: packs)
        // The session outlives this view (review d5b): the iPad's split view rebuilds its detail on every destination
        // change, and the scan session, its tray and its engine must still be there when Scan comes back, as they are
        // in the iPhone's tab view.
        let session = (container?.scanSessionKeeper ?? localKeeper).session(for: identity) {
            ScanSession(model: ScanViewModel(services: services, settings: settings, packs: packs))
        }
        ScanHost(session: session, makeSource: makeSource, actions: ScanActions(router: router))
            // The services arrive after the first frame: a screen built for the old ones starts over.
            .id(identity)
    }
}

/// The Scan screen's state that lives as long as the app's scan session, not as long as the view: the view model
/// (tray, session id, engine) and the frame source (a camera session is too heavy to build on every appearance).
@MainActor
final class ScanSession {
    let model: ScanViewModel
    var source: (any FrameSource)?

    init(model: ScanViewModel) {
        self.model = model
    }
}

/// Keeps the one `ScanSession` of the app (`AppContainer.scanSessionKeeper`), rebuilt only when the services change.
@MainActor
final class ScanSessionKeeper {
    private var identity: AnyHashable?
    private var current: ScanSession?

    func session(for identity: some Hashable, make: () -> ScanSession) -> ScanSession {
        let key = AnyHashable(identity)
        if let current, self.identity == key { return current }
        current?.model.detach()
        let made = make()
        self.identity = key
        current = made
        return made
    }
}

/// Which services a `ScanHost` was built for: the slots are filled once at start, so their presence is enough.
struct ScanHostIdentity: Hashable {
    let slots: [Bool]
    let packs: ObjectIdentifier?

    @MainActor
    init(services: ScanServices, packs: (any ScanPackSource)?) {
        slots = [services.scans != nil, services.reviewQueue != nil, services.collections != nil, services.prices != nil,
                 services.milestones != nil, services.contributions != nil]
        self.packs = packs.map { ObjectIdentifier($0) }
    }
}

/// Where the Scan screen leads (`CardIndexApp.kt`: Review and the Lab open above Scan; Collections, a set, a card and
/// the languages leave the tab).
struct ScanActions {
    var openReview: () -> Void = {}
    var openLab: (() -> Void)? = nil
    var openLanguages: () -> Void = {}
    var openCollections: () -> Void = {}
    var openSet: (String) -> Void = { _ in }
    var openCard: (RefCard) -> Void = { _ in }

    @MainActor
    init(router: AppRouter?) {
        openReview = { router?.navigate(.review) }
        #if DEBUG
        // The lab is a test bench for the models; release builds don't offer it.
        openLab = { router?.navigate(.lab) }
        #endif
        openLanguages = { router?.navigateTopLevel(.settings) }
        openCollections = { router?.navigateTopLevel(.collections) }
        openSet = { router?.open(.set(setId: $0, languages: [])) }
        openCard = { router?.open(.collectionsCard(cardId: $0.cardId, language: $0.lang)) }
    }

    init() {}
}

/// The camera as the screen shows it: permission, problems and the light.
struct ScanCameraStatus: Equatable {
    var permission: CameraPermissionState = .authorized
    var problem: ScanCameraProblem? = nil
    var hasTorch = false
    var torchOn = false
    /// Asking for the camera is running (the system alert is up).
    var requesting = false
}

/// Shows the session's view model and runs its frame source while the camera picture is on screen.
private struct ScanHost: View {
    private let session: ScanSession
    /// Mirrors `session.source`, so the view updates once the source is made.
    @State private var source: (any FrameSource)?
    /// Between `onAppear` and `onDisappear`: Scan is the screen on top of its stack and its tab or destination is shown.
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase
    private let actions: ScanActions
    private let makeSource: @MainActor () -> any FrameSource

    init(session: ScanSession, makeSource: @escaping @MainActor () -> any FrameSource, actions: ScanActions) {
        self.session = session
        _source = State(initialValue: session.source)
        self.makeSource = makeSource
        self.actions = actions
    }

    private var model: ScanViewModel { session.model }
    private var camera: CameraController? { source as? CameraController }

    /// The frame source, made on first need and kept with the session (the camera also reports the permission).
    private func ensureSource() -> any FrameSource {
        if let current = session.source { return current }
        let made = makeSource()
        session.source = made
        source = made
        return made
    }

    /// Capture runs only while the picture shows and recognition can use it (review d5b): not behind the pack wait,
    /// the no-languages or engine-failed message, the permission message, another tab or a screen pushed over Scan.
    private func wantsCapture(_ status: ScanCameraStatus) -> Bool {
        ScanCaptureGate.wantsCapture(onScreen: onScreen, engine: model.engineState, permission: status.permission)
    }

    private func updateCapture(_ wants: Bool) {
        if wants {
            let current = ensureSource()
            if !model.isAttached { model.attach(current) }
        } else if model.isAttached {
            model.detach()
        }
    }

    private var cameraStatus: ScanCameraStatus {
        guard let camera else { return ScanCameraStatus() }
        return ScanCameraStatus(
            permission: camera.permission.state,
            problem: ScanCameraProblem(camera.status),
            hasTorch: camera.hasTorch,
            torchOn: camera.isTorchOn,
            requesting: camera.permission.isRequesting
        )
    }

    var body: some View {
        let status = cameraStatus
        let live = model.isLive && status.permission == .authorized
        ScanScreen(
            model: model,
            camera: status,
            actions: actions,
            onRequestPermission: { Task { await camera?.requestPermission() } },
            onRefocus: { camera?.focusOnGuide() },
            onToggleTorch: { camera?.toggleTorch() }
        ) {
            if let camera {
                CameraPreviewView(controller: camera, scaling: .fit)
            } else if source != nil {
                ScanStillPreview()
            }
        }
        // No bar above the camera: on Android the camera area starts right under the status bar. Its dark ground runs
        // up behind the status bar (#218); iOS can't turn only this screen's status-bar icons light without a bar, so
        // the live camera hides the status bar, as the system camera does, instead of losing a bar's height.
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(live)
        .task { await model.run() }
        .task(id: model.packs?.installedKey) { await model.loadEngineIfNeeded() }
        .onAppear {
            // The camera reports the permission, so it exists before capture may start.
            _ = ensureSource()
            onScreen = true
        }
        .onDisappear { onScreen = false }
        // Coming back from Settings (or a revoked permission), the engine settling or failing, the screen showing or
        // leaving: capture follows without a restart.
        .onChange(of: wantsCapture(status), initial: true) { _, wants in updateCapture(wants) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            let active = phase == .active
            if !active { model.invalidateFrames() }
            source?.setSceneActive(active)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            camera?.permission.refresh()
        }
    }
}

/// When the Scan screen's frame source runs (review d5b).
enum ScanCaptureGate {
    /// The camera picture is on screen (`ScanLive` shows for a loading or ready engine with the permission) and the
    /// screen is the one the user sees.
    static func wantsCapture(onScreen: Bool, engine: ScanEngineState, permission: CameraPermissionState) -> Bool {
        guard onScreen, permission == .authorized else { return false }
        switch engine {
        case .loading, .ready: return true
        case .failed, .noLanguages: return false
        }
    }
}

/// The simulator's stand-in for the camera picture: the bundled demo frame the still-image source analyses, shown
/// aspect-fit like the camera preview.
private struct ScanStillPreview: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "CameraDemoFrame", withExtension: "png"),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
        } else {
            PearlCamera.background
        }
    }
}

/// The screen itself, free of the camera hardware: `preview` is the picture (the camera layer, a still image in the
/// simulator and in screenshots). `scrollable` false lays the tray out at its full height (`ImageRenderer` draws no
/// scroll views); `staticHalo` pins the reveal's halo for screenshots.
struct ScanScreen<Preview: View>: View {
    let model: ScanViewModel
    let camera: ScanCameraStatus
    let actions: ScanActions
    var onRequestPermission: () -> Void = {}
    var onRefocus: () -> Void = {}
    var onToggleTorch: () -> Void = {}
    var scrollable = true
    var staticHalo: Double? = nil
    @ViewBuilder let preview: () -> Preview

    @Environment(\.openURL) private var openURL

    var body: some View {
        let live = model.isLive && camera.permission == .authorized
        ZStack {
            (live ? PearlCamera.background : Pearl.background).ignoresSafeArea()
            switch model.engineState {
            case let .failed(message):
                ScanMessage(scrollable: scrollable) {
                    StatusNotice(ScanLabels.string("scan_engine_failed", message), tone: .error)
                    if let openLab = actions.openLab { SecondaryButton(ScanLabels.string("scan_open_lab"), action: openLab) }
                }
            case let .noLanguages(broken):
                ScanMessage(scrollable: scrollable) {
                    if let wait = model.packWait {
                        ScanPackWaitNotice(wait: wait)
                    } else {
                        StatusNotice(ScanLabels.string("scan_no_languages"), tone: .warning)
                    }
                    if !broken.isEmpty {
                        let names = broken.sorted().map { ScanLabels.languageName($0) }.joined(separator: ", ")
                        StatusNotice(ScanLabels.string("scan_broken_languages", names), tone: .error)
                    }
                    PrimaryButton(ScanLabels.string("scan_open_languages"), action: actions.openLanguages)
                    if let openLab = actions.openLab { SecondaryButton(ScanLabels.string("scan_open_lab"), action: openLab) }
                }
            case .loading, .ready:
                if camera.permission == .authorized {
                    ScanLive(model: model, camera: camera, actions: actions, onRefocus: onRefocus,
                             onToggleTorch: onToggleTorch, scrollable: scrollable, staticHalo: staticHalo, preview: preview)
                } else {
                    permissionMessage
                }
            }
        }
    }

    /// iOS asks for the camera once; after a no, only the Settings app can turn it on (Android asks again first).
    private var permissionMessage: some View {
        ScanMessage(scrollable: scrollable) {
            if let message = camera.permission.message {
                StatusNotice(String(localized: message), tone: camera.permission == .notDetermined ? .info : .warning)
            }
            if let action = camera.permission.actionTitle {
                PrimaryButton(String(localized: action), enabled: !camera.requesting, fillWidth: true) {
                    if let url = camera.permission.settingsURL {
                        openURL(url)
                    } else {
                        onRequestPermission()
                    }
                }
            }
        }
    }
}

/// A full-screen state instead of the camera: title, notices and actions, scrollable for large text.
private struct ScanMessage<Content: View>: View {
    var scrollable = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        let column = VStack(alignment: .leading, spacing: Spacing.md) {
            Text(ScanLabels.string("scan_title"))
                .pearlText(.headlineMedium)
                .foregroundStyle(Pearl.onSurface)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        if scrollable {
            ScrollView { column }
        } else {
            column.frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// The first languages are downloading or waiting for a network: scanning starts when they are in.
struct ScanPackWaitNotice: View {
    let wait: PackWait

    var body: some View {
        let text: String = switch wait {
        case let .downloading(done, total) where total > 0:
            ScanLabels.string("scan_packs_downloading", ScanLabels.fileSize(done), ScanLabels.fileSize(total))
        case .downloading: ScanLabels.string("scan_packs_starting")
        case .installing: ScanLabels.string("scan_packs_installing")
        case let .waiting(wifiOnly): ScanLabels.string(wifiOnly ? "scan_packs_waiting_wifi" : "scan_packs_waiting")
        }
        StatusNotice(text)
        if case let .downloading(done, total) = wait {
            // Before the first file starts there is no total yet: an empty track, as the bar has nothing to show.
            ScanProgressBar(fraction: total > 0 ? Double(done) / Double(total) : 0)
                .accessibilityValue(total > 0 ? "\(Int(100 * Double(done) / Double(total))) %" : "")
        }
    }
}

/// Which sheet the tray has open.
private enum ScanSheet: Identifiable, Hashable {
    case receipt, target
    case variant(copyId: Int64)

    var id: Self { self }
}

/// The camera with its overlay and readings, the button strip under it and the tray.
private struct ScanLive<Preview: View>: View {
    let model: ScanViewModel
    let camera: ScanCameraStatus
    let actions: ScanActions
    let onRefocus: () -> Void
    let onToggleTorch: () -> Void
    let scrollable: Bool
    let staticHalo: Double?
    let preview: () -> Preview

    @State private var focusTaps = 0
    @State private var halo = 0.0
    @State private var playedHalo: Int64 = 0
    @State private var sheet: ScanSheet?
    @State private var haptics = ScanHaptics()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            if typeSize.isAccessibilitySize && scrollable {
                // At the accessibility sizes the reading alone is taller than the screen: the camera keeps a share of
                // it, and the reading, the buttons and the tray scroll under it, instead of squeezing each other out.
                ScrollView {
                    VStack(spacing: 0) {
                        cameraArea(readings: false)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(proxy.size.height * 0.4, 200))
                            .clipped()
                            .background(PearlCamera.background)
                        reading
                            .padding(.horizontal, Spacing.gutter)
                            .padding(.vertical, Spacing.md)
                            .frame(maxWidth: .infinity)
                            .background(PearlCamera.background)
                        buttonStrip
                        tray(maxHeight: 0, inline: true)
                    }
                }
                .background(PearlCamera.background)
            } else {
                VStack(spacing: 0) {
                    cameraArea(readings: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .background(PearlCamera.background)
                    // Under the picture, not over it: over it, the buttons covered the guide's lower edge, where the
                    // collector number sits (#218).
                    buttonStrip
                    // The preview keeps at least about half the screen; a tall tray (large text) scrolls instead.
                    tray(maxHeight: proxy.size.height * 0.5)
                }
            }
        }
        .onChange(of: model.tray) { before, after in
            feel(before, after)
            // Android's live regions: a card added, saved for review, found valuable or taken back is said aloud.
            if let text = ScanAnnouncements.text(before, after, primary: model.priceSource) { ScanAnnouncements.post(text) }
        }
        .onChange(of: model.milestone) { before, after in
            // A set milestone (#169) gets its own, stronger feel, once per milestone.
            if let after, after != before { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
        }
        .task(id: haloDecision) { await playHalo(haloDecision) }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .escapeDismisses()
                .presentationDragIndicator(.visible)
                .presentationDetents(sheet == .receipt ? [.large] : [.medium, .large])
        }
    }

    // MARK: Camera

    /// The readings under the status chip, as the camera area stacks them.
    private var reading: some View {
        ScanCameraReading(
            engine: model.engineState, viewfinder: model.viewfinder, hit: model.hit, priceSource: model.priceSource,
            paused: model.paused, problem: camera.problem, onResume: { model.setPaused(false) }
        )
    }

    /// `readings` false leaves the reading to the caller (it sits under the picture, not over it).
    private func cameraArea(readings: Bool) -> some View {
        let viewfinder = model.viewfinder
        return ZStack {
            // The picture itself says nothing a screen reader could use; the status, the reading and the tray do.
            preview()
                .accessibilityHidden(true)
            if viewfinder.frameWidth > 0 {
                ScanFrameOverlay(
                    frameWidth: viewfinder.frameWidth,
                    frameHeight: viewfinder.frameHeight,
                    guide: ScanGuide.forFrame(width: viewfinder.frameWidth, height: viewfinder.frameHeight).box,
                    // A paused camera shows no live outline: nothing is being read.
                    outline: model.paused ? nil : viewfinder.outline,
                    outlineColor: scanOutlineColor(viewfinder.hint),
                    halo: staticHalo ?? halo
                )
            }
            // Over the picture, under the readings: a tap anywhere refocuses on the guide (#197). VoiceOver gets the same
            // as a named button, since the hint tells everyone to tap it (#218).
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    onRefocus()
                    focusTaps += 1
                }
                .accessibilityElement()
                .accessibilityLabel(ScanLabels.string("scan_refocus"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    onRefocus()
                    focusTaps += 1
                }
            ScanFocusCue(taps: focusTaps)
            // The status chip, then the reading under it: stacked, so a larger font moves the reading down (#218).
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ScanLiveStatus(paused: model.paused, ready: !model.engineState.isLoading, cameraOff: camera.problem != nil)
                if readings {
                    reading
                        .padding(.horizontal, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var buttonStrip: some View {
        // The buttons go under each other at the accessibility sizes: side by side, their words broke by letters.
        let strip = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return strip {
            ScanCameraButton(
                title: ScanLabels.string(model.paused ? "scan_resume" : "scan_pause"),
                icon: model.paused ? .play : .pause
            ) { model.setPaused(!model.paused) }
            // Only on a camera with a light, and off while the camera reports an error (#250).
            if camera.hasTorch {
                ScanCameraButton(title: ScanLabels.string(camera.torchOn ? "scan_light_off" : "scan_light"),
                                 enabled: camera.problem == nil, action: onToggleTorch)
            }
            if let openLab = actions.openLab {
                ScanCameraButton(title: ScanLabels.string("scan_open_lab"), action: openLab)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(PearlCamera.background)
    }

    // MARK: Tray

    /// `inline`: laid out at its full height inside a scroll view of the screen's own.
    private func tray(maxHeight: CGFloat, inline: Bool = false) -> some View {
        let scrolls = scrollable && !inline
        let content = ScanTrayContent(
            model: model,
            onOpenReview: actions.openReview,
            onOpenCollections: actions.openCollections,
            onOpenSet: actions.openSet,
            onOpenCard: actions.openCard,
            onChangeVariant: { sheet = .variant(copyId: $0.copyId) },
            onChooseTarget: { sheet = .target },
            onOpenReceipt: { sheet = .receipt }
        )
        let shape = UnevenRoundedRectangle(topLeadingRadius: PearlShapes.extraLarge, topTrailingRadius: PearlShapes.extraLarge,
                                           style: .circular)
        return Group {
            if scrolls {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content }
                }
            } else {
                content
            }
        }
        .frame(maxHeight: scrolls ? maxHeight : nil)
        .fixedSize(horizontal: false, vertical: !scrolls)
        .background(Pearl.surface, in: shape)
        // The sheet's rounded top gets a hairline: in dark mode the page and the camera ground are nearly the same
        // (#221). Only the top, so it never doubles the tab bar's own line below.
        .overlay {
            shape.stroke(Pearl.outlineVariant, lineWidth: 1)
                .mask(alignment: .top) { Rectangle().frame(height: 22) }
                .allowsHitTesting(false)
        }
        // On the camera's dark ground, so the tray's rounded top corners show under the button strip (#218).
        .background(PearlCamera.background)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ScanSheet) -> some View {
        switch sheet {
        case .receipt:
            ScanReceiptSheet(model: model) { self.sheet = nil }
        case .target:
            ScanTargetSheet(collections: model.collections, chosenId: model.target?.id) { id in
                model.chooseTarget(id)
                self.sheet = nil
            }
        case let .variant(copyId):
            // The latest version of that copy's choices, so chips update while the sheet is open.
            if let added = model.tray.history.compactMap(\.asAdded).first(where: { $0.copyId == copyId }) {
                ScanVariantSheet(added: added, onChoose: { model.chooseVariant(copyId: copyId, $0) }, onDone: { self.sheet = nil })
            }
        }
    }

    // MARK: Reveal

    /// The decision whose valuable halo shows now, if any (#168).
    private var haloDecision: Int64? {
        let hit = model.hit
        guard HitFeel.showsValueHalo(hit, hint: model.viewfinder.hint, primary: model.priceSource, reducedMotion: reduceMotion)
        else { return nil }
        return hit?.decision
    }

    /// In, a short hold, out, about 1.2 s, once per decision. The next decision or the card leaving the frame stops it at
    /// once, and a card that moves and settles again doesn't replay it.
    private func playHalo(_ decision: Int64?) async {
        guard let decision, decision != playedHalo else {
            halo = 0
            return
        }
        playedHalo = decision
        halo = 0
        withAnimation(.easeIn(duration: 0.15)) { halo = 1 }
        do {
            try await Task.sleep(for: ScanRevealTiming.haloIn + ScanRevealTiming.haloHold)
        } catch {
            halo = 0
            return
        }
        withAnimation(.easeOut(duration: 0.6)) { halo = 0 }
    }

    /// Only a new decision buzzes (or a price that makes the hit on screen valuable); Undo and coming back to the screen
    /// don't. Each kind of hit has its own feel, so the hand can tell them apart without looking (#161, #162, #168).
    private func feel(_ before: ScanTray, _ after: ScanTray) {
        let onScreen = hitFor(after.latest, decision: model.viewfinder.decision) != nil
        switch HitFeel.between(before, after, primary: model.priceSource, hitOnScreen: onScreen) {
        case nil: break
        case .queued?: UISelectionFeedbackGenerator().selectionChanged()
        case .wishlist?: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .added?: haptics.added()
        // Two quick pulses; the next decision cancels the second one rather than waiting for it.
        case .valuable?: haptics.reveal()
        }
    }
}
