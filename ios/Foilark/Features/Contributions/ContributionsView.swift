// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// "My contributions": every upload with its state; withdraw one or all. Port of `ContributionsScreen` in
/// `ui/contributions/ContributionScreens.kt` (route `contribute/mine`). Without the contribution service the list is
/// empty, as Android's is with no uploads.
struct ContributionsView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        ContributionsHost(
            settings: container?.settings ?? AppSettingsStore.ephemeral(),
            records: container?.contributionRecords,
            onBack: { router?.popBack() }
        )
        // The service arrives after the first frame: a screen built for the old one starts over.
        .id(container?.contributions.map { ObjectIdentifier($0) })
    }
}

private struct ContributionsHost: View {
    @State private var model: ContributionsViewModel
    let onBack: () -> Void

    init(settings: AppSettingsStore, records: (any ContributionRecords)?, onBack: @escaping () -> Void) {
        _model = State(initialValue: ContributionsViewModel(settings: settings, records: records))
        self.onBack = onBack
    }

    var body: some View {
        ContributionsScreen(model: model, onBack: onBack)
            .task { await model.run() }
            .toolbar(.hidden, for: .navigationBar)
    }
}

struct ContributionsScreen: View {
    let model: ContributionsViewModel
    let onBack: () -> Void
    /// Lays the rows out without a scroll view, for `ImageRenderer`.
    var scrollable = true
    @State private var confirmAll = false

    var body: some View {
        DetailScaffold(title: String(localized: "contribute_mine"), onBack: onBack) {
            if scrollable {
                PearlScrollView { column }
            } else {
                column.frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .confirmDialog(
            isPresented: $confirmAll,
            title: String(localized: "contribute_withdraw_all"),
            text: String(localized: "contribute_withdraw_all_text"),
            confirmLabel: String(localized: "contribute_withdraw"),
            // Where the loss is decided (#221).
            destructive: true,
            onConfirm: { model.withdrawAll() }
        )
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHint(String(localized: "contribute_withdraw_hint"))
            if model.items.isEmpty {
                StatusNotice(String(localized: "contribute_none")).padding(.vertical, Spacing.lg)
            } else {
                SecondaryButton(String(localized: "contribute_withdraw_all")) { confirmAll = true }
                    .padding(.vertical, Spacing.md)
                ForEach(model.items) { item in
                    ContributionListRow(entry: item) { model.withdraw(id: item.id) }
                    PearlDivider()
                }
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.xl)
        .settingsColumn()
    }
}

private struct ContributionListRow: View {
    let entry: ContributionEntry
    let onWithdraw: () -> Void

    var body: some View {
        let title = ContributionLabels.title(entry)
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                SettingsHint(ContributionLabels.subtitle(entry))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !entry.withdrawRequested {
                TextAction(
                    String(localized: "contribute_withdraw"),
                    accessibilityLabel: ContributionLabels.withdrawLabel(title),
                    action: onWithdraw
                )
            }
        }
        .padding(.vertical, Spacing.sm)
    }
}
