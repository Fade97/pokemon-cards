// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import PhotosUI
import SwiftUI

/// Port of `LabScreen.kt` (route `lab`): live camera recognition with every intermediate result, for testing the model
/// on real cards. The camera view shows the whole analysed frame with a card guide; only the guide area is searched. A
/// card is shown as identified when its similarity reaches the minimum. Candidates, timings and thresholds sit under
/// "Details". A photo (shutter or library) runs the same pipeline; the real-photo evaluation runs a labelled folder.
struct LabScreen: View {
    let model: LabViewModel
    /// The camera, on a device; nil on the simulator, whose still frames the view model mirrors.
    var controller: CameraController?
    @Binding var pickerItem: PhotosPickerItem?
    let onBack: () -> Void
    var onToggleTorch: () -> Void = {}
    var onFocus: () -> Void = {}
    var onCameraAccess: () -> Void = {}
    /// Lays the screen out at its full height without scroll views, for `ImageRenderer`.
    var scrollable = true

    var body: some View {
        DetailScaffold(title: LabText.tr("scan_lab_title"), onBack: onBack) {
            VStack(spacing: 0) {
                camera
                panel
            }
        }
    }

    @ViewBuilder
    private var camera: some View {
        let box = LabCameraBox(
            model: model, controller: controller, pickerItem: $pickerItem, snapshot: !scrollable,
            onToggleTorch: onToggleTorch, onFocus: onFocus, onCameraAccess: onCameraAccess
        )
        if scrollable {
            box.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            box.frame(maxWidth: .infinity).frame(height: 380)
        }
    }

    /// Result below the camera; "Details" adds candidates, timings and the lab settings (scrollable).
    @ViewBuilder
    private var panel: some View {
        let result = model.still.map(\.result) ?? (model.still == nil ? model.live.result : nil)
        let identified = result.map { $0.best.similarity >= model.minSimilarity } ?? false
        let content = VStack(alignment: .leading, spacing: 0) {
            ResultPanel(
                result: result,
                identified: identified,
                stable: model.still != nil ? identified : model.live.stable,
                outdated: model.still == nil && model.live.outdated,
                details: model.detailsExpanded,
                onToggleDetails: { model.detailsExpanded.toggle() },
                message: model.still?.error ?? model.still?.savedTo.map { LabText.format("scan_lab_saved", $0) }
            )
            if model.detailsExpanded { LabSettings(model: model, snapshot: !scrollable) }
        }
        if scrollable {
            ScrollView { content }
                .frame(height: model.detailsExpanded ? 380 : 150)
                .scrollDismissesKeyboard(.interactively)
        } else {
            content
        }
    }
}

/// The picture area: the camera (or the photo) with the guide and outline, the status pill and the controls.
private struct LabCameraBox: View {
    let model: LabViewModel
    let controller: CameraController?
    @Binding var pickerItem: PhotosPickerItem?
    /// Draws the gallery button without the platform picker, which `ImageRenderer` cannot draw.
    let snapshot: Bool
    let onToggleTorch: () -> Void
    let onFocus: () -> Void
    let onCameraAccess: () -> Void

    private var cameraBlocked: Bool {
        if let controller { return controller.permission.state != .authorized }
        return false
    }

    var body: some View {
        ZStack {
            PearlCamera.background
            if case let .failed(message) = model.engineState {
                notice(LabText.format("scan_lab_packs_missing", message))
            } else if let still = model.still {
                stillPicture(still)
            } else if cameraBlocked, let state = controller?.permission.state {
                permission(state)
            } else {
                livePicture
            }
            VStack {
                HStack {
                    status
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                controls
            }
            .padding(8)
        }
        .clipped()
    }

    // MARK: Pictures

    @ViewBuilder
    private var livePicture: some View {
        let live = model.live
        if let controller {
            CameraPreviewView(controller: controller, scaling: .fit)
        } else if let image = model.liveImage {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
        }
        if live.frameWidth > 0 {
            LabFrameOverlay(
                frameWidth: live.frameWidth, frameHeight: live.frameHeight,
                guide: ScanGuide.forFrame(width: live.frameWidth, height: live.frameHeight).box,
                outline: live.outline?.quad, outlineColor: liveOutlineColor(live)
            )
        }
        // Over the picture, under the buttons: a tap anywhere refocuses on the guide.
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: onFocus)
            .accessibilityHidden(true)
    }

    private func stillPicture(_ still: LabStillState) -> some View {
        ZStack {
            Image(decorative: still.photo, scale: 1).resizable().scaledToFit()
            if let result = still.result {
                LabFrameOverlay(
                    frameWidth: result.frameWidth, frameHeight: result.frameHeight,
                    guide: still.usedGuide
                        ? ScanGuide.forFrame(width: result.frameWidth, height: result.frameHeight).box : nil,
                    outline: result.quad, outlineColor: stillOutlineColor(result)
                )
            }
        }
    }

    /// Green: identified and stable; blue: identified; faint white: outline rejected or match too weak.
    private func liveOutlineColor(_ live: LabLiveState) -> Color {
        if live.outdated { return PearlCamera.faint }
        return live.stable ? PearlCamera.done : PearlCamera.reading
    }

    private func stillOutlineColor(_ result: LabResult) -> Color {
        if !result.found { return PearlCamera.warning }
        return result.best.similarity >= model.minSimilarity ? PearlCamera.done : PearlCamera.faint
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .pearlText(.bodyMedium)
            .foregroundStyle(PearlCamera.content)
            .padding(18)
    }

    private func permission(_ state: CameraPermissionState) -> some View {
        VStack(spacing: Spacing.md) {
            Text(LabText.tr("scan_camera_rationale"))
                .pearlText(.bodyMedium)
                .foregroundStyle(PearlCamera.content)
                .multilineTextAlignment(.center)
            if let title = state.actionTitle {
                LabControl(String(localized: title), kind: .primary, action: onCameraAccess)
            }
        }
        .padding(18)
    }

    // MARK: Status and controls

    @ViewBuilder
    private var status: some View {
        let text = LabText.status(
            engine: model.engineState, live: model.live, still: model.still, paused: model.paused,
            minSimilarity: model.minSimilarity, backend: model.backend
        )
        if !text.isEmpty {
            Text(text)
                .pearlText(.labelMedium)
                .foregroundStyle(PearlCamera.content)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .cameraScrim(in: RoundedRectangle.pearl(PearlShapes.small))
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if model.still != nil {
                LabControl(LabText.tr("scan_lab_back_to_live"), kind: .primary) { model.backToLive() }
            } else {
                LabControl(LabText.tr(model.paused ? "scan_lab_resume" : "scan_lab_pause"), kind: .tonal) {
                    model.setPaused(!model.paused)
                }
                LabControl(LabText.tr("scan_lab_capture"), kind: .primary) { Task { await model.capture() } }
                if controller?.hasTorch == true {
                    LabControl(LabText.tr(controller?.isTorchOn == true ? "scan_lab_torch_off" : "scan_lab_torch"), kind: .tonal, action: onToggleTorch)
                }
            }
            if snapshot {
                LabControlLabel(text: LabText.tr("scan_lab_gallery"), kind: .tonal)
            } else {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    LabControlLabel(text: LabText.tr("scan_lab_gallery"), kind: .tonal)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Camera buttons

enum LabControlKind {
    case primary, tonal
}

/// A compact button over the camera (Android `Button` / `FilledTonalButton` with 14 × 8 padding).
private struct LabControlLabel: View {
    let text: String
    let kind: LabControlKind

    var body: some View {
        Text(text)
            .pearlText(.labelLarge)
            .lineLimit(1)
            .foregroundStyle(kind == .primary ? Pearl.onPrimary : Pearl.onSecondaryContainer)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .background(
                kind == .primary ? Pearl.primary : Pearl.secondaryContainer,
                in: RoundedRectangle.pearl(PearlShapes.medium)
            )
            .contentShape(Rectangle())
    }
}

private struct LabControl: View {
    private let text: String
    private let kind: LabControlKind
    private let action: () -> Void

    init(_ text: String, kind: LabControlKind, action: @escaping () -> Void) {
        self.text = text
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button(action: action) { LabControlLabel(text: text, kind: kind) }
            .buttonStyle(.plain)
    }
}

// MARK: - Host

/// Owns the view model and the frame source (the camera on a device, still frames on the simulator) and wires them.
struct LabHost: View {
    @State private var model: LabViewModel
    @State private var source: (any FrameSource)?
    @State private var pickerItem: PhotosPickerItem?
    @Environment(\.scenePhase) private var scenePhase
    private let onBack: () -> Void
    /// The installed packs' snapshot (`PackManager.installedKey`); a change loads the engine again.
    private let packsKey: String?

    init(loader: @escaping LabEngineLoader, packsKey: String? = nil, onBack: @escaping () -> Void) {
        _model = State(initialValue: LabViewModel(loader: loader))
        self.packsKey = packsKey
        self.onBack = onBack
    }

    private var controller: CameraController? { source as? CameraController }

    var body: some View {
        LabScreen(
            model: model, controller: controller, pickerItem: $pickerItem, onBack: onBack,
            onToggleTorch: { controller?.toggleTorch() },
            onFocus: { controller?.focusOnGuide() },
            onCameraAccess: requestCamera
        )
        .task(id: packsKey) { await model.start(packsKey: packsKey) }
        .onAppear(perform: startSource)
        .onDisappear { source?.stop() }
        .onChange(of: scenePhase) { _, phase in source?.setSceneActive(phase == .active) }
        .onChange(of: model.paused) { _, _ in syncPause() }
        .onChange(of: model.still != nil) { _, _ in syncPause() }
        .onChange(of: controller?.isTorchOn) { _, on in model.setTorch(on ?? false) }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await model.recognize(imageData: data) }
                pickerItem = nil
            }
        }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }

    private func startSource() {
        let made = source ?? FrameSourceFactory.make(mode: .live)
        source = made
        model.mirrorFrames = !(made is CameraController)
        made.setSceneActive(scenePhase == .active)
        // No throttle: the Lab shows what the engine manages (the frame source still waits for the previous frame).
        made.setAnalysisMode(.gpu)
        let model = model
        made.start { buffer, area in
            await model.analyze(ScanPixelBuffer(value: buffer), area: area)
        }
        syncPause()
    }

    private func syncPause() {
        source?.setPaused(model.paused || model.still != nil)
    }

    private func requestCamera() {
        guard let controller else { return }
        if let url = controller.permission.state.settingsURL {
            UIApplication.shared.open(url)
        } else {
            Task { await controller.requestPermission() }
        }
    }
}
