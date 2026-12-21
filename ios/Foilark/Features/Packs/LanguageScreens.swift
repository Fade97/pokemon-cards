// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The texts of the language screens that are built, not just looked up. Android keeps them in `LanguageScreens.kt`.
enum LanguageLabels {
    /// `Formatter.formatShortFileSize`: "25 MB".
    static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // "0 bytes", not "Zero KB".
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    /// The second line of an installed language: what it is doing, or its version and storage (`statusText`).
    static func status(_ row: LanguageRow, mobileData: Bool) -> String {
        if let progress = row.progress {
            switch progress {
            case let .downloading(done, total):
                return String(format: String(localized: "packs_downloading"), size(done), size(total))
            case .installing:
                return String(localized: "packs_installing")
            case let .failed(reason):
                return String(format: String(localized: "packs_failed"), reason)
            }
        }
        if row.broken { return String(localized: "packs_broken") }
        if let version = row.installedVersion {
            return String(format: String(localized: "packs_installed"), version, size(row.storage))
        }
        if !row.available { return String(localized: "packs_not_available") }
        // Without the mobile data switch a pending download waits for an unmetered network (#137).
        return String(localized: mobileData ? "packs_waiting" : "packs_waiting_wifi")
    }

    /// A pack that failed its check or its download: it offers "Download again".
    static func isFailed(_ row: LanguageRow) -> Bool {
        if row.broken { return true }
        if case .failed = row.progress { return true }
        return false
    }

    /// The share of a download that is done, 0…1 (Android `LinearProgressIndicator` of `Downloading`).
    static func fraction(done: Int64, total: Int64) -> Double {
        total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 0
    }

    /// The row of a language to pick: its name, then its download size or "Not available yet".
    static func sizeText(_ row: LanguageRow) -> String {
        if row.available, let size = row.downloadSize { return Self.size(size) }
        return String(localized: "packs_not_available")
    }

    static func total(_ state: LanguagesUiState, _ picked: Set<String>) -> String {
        String(format: String(localized: "packs_picker_total"), size(state.downloadSize(picked)))
    }
}

// MARK: Hosts

/// Resolves the view model from the app container and keeps it running while the screen is on. Without a packs service
/// (previews, tests) the screen shows the catalog as not reachable.
private struct LanguagesModelHost<Content: View>: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @State private var model: LanguagesViewModel?
    private let content: (LanguagesUiState, LanguagesViewModel?) -> Content

    init(@ViewBuilder content: @escaping (LanguagesUiState, LanguagesViewModel?) -> Content) {
        self.content = content
    }

    private var state: LanguagesUiState {
        if let model { return model.state }
        // No service to ask: say so instead of waiting for it. Otherwise the model arrives with the first task.
        return container?.packManager == nil
            ? LanguagesUiState(catalog: .unavailable(reason: "no language pack service"))
            : LanguagesUiState()
    }

    var body: some View {
        content(state, model)
            .task {
                if model == nil, let container { model = LanguagesViewModel(container: container) }
                await model?.run()
            }
    }
}

/// First run (issue #39): the user picks the card languages to recognize, with the download size from the catalog. The
/// packs download in the background; "Not now" leaves the choice to Settings. Port of `LanguagePickerScreen`; the
/// first-run gate in `AppShell` shows it before the tabs.
struct LanguagePickerView: View {
    @Environment(AppContainer.self) private var container: AppContainer?

    var body: some View {
        LanguagesModelHost { state, model in
            LanguagePickerScreen(
                state: state,
                deviceLanguage: devicePackLanguage(),
                onRetry: { model?.refreshCatalog() },
                onSetMobileData: { model?.setMobileData($0) },
                onFinish: { picked in
                    if let model {
                        model.finishPicker(picked)
                    } else if let manager = container?.packManager {
                        manager.addLanguages(picked)
                    }
                    container?.finishLanguagePicker()
                }
            )
        }
        // The Pearl screen has no bar.
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("languagePicker")
    }
}

/// Settings → Card languages as a block of rows, for Settings to put under its section heading (Android
/// `LanguagesSection`): installed languages with version, storage and state; remove, download a broken pack again, add
/// more. The catalog is polled when this opens.
struct LanguagesSection: View {
    var body: some View {
        LanguagesModelHost { state, model in
            LanguagesSectionContent(
                state: state,
                onRetry: { model?.refreshCatalog() },
                onSetMobileData: { model?.setMobileData($0) },
                onRemove: { model?.remove($0) },
                onRepair: { model?.repair($0) },
                onAdd: { model?.add($0) }
            )
        }
    }
}

/// The screen behind Settings → Card languages (route `settings/languages`): `LanguagesSection` under a back bar.
struct LanguagesView: View {
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        LanguagesModelHost { state, model in
            LanguagesScreen(
                state: state,
                onBack: { _ = router?.popBack() },
                onRetry: { model?.refreshCatalog() },
                onSetMobileData: { model?.setMobileData($0) },
                onRemove: { model?.remove($0) },
                onRepair: { model?.repair($0) },
                onAdd: { model?.add($0) }
            )
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("languages")
    }
}

/// `LanguagesSection` under a back bar.
struct LanguagesScreen: View {
    let state: LanguagesUiState
    let onBack: () -> Void
    var onRetry: () -> Void = {}
    var onSetMobileData: (Bool) -> Void = { _ in }
    var onRemove: (String) -> Void = { _ in }
    var onRepair: (String) -> Void = { _ in }
    var onAdd: (Set<String>) -> Void = { _ in }
    /// Lays the content out at full height without a scroll view, for `ImageRenderer`.
    var scrollable = true

    private var content: some View {
        LanguagesSectionContent(
            state: state, onRetry: onRetry, onSetMobileData: onSetMobileData, onRemove: onRemove, onRepair: onRepair,
            onAdd: onAdd
        )
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.lg)
        .languageColumn()
    }

    var body: some View {
        DetailScaffold(title: String(localized: "settings_languages"), onBack: onBack) {
            if scrollable {
                PearlScrollView { content }
            } else {
                content.frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// The widest the content gets on an iPad, so rows do not stretch across the whole detail pane.
private let languageColumnWidth: CGFloat = 560

private extension View {
    func languageColumn() -> some View {
        frame(maxWidth: languageColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

// MARK: First-run picker

struct LanguagePickerScreen: View {
    let state: LanguagesUiState
    let deviceLanguage: String
    let onRetry: () -> Void
    let onSetMobileData: (Bool) -> Void
    let onFinish: (Set<String>) -> Void
    /// Lays the content out at full height without a scroll view, for `ImageRenderer`.
    var scrollable = true
    /// What the user has touched; nil until the first tap, so the device language stays preselected.
    @State private var touched: Set<String>?

    init(
        state: LanguagesUiState,
        deviceLanguage: String,
        touched: Set<String>? = nil,
        scrollable: Bool = true,
        onRetry: @escaping () -> Void = {},
        onSetMobileData: @escaping (Bool) -> Void = { _ in },
        onFinish: @escaping (Set<String>) -> Void = { _ in }
    ) {
        self.state = state
        self.deviceLanguage = deviceLanguage
        self.scrollable = scrollable
        self.onRetry = onRetry
        self.onSetMobileData = onSetMobileData
        self.onFinish = onFinish
        _touched = State(initialValue: touched)
    }

    var body: some View {
        let picked = state.pickerChoice(touched, deviceLanguage: deviceLanguage)
        Group {
            if scrollable {
                ScrollView { column(picked) }
            } else {
                column(picked)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Pearl.background.ignoresSafeArea())
    }

    private func column(_ picked: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            LumifoilWordmark()
            Text(String(localized: "packs_picker_title"))
                .pearlText(.headlineMedium)
                .foregroundStyle(Pearl.onSurface)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.sm)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "packs_picker_hint"))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            LanguageCatalogNotice(status: state.catalog, onRetry: onRetry)
            VStack(spacing: 0) {
                ForEach(state.rows) { row in
                    LanguageCheckRow(row: row, checked: picked.contains(row.code)) {
                        touched = picked.contains(row.code) ? picked.subtracting([row.code]) : picked.union([row.code])
                    }
                    LanguageDivider()
                }
            }
            if !picked.isEmpty, state.catalog == .ready {
                Text(LanguageLabels.total(state, picked))
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurface)
            }
            LanguageMobileDataSwitch(checked: state.mobileData, onChange: onSetMobileData)
            PrimaryButton(
                String(localized: "packs_picker_download"),
                enabled: !picked.isEmpty && state.catalog == .ready,
                fillWidth: true
            ) { onFinish(picked) }
                .padding(.top, Spacing.sm)
            TextAction(String(localized: "packs_picker_later")) { onFinish([]) }
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xl)
        .languageColumn()
    }
}

// MARK: Settings

struct LanguagesSectionContent: View {
    let state: LanguagesUiState
    let onRetry: () -> Void
    let onSetMobileData: (Bool) -> Void
    let onRemove: (String) -> Void
    let onRepair: (String) -> Void
    let onAdd: (Set<String>) -> Void
    @State private var adding = false
    @State private var removing: String?

    init(
        state: LanguagesUiState,
        onRetry: @escaping () -> Void = {},
        onSetMobileData: @escaping (Bool) -> Void = { _ in },
        onRemove: @escaping (String) -> Void = { _ in },
        onRepair: @escaping (String) -> Void = { _ in },
        onAdd: @escaping (Set<String>) -> Void = { _ in }
    ) {
        self.state = state
        self.onRetry = onRetry
        self.onSetMobileData = onSetMobileData
        self.onRemove = onRemove
        self.onRepair = onRepair
        self.onAdd = onAdd
    }

    var body: some View {
        let installed = state.installed
        VStack(alignment: .leading, spacing: Spacing.sm) {
            LanguageHint(String(localized: "packs_section_hint"))
            LanguageCatalogNotice(status: state.catalog, onRetry: onRetry)
            if installed.isEmpty {
                StatusNotice(String(localized: "packs_none"), tone: .warning)
            } else {
                VStack(spacing: 0) {
                    ForEach(installed) { row in
                        InstalledLanguageRow(
                            row: row, mobileData: state.mobileData,
                            onRemove: { removing = row.code }, onRepair: { onRepair(row.code) }
                        )
                        LanguageDivider()
                    }
                }
            }
            if state.modelBroken {
                StatusNotice(String(localized: "packs_model_broken"), tone: .error)
            } else if state.modelStorage > 0 {
                LanguageHint(String(format: String(localized: "packs_model_storage"), LanguageLabels.size(state.modelStorage)))
            }
            // When the catalog itself is unreachable that notice already says why; the sync error would repeat it.
            if let error = state.shownSyncError {
                StatusNotice(String(format: String(localized: "packs_sync_failed"), error), tone: .error)
            }
            if !state.shownCatalogPending.isEmpty {
                // Installed but not imported: the cards are missing from search and the collection until it works.
                let names = state.shownCatalogPending.map { PackLanguageNames.languageName($0) }.joined(separator: ", ")
                StatusNotice(String(format: String(localized: "packs_catalog_pending"), names), tone: .warning)
            }
            if state.catalog == .ready, !state.addable.contains(where: \.available) {
                // Nothing left to add: said in words, not as a disabled button next to the mobile-data switch, which made
                // the connection look like the reason (#250).
                LanguageHint(String(localized: "packs_all_installed"))
            } else {
                SecondaryButton(
                    String(localized: "packs_add"),
                    icon: .add,
                    enabled: state.addable.contains(where: \.available)
                ) { adding = true }
            }
            // Room between the button and the switch, as between the other settings groups (#218).
            Color.clear.frame(height: Spacing.sm)
            LanguageMobileDataSwitch(checked: state.mobileData, onChange: onSetMobileData)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $adding) {
            AddLanguagesSheet(state: state, onDismiss: { adding = false }) { picked in
                onAdd(picked)
                adding = false
            }
            .escapeDismisses()
        }
        .alert(
            removing.map { String(format: String(localized: "packs_remove_title"), PackLanguageNames.languageName($0)) } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { code in
            Button("Cancel", role: .cancel) {}
            Button(String(localized: "packs_remove"), role: .destructive) { onRemove(code) }
        } message: { _ in
            // The last language stops scanning altogether: say so, not only that its cards go unrecognized (#221).
            Text(String(localized: installed.count <= 1 ? "packs_remove_last_text" : "packs_remove_text"))
        }
    }
}

private struct InstalledLanguageRow: View {
    let row: LanguageRow
    let mobileData: Bool
    let onRemove: () -> Void
    let onRepair: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let failed = LanguageLabels.isFailed(row)
        let name = PackLanguageNames.languageName(row.code)
        // The action under the name at the accessibility sizes: beside it, "Remove" broke to "Remov / e".
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        VStack(alignment: .leading, spacing: 0) {
            line {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name)
                        .pearlText(.titleSmall)
                        .foregroundStyle(Pearl.onSurface)
                    Text(LanguageLabels.status(row, mobileData: mobileData))
                        .pearlText(.bodySmall)
                        .foregroundStyle(failed ? Pearl.error : Pearl.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                // Ends on the right edge like the switches below it (#218). A quiet action: a red word beside every language
                // was louder than the section heading; the confirmation says what removing costs (#221).
                TextAction(
                    String(localized: "packs_remove"),
                    accessibilityLabel: String(format: String(localized: "packs_remove_language"), name),
                    muted: true,
                    action: onRemove
                )
                .offset(x: typeSize.isAccessibilitySize ? 0 : TextActionInset)
            }
            if case let .downloading(done, total) = row.progress {
                LanguageProgressBar(fraction: LanguageLabels.fraction(done: done, total: total))
                    .padding(.top, Spacing.xs)
            }
            if failed {
                SecondaryButton(String(localized: "packs_download_again"), action: onRepair)
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(.vertical, Spacing.sm)
    }
}

/// "Add languages": the languages still to add with their sizes, the total, and Download. A sheet; Android's dialog.
struct AddLanguagesSheet: View {
    let state: LanguagesUiState
    let onDismiss: () -> Void
    let onAdd: (Set<String>) -> Void
    var scrollable = true
    @State private var picked: Set<String> = []

    init(
        state: LanguagesUiState, picked: Set<String> = [], scrollable: Bool = true,
        onDismiss: @escaping () -> Void = {}, onAdd: @escaping (Set<String>) -> Void = { _ in }
    ) {
        self.state = state
        self.scrollable = scrollable
        self.onDismiss = onDismiss
        self.onAdd = onAdd
        _picked = State(initialValue: picked)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.addable) { row in
                LanguageCheckRow(row: row, checked: picked.contains(row.code)) {
                    if picked.contains(row.code) { picked.remove(row.code) } else { picked.insert(row.code) }
                }
            }
            if !picked.isEmpty {
                Text(LanguageLabels.total(state, picked))
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .padding(.top, Spacing.sm)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: "packs_add"))
                .pearlText(.headlineSmall)
                .foregroundStyle(Pearl.onSurface)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Spacing.lg)
            if scrollable {
                ScrollView { rows }
            } else {
                rows
            }
            HStack(spacing: Spacing.sm) {
                Spacer(minLength: 0)
                TextAction("Cancel", action: onDismiss)
                TextAction(String(localized: "packs_picker_download"), enabled: !picked.isEmpty) { onAdd(picked) }
            }
            .padding(.top, Spacing.lg)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: languageColumnWidth)
        .frame(maxWidth: .infinity, maxHeight: scrollable ? CGFloat.infinity : nil, alignment: .top)
        .background(Pearl.surfaceContainerHigh.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(22)
        .presentationBackground(Pearl.surfaceContainerHigh)
    }
}

// MARK: Pieces

private struct LanguageHint: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    /// Explanatory text under a section heading or a control (Android `SettingsHint`).
    var body: some View {
        Text(text)
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LanguageDivider: View {
    var body: some View {
        Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
    }
}

/// Loading, offline or app-too-old state of the language catalog. Offline offers a retry.
private struct LanguageCatalogNotice: View {
    let status: CatalogStatus
    let onRetry: () -> Void

    var body: some View {
        switch status {
        case .loading:
            HStack(spacing: Spacing.sm) {
                LanguageSpinner()
                LanguageHint(String(localized: "packs_catalog_loading"))
            }
            .frame(minHeight: Spacing.touchTarget)
            .accessibilityElement(children: .combine)
        case let .unavailable(_, needsAppUpdate):
            if needsAppUpdate {
                StatusNotice(String(localized: "packs_catalog_update_app"), tone: .warning)
            } else {
                StatusNotice(
                    String(localized: "packs_catalog_unreachable"), tone: .error,
                    actionLabel: String(localized: "packs_retry"), onAction: onRetry
                )
            }
        case .ready:
            EmptyView()
        }
    }
}

/// A language to pick, with its download size. The whole row is the checkbox, so it is one 48 pt target.
private struct LanguageCheckRow: View {
    let row: LanguageRow
    let checked: Bool
    let onToggle: () -> Void

    var body: some View {
        let enabled = row.available
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        Button(action: onToggle) {
            HStack(spacing: 0) {
                LanguageCheckbox(checked: checked && enabled, enabled: enabled)
                    .padding(.trailing, Spacing.md)
                Text(PackLanguageNames.languageName(row.code))
                    .pearlText(.bodyLarge)
                    .foregroundStyle(enabled ? Pearl.onSurface : Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(LanguageLabels.sizeText(row))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .padding(.leading, Spacing.sm)
            }
            .frame(maxWidth: .infinity, minHeight: Spacing.touchTarget)
            .padding(.vertical, Spacing.xxs)
            .contentShape(shape)
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityAddTraits(checked && enabled ? .isSelected : [])
        .accessibilityValue(checked && enabled ? "1" : "0")
    }
}

/// Material's checkbox: an 18 pt box with a 2 pt outline, sea glass with a tick when checked.
private struct LanguageCheckbox: View {
    let checked: Bool
    let enabled: Bool

    var body: some View {
        let box = RoundedRectangle(cornerRadius: 2, style: .continuous)
        let content = enabled ? Pearl.primary : Pearl.onSurface.opacity(0.38)
        ZStack {
            if checked {
                box.fill(content)
                PearlIconView(.check, size: 14).foregroundStyle(enabled ? Pearl.onPrimary : Pearl.surface)
            } else {
                box.strokeBorder(enabled ? Pearl.onSurfaceVariant : Pearl.onSurface.opacity(0.38), lineWidth: 2)
            }
        }
        .frame(width: 18, height: 18)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// "Use mobile data for language packs" (#137), in the first-run picker and in Settings. Off by default. The whole row
/// toggles, so VoiceOver reads one control with its state.
private struct LanguageMobileDataSwitch: View {
    let checked: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        let title = String(localized: "packs_mobile_data")
        let hint = String(localized: checked ? "packs_mobile_data_hint_on" : "packs_mobile_data_hint")
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        Button { onChange(!checked) } label: {
            // The switch sits with its title, and the hint takes the full width under both.
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: 0) {
                    Text(title)
                        .pearlText(.titleSmall)
                        .foregroundStyle(Pearl.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, Spacing.md)
                    LanguageSwitchMark(isOn: checked)
                }
                LanguageHint(hint)
            }
            .frame(maxWidth: .infinity, minHeight: Spacing.touchTarget, alignment: .leading)
            .padding(.vertical, Spacing.xs)
            .contentShape(shape)
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityValue(checked ? "1" : "0")
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("packsMobileData")
    }
}

/// Material's switch in Pearl colours: a 52 × 32 track, the thumb grows and takes the tick colour when on.
private struct LanguageSwitchMark: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Pearl.primary : Pearl.surfaceContainerHighest)
            if !isOn { Capsule().strokeBorder(Pearl.outline, lineWidth: 2) }
            Circle()
                .fill(isOn ? Pearl.onPrimary : Pearl.outline)
                .frame(width: isOn ? 24 : 16, height: isOn ? 24 : 16)
                .padding(.horizontal, isOn ? 4 : 8)
        }
        .frame(width: 52, height: 32)
        .pearlAnimation(value: isOn)
        .accessibilityHidden(true)
    }
}

/// The download bar of a language (`LinearProgressIndicator`): 4 pt, sea glass on the secondary container.
private struct LanguageProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Pearl.secondaryContainer)
                Capsule().fill(Pearl.primary).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 4)
        // The line above it already says "Downloading 3 MB of 25 MB".
        .accessibilityHidden(true)
    }
}

/// A small circular busy mark (`CircularProgressIndicator`, 18 pt, 2 pt stroke).
private struct LanguageSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(Pearl.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 18, height: 18)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}
