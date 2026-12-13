// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The consent screen (issue #14, ADR 0016): what is sent, what it is used for, and what withdrawing can and can't undo;
/// contributors confirm they are 16 or have a parent's OK. Only "I agree" turns contributing on; Back and "Not now"
/// leave it off. The version shown is the one sent with every upload. Port of `ContributionConsentScreen` in
/// `ui/contributions/ContributionScreens.kt` (route `contribute/consent`).
struct ContributionConsentView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        ConsentHost(
            settings: container?.settings ?? AppSettingsStore.ephemeral(),
            records: container?.contributionRecords,
            onBack: { router?.popBack() }
        )
    }
}

private struct ConsentHost: View {
    @State private var model: ContributionsViewModel
    let onBack: () -> Void

    init(settings: AppSettingsStore, records: (any ContributionRecords)?, onBack: @escaping () -> Void) {
        _model = State(initialValue: ContributionsViewModel(settings: settings, records: records))
        self.onBack = onBack
    }

    var body: some View {
        ConsentScreen(
            onAgree: {
                model.accept()
                onBack()
            },
            onBack: onBack
        )
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct ConsentScreen: View {
    let onAgree: () -> Void
    let onBack: () -> Void
    /// Consent under 16 needs a parent's (Art. 8 GDPR, 16 in Germany); "I agree" waits for this box.
    @State private var ageConfirmed: Bool
    /// Lays the text out without a scroll view, for `ImageRenderer`.
    private let scrollable: Bool

    init(onAgree: @escaping () -> Void, onBack: @escaping () -> Void, ageConfirmed: Bool = false, scrollable: Bool = true) {
        self.onAgree = onAgree
        self.onBack = onBack
        _ageConfirmed = State(initialValue: ageConfirmed)
        self.scrollable = scrollable
    }

    var body: some View {
        DetailScaffold(title: String(localized: "contribute_consent_title"), onBack: onBack) {
            if scrollable {
                PearlScrollView { column }
            } else {
                column.frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(String(localized: "contribute_consent_body"))
                .pearlText(.bodyLarge)
                .foregroundStyle(Pearl.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            SettingsHint(String(format: String(localized: "contribute_consent_version"), ContributionConsentText.version))
            // Who processes the uploads, legal basis, retention and rights (#70).
            ExternalLink(
                url: SettingsLinks.privacyPolicy,
                label: String(localized: "settings_privacy_policy"),
                noBrowser: SettingsLabels.noBrowser(.privacyPolicy, SettingsLinks.privacyPolicy),
                alignToText: true
            )
            CheckboxRow(String(localized: "contribute_age_confirm"), checked: ageConfirmed) { ageConfirmed = $0 }
            PrimaryButton(String(localized: "contribute_agree"), enabled: ageConfirmed, fillWidth: true, action: onAgree)
            SecondaryButton(String(localized: "contribute_decline"), fillWidth: true, action: onBack)
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.sm)
        .settingsColumn()
    }
}
