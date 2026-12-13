// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The review queue (route `review`, Android `ReviewScreen` in `CardIndexApp.kt`'s `composable(REVIEW_ROUTE)`). Resolves
/// the queue and the contributions from the app container (or the environment's `reviewRepository`, for previews and
/// tests), shows `ReviewScreen`, opens "Find the card" and takes the card it hands back (#129).
struct ReviewView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.reviewRepository) private var environmentRepository

    var body: some View {
        ReviewHost(
            repository: environmentRepository ?? container?.resolvedReviewRepository ?? EmptyReviewRepository(),
            contributions: container?.resolvedReviewContributions ?? NoReviewContributions(),
            router: router
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(container?.reviewServiceIdentity)
    }
}

/// Owns the view model, so the drafts and the pass survive the screen being covered by the picker and coming back.
private struct ReviewHost: View {
    @State private var model: ReviewViewModel
    private let router: AppRouter?

    init(repository: any ReviewRepository, contributions: any ReviewContributions, router: AppRouter?) {
        _model = State(initialValue: ReviewViewModel(repository: repository, contributions: contributions))
        self.router = router
    }

    var body: some View {
        ReviewScreen(
            model: model,
            onBack: { router?.popBack() },
            // The search is prefilled with the number read from the scan (`reviewPickRoute`).
            onFindCard: { item in
                router?.navigate(.reviewPick(itemId: item.entity.id, query: item.entity.numberRead ?? ""))
            }
        )
        .task { await model.run() }
        // The card picked in "Find the card" comes back through the router (#129).
        .onChange(of: router?.pickedCard, initial: true) { _, picked in
            guard let picked else { return }
            model.useCard(itemId: picked.itemId, cardId: picked.cardId, language: picked.language)
            router?.pickedCard = nil
        }
        // The Pearl bar is drawn by the scaffold.
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - Resolving the services

private struct ReviewRepositoryKey: EnvironmentKey {
    static let defaultValue: (any ReviewRepository)? = nil
}

extension EnvironmentValues {
    /// Overrides where the review screen reads its queue from (previews, tests). Unset, the screen asks `AppContainer`.
    var reviewRepository: (any ReviewRepository)? {
        get { self[ReviewRepositoryKey.self] }
        set { self[ReviewRepositoryKey.self] = newValue }
    }
}

extension AppContainer {
    /// The service objects of the container, in the order the platform layer might implement the review queue on one.
    private var reviewServiceCandidates: [AnyObject] {
        var out: [AnyObject] = []
        if let collections { out.append(collections) }
        if let recognition { out.append(recognition) }
        if let images { out.append(images) }
        if let prices { out.append(prices) }
        if let contributions { out.append(contributions) }
        return out
    }

    /// The review queue: the first service of the container that conforms to `ReviewRepository`. Nil until the
    /// platform layer provides one, which shows the empty queue.
    var resolvedReviewRepository: (any ReviewRepository)? {
        reviewServiceCandidates.lazy.compactMap { $0 as? any ReviewRepository }.first
    }

    /// Where Review sends the crops of confirmed scans: the contributions service when it conforms.
    var resolvedReviewContributions: (any ReviewContributions)? {
        reviewServiceCandidates.lazy.compactMap { $0 as? any ReviewContributions }.first
    }

    var reviewServiceIdentity: [ObjectIdentifier] { reviewServiceCandidates.map { ObjectIdentifier($0) } }
}
