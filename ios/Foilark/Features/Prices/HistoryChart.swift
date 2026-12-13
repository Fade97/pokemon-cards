// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// Range and refresh of a Pro price chart (#17), shared by the card detail and the collections screen. Port of the
/// private `HistoryChart` in `CollectionsViewModels.kt`: while Pro is on, every change of the range or of the card ids
/// fetches what the cache lacks; a newer change cancels the running fetch (`collectLatest`). Without a history
/// repository (the slot in `AppContainer` is empty) the chart reads as offline.
@MainActor
@Observable
final class HistoryChart {
    /// Android starts on 90 days.
    private(set) var range: HistoryRange = .quarter
    private(set) var status: HistoryStatus = .loading

    @ObservationIgnored let repository: (any PriceHistoryRepository)?
    @ObservationIgnored private var isPro = false
    @ObservationIgnored private var cardIds: Set<String> = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(repository: (any PriceHistoryRepository)?) {
        self.repository = repository
        if repository == nil { status = .failed }
    }

    /// Today in UTC, the day the history's months are counted in.
    var today: LocalDate { repository?.today() ?? Instant.now().utcDate }

    /// The first day the chart shows.
    var from: LocalDate { range.from(today) }

    /// Pro and the cards to fetch; a change starts a new fetch.
    func update(isPro: Bool, cardIds: Set<String>) {
        guard isPro != self.isPro || cardIds != self.cardIds else { return }
        self.isPro = isPro
        self.cardIds = cardIds
        restart()
    }

    func setRange(_ range: HistoryRange) {
        guard range != self.range else { return }
        self.range = range
        restart()
    }

    /// Stops the running fetch, when the screen goes.
    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func restart() {
        refreshTask?.cancel()
        refreshTask = nil
        guard isPro else { return }
        guard let repository else {
            status = .failed
            return
        }
        if cardIds.isEmpty {
            status = .ready
            return
        }
        status = .loading
        let ids = cardIds
        let from = range.from(repository.today())
        refreshTask = Task { [weak self] in
            let result = await repository.refresh(cardIds: ids, from: from)
            guard !Task.isCancelled else { return }
            self?.status = HistoryStatus(result)
        }
    }
}

/// Whether the user has Pro (ADR 0007, ADR 0012), the iOS side of Android's `Entitlements.isPro`. Sign-in and billing
/// (#16) don't exist yet: release builds are never Pro; debug builds follow the "Pro (debug)" switch in Settings
/// (`DebugEntitlements`). The tester token for the backend is the history repository's business, not the screens'.
enum ProAccess {
    @MainActor
    static func isPro(_ settings: AppSettingsStore?) -> Bool {
        #if DEBUG
        return settings?.debugPro ?? false
        #else
        return false
        #endif
    }

    /// The user's main market (`AppContainer.primaryPriceSource`): their choice, or by region for Auto
    /// (`PriceRegion.effective`). By the stored name, since the app's settings have a preference enum of their own.
    @MainActor
    static func primarySource(_ settings: AppSettingsStore?, locale: Locale = .current) -> PriceSource {
        primarySource(storedPreference: settings?.priceSource.rawValue, locale: locale)
    }

    /// `PriceRegion.effective` for the stored preference name (`AUTO`, `CARDMARKET`, `TCGPLAYER`); unknown is Auto.
    static func primarySource(storedPreference: String?, locale: Locale = .current) -> PriceSource {
        switch storedPreference {
        case PriceSource.cardmarket.rawValue: .cardmarket
        case PriceSource.tcgplayer.rawValue: .tcgplayer
        default: PriceRegion.defaultSource(locale: locale)
        }
    }
}
