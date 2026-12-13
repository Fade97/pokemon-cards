// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// State of the consent and "My contributions" screens. Port of `ContributionsViewModel` in
/// `ui/contributions/ContributionScreens.kt`. `run()` observes the uploads for as long as the screen is on; the screen
/// starts it with `.task`.
@MainActor
@Observable
final class ContributionsViewModel {
    /// Every upload with its state, newest first. Empty while the records are not there.
    private(set) var items: [ContributionEntry] = []

    @ObservationIgnored private let settings: AppSettingsStore
    @ObservationIgnored private let records: (any ContributionRecords)?

    /// `records` is nil while the contribution service is not there: the list stays empty, as Android's does with no
    /// uploads.
    init(settings: AppSettingsStore, records: (any ContributionRecords)?) {
        self.settings = settings
        self.records = records
    }

    func run() async {
        guard let records else { return }
        for await list in records.observe() {
            if Task.isCancelled { return }
            items = list
        }
    }

    /// The user agreed to the consent text shown: contributing is on from now.
    func accept() {
        settings.acceptContributionConsent(ContributionConsentText.version)
    }

    func withdraw(id: Int64) {
        guard let records else { return }
        Task { try? await records.withdraw(id: id) }
    }

    func withdrawAll() {
        guard let records else { return }
        Task { try? await records.withdrawAll() }
    }
}

/// The texts of the contribution list that are built, not just looked up.
enum ContributionLabels {
    /// "Pikachu · 025 · English", or "Not a card" for a scan marked as one (#244).
    static func title(_ entry: ContributionEntry, languageName: (String) -> String = { SearchLabels.languageName($0) }) -> String {
        if entry.kind == .notCard { return String(localized: "contribute_not_a_card") }
        let parts: [String?] = [
            entry.cardName ?? entry.cardId,
            entry.localId,
            entry.language.isEmpty ? nil : languageName(entry.language),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func stateText(_ state: ContributionState) -> String {
        switch state {
        case .withdrawing: String(localized: "contribute_state_withdrawing")
        case .queued: String(localized: "contribute_state_queued")
        case .shared: String(localized: "contribute_state_shared")
        }
    }

    /// "12/13/26, 10:30 AM · shared" (`DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)`).
    static func subtitle(_ entry: ContributionEntry, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: entry.createdAt) + " · " + stateText(entry.state)
    }

    /// The spoken name of "Withdraw" on a row: it starts with the visible word (Voice Control).
    static func withdrawLabel(_ title: String) -> String {
        String(format: String(localized: "contribute_withdraw_one"), title)
    }
}
