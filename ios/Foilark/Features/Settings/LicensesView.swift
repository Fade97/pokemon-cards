// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

private struct LicenseSourceKey: EnvironmentKey {
    static let defaultValue: any LicenseSource = BundledLicenseSource()
}

extension EnvironmentValues {
    /// Where the licenses screen reads its list (previews, tests); the bundled list unless set.
    var licenseSource: any LicenseSource {
        get { self[LicenseSourceKey.self] }
        set { self[LicenseSourceKey.self] = newValue }
    }
}

/// Open-source licenses (#136), reached from About in Settings: the app itself under the GPL with its App Store
/// exception, and every library it ships with its version and license. Tapping a library shows the license text, or its
/// link when the list only knows where the text lives. Port of `ui/settings/LicensesScreen.kt` (route
/// `settings/licenses`); the list is the bundled `OpenSourceLicenses.json`, read through `LicenseSource`.
struct LicensesView: View {
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.licenseSource) private var source

    var body: some View {
        LicensesHost(source: source, onBack: { router?.popBack() })
    }
}

private struct LicensesHost: View {
    let source: any LicenseSource
    let onBack: () -> Void
    @State private var libraries: [OpenSourceLibrary]?
    @State private var open: OpenSourceLibrary?

    var body: some View {
        LicensesScreen(libraries: libraries, onBack: onBack, onOpen: { open = $0 })
            .task { libraries = await source.load() }
            .sheet(item: $open) { library in
                LicenseSheet(library: library, onClose: { open = nil })
                    .escapeDismisses()
            }
            .toolbar(.hidden, for: .navigationBar)
    }
}

/// The list: an introduction, then one row per library.
struct LicensesScreen: View {
    /// Nil while the list is loading.
    let libraries: [OpenSourceLibrary]?
    let onBack: () -> Void
    var onOpen: (OpenSourceLibrary) -> Void = { _ in }
    /// Lays the rows out without a scroll view, for `ImageRenderer`.
    var scrollable = true

    var body: some View {
        DetailScaffold(title: String(localized: "settings_licenses"), onBack: onBack) {
            if scrollable {
                PearlScrollView { column }
            } else {
                column.frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHint(String(format: String(localized: "settings_licenses_hint"), SettingsLabels.appName))
                .padding(.bottom, Spacing.sm)
            ForEach(libraries ?? []) { library in
                LibraryRow(library: library) { onOpen(library) }
                PearlDivider()
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.xl)
        .settingsColumn()
    }
}

private struct LibraryRow: View {
    let library: OpenSourceLibrary
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text([library.name, library.version].compactMap { $0 }.joined(separator: " "))
                    .pearlText(.titleSmall)
                    .foregroundStyle(Pearl.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsHint(
                    library.licenses.isEmpty
                        ? String(localized: "settings_licenses_unknown")
                        : library.licenses.map(\.name).joined(separator: ", ")
                )
            }
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
            .focusRing(RoundedRectangle.pearl(PearlShapes.medium))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// One library's licenses: each with its full text, or a link to read it, then the project's website (Android shows
/// these in a dialog).
struct LicenseSheet: View {
    let library: OpenSourceLibrary
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(library.name)
                .pearlText(.titleLarge)
                .foregroundStyle(Pearl.onSurface)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    SettingsHint([library.id, library.version].compactMap { $0 }.joined(separator: " · "))
                    ForEach(Array(library.licenses.enumerated()), id: \.offset) { _, license in
                        Text(license.name).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                        if let text = license.text {
                            Text(text)
                                .pearlText(.bodySmall)
                                .foregroundStyle(Pearl.onSurface)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if let url = license.url {
                            ExternalLink(
                                url: url,
                                label: String(localized: "settings_licenses_read"),
                                noBrowser: SettingsLabels.noBrowser(.license, url),
                                alignToText: true
                            )
                        }
                    }
                    if let website = library.website {
                        ExternalLink(
                            url: website,
                            label: String(localized: "settings_licenses_website"),
                            noBrowser: SettingsLabels.noBrowser(.license, website),
                            alignToText: true
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                TextAction(String(localized: "action_close"), action: onClose)
            }
        }
        .padding(Spacing.lg)
        .background(Pearl.surfaceContainerHigh.ignoresSafeArea())
        .presentationDetents([.large])
    }
}
