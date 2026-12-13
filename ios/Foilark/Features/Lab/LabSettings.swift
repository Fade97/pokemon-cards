// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UniformTypeIdentifiers

/// Lab switches and thresholds, under "Details" (Android `LabSettings` in `ResultPanel.kt`), plus what only the iPhone
/// needs: the CPU/GPU switch and the real-photo evaluation.
struct LabSettings: View {
    @Bindable var model: LabViewModel
    /// Draws the sliders as plain tracks: `ImageRenderer` cannot draw the platform slider.
    var snapshot = false

    private var learnedAvailable: Bool {
        if case let .ready(info) = model.engineState { return info.hasLearnedDetector }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            BurstControls(model: model)
            chipRow(title: LabText.tr("scan_lab_detector")) {
                ChoiceChip(LabText.tr("scan_lab_detector_learned"), selected: model.detector == .learned, enabled: learnedAvailable) {
                    model.setDetector(.learned)
                }
                ChoiceChip(LabText.tr("scan_lab_detector_classic"), selected: model.detector == .classic) {
                    model.setDetector(.classic)
                }
            }
            chipRow(title: LabText.tr("scan_lab_backend")) {
                ChoiceChip(LabText.tr("scan_lab_backend_gpu"), selected: model.backendPreference == .gpu) {
                    Task { await model.setBackendPreference(.gpu) }
                }
                ChoiceChip(LabText.tr("scan_lab_backend_cpu"), selected: model.backendPreference == .cpu) {
                    Task { await model.setBackendPreference(.cpu) }
                }
            }
            Text(LabText.backendLine(
                backend: model.backend, preference: model.backendPreference, pending: model.metalPending,
                reason: model.metalReason
            ))
            .pearlText(.labelMedium.tabularFigures)
            .foregroundStyle(Pearl.onSurfaceVariant)
            chipRow(title: LabText.tr("scan_lab_languages")) {
                ForEach(model.availableLanguages, id: \.self) { lang in
                    ChoiceChip(lang.uppercased(), selected: model.languages.contains(lang)) { model.toggleLanguage(lang) }
                }
            }
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                ChoiceChip(LabText.tr("scan_lab_ocr"), selected: model.readNumber) { model.readNumber.toggle() }
                ChoiceChip(LabText.tr("scan_lab_save"), selected: model.saveCaptures) { model.saveCaptures.toggle() }
                // Photos only (shutter and gallery), learned outline only: the second pass runs the learned detector.
                ChoiceChip(LabText.tr("scan_lab_two_pass"), selected: model.twoPass, enabled: model.detector == .learned) {
                    model.twoPass.toggle()
                }
            }
            LabeledSlider(
                label: LabText.format("scan_lab_min_similarity", Double(model.minSimilarity)),
                value: Binding(get: { Double(model.minSimilarity) }, set: { model.minSimilarity = Float($0) }),
                range: 0.2...0.9, step: 0.05, snapshot: snapshot
            )
            if model.detector == .learned {
                LabeledSlider(
                    label: LabText.format("scan_lab_min_score", model.minScore), value: $model.minScore,
                    range: 0...0.3, step: 0.025, snapshot: snapshot
                )
            } else {
                LabeledSlider(
                    label: LabText.format("scan_lab_min_score", model.minScore), value: $model.minScore,
                    range: 0...0.7, step: 0.05, snapshot: snapshot
                )
            }
            RealPhotoSection(model: model)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chipRow<Chips: View>(title: String, @ViewBuilder chips: () -> Chips) -> some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Text(title).pearlText(.labelMedium).foregroundStyle(Pearl.onSurface)
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) { chips() }
        }
    }
}

private struct LabeledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var snapshot = false

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .pearlText(.labelMedium.tabularFigures)
                .foregroundStyle(Pearl.onSurface)
                .fixedSize(horizontal: true, vertical: false)
            if snapshot {
                track
            } else {
                Slider(value: $value, in: range, step: step)
                    .tint(Pearl.primary)
                    .accessibilityLabel(label)
            }
        }
        .frame(minHeight: Spacing.touchTarget)
    }

    /// The slider at rest: a track, its filled part and the thumb.
    private var track: some View {
        let fraction = min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Pearl.surfaceContainerHighest).frame(height: 4)
                Capsule().fill(Pearl.primary).frame(width: proxy.size.width * fraction, height: 4)
                Circle().fill(Pearl.primary).frame(width: 20, height: 20)
                    .offset(x: (proxy.size.width - 20) * fraction)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 28)
    }
}

/// Finish bursts (#144): pick the labels, hold a stable card in view, press Record and tilt the card slightly until the
/// frames are saved. Each burst is a folder below `BurstState.folder`.
private struct BurstControls: View {
    let model: LabViewModel

    var body: some View {
        let burst = model.burst
        let labels = burst.labels
        VStack(alignment: .leading, spacing: 2) {
            Text(LabText.tr("scan_lab_burst")).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
            chips(BurstFinish.allCases, selected: labels.finish, label: \.key) {
                model.setBurstLabels(BurstLabels(finish: $0, holder: labels.holder, light: labels.light))
            }
            chips(BurstHolder.allCases, selected: labels.holder, label: \.key) {
                model.setBurstLabels(BurstLabels(finish: labels.finish, holder: $0, light: labels.light))
            }
            chips(BurstLight.allCases, selected: labels.light, label: \.key) {
                model.setBurstLabels(BurstLabels(finish: labels.finish, holder: labels.holder, light: $0))
            }
            HStack(spacing: Spacing.sm) {
                if burst.recording == nil {
                    TextAction(LabText.tr("scan_lab_burst_record"), enabled: model.live.stable && !model.live.outdated) {
                        model.startBurst()
                    }
                } else {
                    TextAction(LabText.tr("scan_lab_burst_cancel")) { model.cancelBurst() }
                }
                Text(statusLine(burst))
                    .pearlText(.labelMedium.tabularFigures)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !model.lastBurstFiles.isEmpty, burst.recording == nil {
                    ShareLink(items: model.lastBurstFiles) {
                        Text(LabText.tr("scan_lab_burst_share"))
                    }
                    .buttonStyle(PearlTextButtonStyle(tint: Pearl.primary))
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func statusLine(_ burst: BurstState) -> String {
        if let recording = burst.recording {
            return LabText.format("scan_lab_burst_recording", recording, burst.frames, burst.card ?? "")
        }
        if let error = burst.error { return error }
        if burst.saved > 0 { return LabText.format("scan_lab_burst_saved", burst.saved, burst.card ?? "") }
        return LabText.tr("scan_lab_burst_hint")
    }

    private func chips<Value: Equatable>(
        _ values: [Value], selected: Value, label: KeyPath<Value, String>, onSelect: @escaping (Value) -> Void
    ) -> some View {
        FlowLayout(spacing: 6, lineSpacing: 0) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                ChoiceChip(value[keyPath: label], selected: value == selected) { onSelect(value) }
            }
        }
    }
}

/// The real-photo evaluation (Android `RealPhotoTest`): a folder of photos with a `labels.json` from Files, every photo
/// through the photo pipeline under every configuration, top-1 / top-3 and the stage timings, the results file to share.
private struct RealPhotoSection: View {
    @Bindable var model: LabViewModel
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(LabText.tr("scan_lab_real")).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
            Text(LabText.tr("scan_lab_real_hint"))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
            HStack(spacing: Spacing.sm) {
                TextAction(LabText.tr("scan_lab_real_choose"), enabled: !model.evalState.isRunning) { importing = true }
                if model.evalState.isRunning {
                    TextAction(LabText.tr("scan_lab_real_stop")) { model.cancelEvaluation() }
                } else {
                    TextAction(LabText.tr("scan_lab_real_run"), enabled: runnable) { model.runEvaluation() }
                }
                ChoiceChip(LabText.tr("scan_lab_real_ocr"), selected: model.evalReadNumber, enabled: !model.evalState.isRunning) {
                    model.evalReadNumber.toggle()
                }
            }
            if let folder = model.evalFolder {
                Text(LabText.format("scan_lab_real_folder", folder.name, folder.labels.count))
                    .pearlText(.labelMedium)
                    .foregroundStyle(Pearl.onSurface)
                if !folder.missing.isEmpty {
                    Text(LabText.format("scan_lab_real_missing", folder.missing.count))
                        .pearlText(.labelMedium)
                        .foregroundStyle(Pearl.error)
                }
            }
            if let error = model.evalError {
                Text(LabText.format("scan_lab_real_failed", error)).pearlText(.labelMedium).foregroundStyle(Pearl.error)
            }
            state
        }
        .padding(.top, Spacing.sm)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            switch result {
            case let .success(url): model.chooseFolder(url)
            case let .failure(error): model.failFolder(error)
            }
        }
    }

    private var runnable: Bool {
        if case .ready = model.engineState { return model.evalFolder != nil }
        return false
    }

    @ViewBuilder
    private var state: some View {
        switch model.evalState {
        case .idle:
            EmptyView()
        case let .running(done, total):
            ProgressView(value: Double(done), total: Double(max(1, total)))
                .tint(Pearl.primary)
            Text(LabText.format("scan_lab_real_progress", done, total))
                .pearlText(.labelMedium.tabularFigures)
                .foregroundStyle(Pearl.onSurfaceVariant)
        case let .failed(message):
            Text(LabText.format("scan_lab_real_failed", message)).pearlText(.labelMedium).foregroundStyle(Pearl.error)
        case let .finished(report):
            ForEach(report.configs, id: \.self) { config in
                if let summary = report.summary[config] {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(LabText.evalSummary(config: config, summary))
                            .pearlText(.labelMedium.tabularFigures)
                            .foregroundStyle(Pearl.onSurface)
                        Text(LabText.evalTiming(summary))
                            .pearlText(.labelSmall.tabularFigures)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                    }
                    .padding(.top, Spacing.xxs)
                }
            }
            if !report.skipped.isEmpty {
                Text(LabText.format("scan_lab_real_skipped", report.skipped.count))
                    .pearlText(.labelMedium)
                    .foregroundStyle(Pearl.error)
            }
            if let file = model.resultsFile {
                ShareLink(item: file) { Text(LabText.tr("scan_lab_real_export")) }
                    .buttonStyle(PearlTextButtonStyle(tint: Pearl.primary))
            }
        }
    }
}
